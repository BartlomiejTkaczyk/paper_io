using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.ExceptionServices;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;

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
    // It has had its time to stop by then, so the engine is given up on at once.
    // An engine without sources limits nothing itself: it is stopped at the listing limit and
    // then gets its time to stop, like any other operation.
    public async Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel)
    {
        bool ownLimit = _engine is IScanSources;
        try
        {
            return await RunAsync("listDevices", ct => _engine.ListDevicesAsync(ct), cancel,
                ownLimit ? _options.ListTimeout + _grace : _options.ListTimeout,
                stopTimeIncluded: ownLimit).ConfigureAwait(false);
        }
        catch (ScanException) when (Abandoned && (_engine as IScanSources)?.ListedSoFar() is { } listed)
        {
            // Such a source must not hide the scanners of the others either. The engine stays
            // abandoned, so the helper still exits once this answer is sent.
            _log.Warn($"listDevices answers with the {listed.Count} scanner(s) of the sources that finished.");
            return listed;
        }
    }

    // The lookup has its own limit, so reading what a known scanner can do gets the reading limit alone.
    public async Task<ScannerCapabilities> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false)
    {
        await LookUpAsync(deviceId, cancel).ConfigureAwait(false);
        return await RunAsync("getCapabilities", ct => _engine.GetCapabilitiesAsync(deviceId, ct, allowCached),
            cancel, _options.CapsTimeout).ConfigureAwait(false);
    }

    // Looking up a TWAIN id may need a listing before the driver is opened. A WIA id never does.
    // The limit is that of a listing: the sources get their time to list and to stop, once.
    private Task LookUpAsync(string deviceId, CancellationToken cancel) =>
        _engine is IScanSources sources
            ? RunAsync("device lookup", async ct =>
            {
                await sources.FindDeviceAsync(deviceId, ct).ConfigureAwait(false);
                return true;
            }, cancel, _options.ListTimeout + _grace, stopTimeIncluded: true)
            : Task.CompletedTask;

    public async Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
    {
        // The driver window waits for the user without a limit, and such a scan reads no
        // capabilities first. Without this step nothing would bound the listing a TWAIN id may need.
        if (request.UseDriverUi) await LookUpAsync(request.DeviceId, cancel).ConfigureAwait(false);

        var activity = new ActivitySink(sink);
        await RunAsync("scan", async ct =>
        {
            await _engine.ScanAsync(request, activity, ct).ConfigureAwait(false);
            return true;
        }, cancel, request.UseDriverUi ? TimeSpan.MaxValue : _options.ScanTimeout, activity).ConfigureAwait(false);
    }

    /// <param name="stopTimeIncluded">
    /// The limit already holds the time the driver has to stop, because the engine asked it to
    /// stop earlier by itself. Running out of such a limit is not followed by that time again.
    /// </param>
    private async Task<T> RunAsync<T>(string name, Func<CancellationToken, Task<T>> run, CancellationToken cancel,
        TimeSpan timeout, ActivitySink? activity = null, bool stopTimeIncluded = false)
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
                // A page that could not be stored ends the scan. The engine stops the driver for
                // that, but a driver that does not stop must not keep this error from the client.
                Exception? failure = activity?.PageFailure;
                if (failure == null && measure && !cancel.IsCancellationRequested)
                {
                    try { peak = Math.Max(peak, _memoryBytes()); }
                    catch (Exception ex)
                    {
                        measure = false;
                        _log.Warn("Cannot measure scan memory: " + ex.Message);
                    }
                    if (peak > _options.ScanMemoryBytes)
                        failure = new ScanException(ScanErrorCategory.OutOfResources,
                            $"Scan exceeded the private memory budget of {_options.ScanMemoryBytes >> 20} MiB.");
                }
                bool timedOut = failure == null && (activity?.Idle ?? elapsed.Elapsed) >= timeout;
                if (timedOut)
                    failure = new ScanException(ScanErrorCategory.DriverFailure,
                        $"{name} stopped responding for {timeout.TotalSeconds} seconds.");
                if (failure == null && !cancel.IsCancellationRequested) continue;
                if (operation.IsCompleted) break;

                // Native cancellation callbacks can themselves block. Never run one on the reader.
                var stopping = Task.WhenAll(operation, Task.Run(() => abort.Cancel()));
                // The client's cancel is new to the driver and always gets the time to stop.
                var wait = timedOut && stopTimeIncluded && !cancel.IsCancellationRequested ? TimeSpan.Zero : _grace;
                if (await Task.WhenAny(stopping, Task.Delay(wait)).ConfigureAwait(false) != stopping)
                {
                    _abandoned = true;
                    _log.Error($"{name} ignored cancellation. The helper must exit.");
                }
                else
                {
                    try { await stopping.ConfigureAwait(false); }
                    catch (Exception ex) { _log.Debug($"{name} stopping: {ex.Message}"); }
                }
                if (failure != null && !cancel.IsCancellationRequested) ExceptionDispatchInfo.Capture(failure).Throw();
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
        private Exception? _pageFailure;

        public ActivitySink(IScanSink sink) => _sink = sink;

        /// <summary>What the first page that could not be handed on failed with, or null.</summary>
        public Exception? PageFailure => Volatile.Read(ref _pageFailure);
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

        public void Page(RawPage page)
        {
            Interlocked.Exchange(ref _last, Stopwatch.GetTimestamp());
            try
            {
                _sink.Page(page);
            }
            catch (Exception e)
            {
                Interlocked.CompareExchange(ref _pageFailure, e, null);
                throw;
            }
            Interlocked.Exchange(ref _last, Stopwatch.GetTimestamp());
        }
    }
}
