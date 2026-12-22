using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines;
using PaperIo.Host.Engines.Naps2;
using PaperIo.Host.Logging;

namespace PaperIo.Host.Scanning;

/// <summary>
/// A responding protocol loop says nothing about a driver blocked inside the SDK. Monitor each
/// operation independently. If a driver ignores cancellation, the server
/// drains the final response and exits without releasing the gate or disposing a live context.
/// </summary>
internal sealed class SupervisedEngine : IScanEngine
{
    public static readonly TimeSpan DefaultGrace = TimeSpan.FromSeconds(5);

    private readonly IScanEngine _engine;
    private readonly ILog _log;
    private readonly HostOptions _options;
    private readonly Func<long> _memoryBytes;
    private readonly TimeSpan _grace;
    private static readonly TimeSpan Poll = TimeSpan.FromMilliseconds(250);

    public SupervisedEngine(IScanEngine engine, ILog log, HostOptions options,
        Func<long>? memoryBytes = null, TimeSpan? grace = null)
    {
        _engine = engine;
        _log = log;
        _options = options;
        _memoryBytes = memoryBytes ?? ScanMemory.PrivateBytes;
        _grace = grace ?? DefaultGrace;
    }

    private volatile bool _abandoned;
    public bool Abandoned => _abandoned;

    // The engine gives each source of scanners the listing limit and skips one that runs out.
    // The margin lets the sources stop; only a source that ignores cancellation reaches this limit.
    public Task<IReadOnlyList<DeviceInfo>> ListDevicesAsync(CancellationToken cancel) =>
        RunAsync("listDevices", ct => _engine.ListDevicesAsync(ct), cancel, _options.ListTimeout + _grace);

    // Looking up a TWAIN id may need a listing before the driver is opened. A WIA id never does.
    public Task<DeviceCaps> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) =>
        RunAsync("getCapabilities", ct => _engine.GetCapabilitiesAsync(deviceId, ct, allowCached), cancel,
            CapsLimit(deviceId));

    internal TimeSpan CapsLimit(string deviceId) =>
        deviceId.StartsWith(DeviceListBuilder.TwainPrefix, StringComparison.Ordinal)
            ? _options.ListTimeout + _options.CapsTimeout
            : _options.CapsTimeout;

    public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
    {
        var activity = new ActivitySink(sink);
        return RunAsync("scan", async ct =>
        {
            await _engine.ScanAsync(request, activity, ct).ConfigureAwait(false);
            return true;
        }, cancel, request.UseDriverUi ? TimeSpan.MaxValue : _options.ScanTimeout, activity);
    }

    private async Task<T> RunAsync<T>(string name, Func<CancellationToken, Task<T>> run, CancellationToken cancel,
        TimeSpan timeout, ActivitySink? activity = null)
    {
        cancel.ThrowIfCancellationRequested();
        if (Abandoned) throw new InvalidOperationException("The driver did not stop.");
        var abort = new CancellationTokenSource();
        var elapsed = Stopwatch.StartNew();
        var operation = Task.Run(() => run(abort.Token));
        long peak = 0;
        bool measure = activity != null;
        try
        {
            using var wake = CancellationTokenSource.CreateLinkedTokenSource(cancel);
            while (!operation.IsCompleted)
            {
                if (await Task.WhenAny(operation, Task.Delay(Poll, wake.Token)).ConfigureAwait(false) == operation)
                    break;
                ScanFailureException? failure = null;
                if (measure && !cancel.IsCancellationRequested)
                {
                    try { peak = Math.Max(peak, _memoryBytes()); }
                    catch (Exception ex)
                    {
                        measure = false;
                        _log.Warn("Cannot measure scan memory: " + ex.Message);
                    }
                    if (peak > _options.ScanMemoryBytes)
                        failure = new ScanFailureException(ErrorCategory.OutOfResources,
                            $"Scan exceeded the private memory budget of {_options.ScanMemoryBytes >> 20} MiB.");
                }
                if (failure == null && (activity?.Idle ?? elapsed.Elapsed) >= timeout)
                    failure = new ScanFailureException(ErrorCategory.DriverFailure,
                        $"{name} stopped responding for {timeout.TotalSeconds} seconds.");
                if (failure == null && !cancel.IsCancellationRequested) continue;
                if (operation.IsCompleted) break;

                // Native cancellation callbacks can themselves block. Never run one on the reader.
                var stopping = Task.WhenAll(operation, Task.Run(() => abort.Cancel()));
                if (await Task.WhenAny(stopping, Task.Delay(_grace)).ConfigureAwait(false) != stopping)
                {
                    _abandoned = true;
                    _log.Error($"{name} ignored cancellation. The helper must exit.");
                }
                else
                {
                    try { await stopping.ConfigureAwait(false); }
                    catch (Exception ex) { _log.Debug($"{name} stopping: {ex.Message}"); }
                }
                if (failure != null && !cancel.IsCancellationRequested) throw failure;
                throw new OperationCanceledException(cancel);
            }
            wake.Cancel();
            var result = await operation.ConfigureAwait(false);
            cancel.ThrowIfCancellationRequested();
            return result;
        }
        finally
        {
            if (!Abandoned) abort.Dispose();
            if (peak > 0) _log.Info($"Peak sampled private memory (host and workers): {peak >> 20} MiB.");
        }
    }

    public void Dispose()
    {
        if (!Abandoned) _engine.Dispose();
    }

    /// <summary>
    /// Counts as activity only what shows the scan moving on: a new page, or progress that grew.
    /// A driver repeating the same value (or NaN) from a timer is still stuck.
    /// </summary>
    private sealed class ActivitySink : IScanSink
    {
        private readonly IScanSink _sink;
        private readonly object _gate = new object();
        private long _last = Stopwatch.GetTimestamp();
        private int _pageIndex = -1;
        private double _fraction;

        public ActivitySink(IScanSink sink) => _sink = sink;
        public TimeSpan Idle => TimeSpan.FromSeconds(
            (Stopwatch.GetTimestamp() - Interlocked.Read(ref _last)) / (double) Stopwatch.Frequency);

        public void Progress(int pageIndex, double fraction)
        {
            lock (_gate)
            {
                if (pageIndex != _pageIndex)
                {
                    _pageIndex = pageIndex;
                    _fraction = double.NaN;
                    Interlocked.Exchange(ref _last, Stopwatch.GetTimestamp());
                }
                if (!double.IsNaN(fraction) && !double.IsInfinity(fraction) && !(fraction <= _fraction))
                {
                    _fraction = fraction;
                    Interlocked.Exchange(ref _last, Stopwatch.GetTimestamp());
                }
            }
            _sink.Progress(pageIndex, fraction);
        }

        public void Page(ScannedPage page)
        {
            Interlocked.Exchange(ref _last, Stopwatch.GetTimestamp());
            _sink.Page(page);
            Interlocked.Exchange(ref _last, Stopwatch.GetTimestamp());
        }
    }
}
