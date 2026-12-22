using System;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;
using PaperIo.Host.Logging;

namespace PaperIo.Host.Scanning;

/// <summary>How a scan ended.</summary>
internal sealed class ScanOutcome
{
    private ScanOutcome(bool success, ErrorCategory category, string message, int pageCount)
    {
        Success = success;
        Category = category;
        Message = message;
        PageCount = pageCount;
    }

    public bool Success { get; }
    public ErrorCategory Category { get; }
    public string Message { get; }
    public int PageCount { get; }

    public static ScanOutcome Finished(int pageCount) =>
        new ScanOutcome(true, ErrorCategory.Unknown, "", pageCount);

    public static ScanOutcome Failed(ErrorCategory category, string message, int pageCount) =>
        new ScanOutcome(false, category, message, pageCount);
}

/// <summary>Where a session reports to. Calls arrive in order; <see cref="End"/> is last.</summary>
internal interface IScanOutput
{
    void Page(StoredPage page);
    void Progress(int pageIndex, double fraction);
    void End(ScanOutcome outcome);
}

/// <summary>What a session needs to know about the request, independent of the wire format.</summary>
internal sealed class ScanJob
{
    public string DeviceId { get; set; } = "";
    public bool UseDriverUi { get; set; }
    public IntPtr ParentWindow { get; set; }

    /// <summary>Null only with <see cref="UseDriverUi"/>.</summary>
    public ScanSettings? Settings { get; set; }
}

/// <summary>
/// Runs one scan: checks the settings against the device, drives the engine, stores each page and
/// decides how the scan ended. The rules here are the same for every engine and technology.
/// </summary>
internal sealed class ScanSession
{
    private static readonly TimeSpan ProgressInterval = TimeSpan.FromMilliseconds(100);

    private readonly ScanJob _job;
    private readonly IScanEngine _engine;
    private readonly Func<string, CancellationToken, Task<DeviceCaps>> _getCaps;
    private readonly PageStore _store;
    private readonly IScanOutput _output;
    private readonly ILog _log;

    public ScanSession(ScanJob job, IScanEngine engine, Func<string, CancellationToken, Task<DeviceCaps>> getCaps,
        PageStore store, IScanOutput output, ILog log)
    {
        _job = job;
        _engine = engine;
        _getCaps = getCaps;
        _store = store;
        _output = output;
        _log = log;
    }

    /// <summary>Never throws. Always ends with exactly one call to <see cref="IScanOutput.End"/>.</summary>
    public async Task RunAsync(CancellationToken cancel)
    {
        var sink = new Sink(this);
        Exception? error = null;
        try
        {
            _store.Prepare();
            var request = await BuildRequestAsync(cancel).ConfigureAwait(false);
            cancel.ThrowIfCancellationRequested();
            await _engine.ScanAsync(request, sink, cancel).ConfigureAwait(false);
        }
        catch (Exception e)
        {
            error = e;
        }

        sink.Close();
        var outcome = Decide(error, cancel.IsCancellationRequested, sink.PageCount, _job.UseDriverUi,
            _job.Settings?.PaperSource);
        if (outcome.Success) _log.Info($"Scan finished with {outcome.PageCount} page(s).");
        else if (error != null && outcome.Category != ErrorCategory.Cancelled)
            _log.Error($"Scan failed after {outcome.PageCount} page(s): {outcome.Category}: {outcome.Message}", error);
        else _log.Info($"Scan ended after {outcome.PageCount} page(s): {outcome.Category}: {outcome.Message}");
        _output.End(outcome);
    }

    /// <summary>
    /// Turns the raw result of a scan into its outcome. Holds the empty-feeder rule from
    /// docs/architecture.md, "Pusty podajnik".
    /// </summary>
    internal static ScanOutcome Decide(Exception? error, bool cancelRequested, int pageCount, bool useDriverUi,
        PaperSource? source)
    {
        if (cancelRequested || error is OperationCanceledException)
            return ScanOutcome.Failed(ErrorCategory.Cancelled, "The scan was cancelled.", pageCount);

        // With the driver window the plugin does not know which paper source the user picked.
        bool feederRule = !useDriverUi;

        if (error == null)
        {
            if (feederRule && pageCount == 0 && source != null && source != PaperSource.Flatbed)
            {
                return ScanOutcome.Failed(ErrorCategory.NoPaper,
                    "The scan ended without pages and without an error, so the feeder is taken to be empty.", 0);
            }
            return ScanOutcome.Finished(pageCount);
        }

        if (error is ScanFailureException failure)
        {
            if (feederRule && failure.Category == ErrorCategory.NoPaper && pageCount > 0)
                return ScanOutcome.Finished(pageCount);
            return ScanOutcome.Failed(failure.Category, failure.Message, pageCount);
        }

        if (error is OutOfMemoryException)
            return ScanOutcome.Failed(ErrorCategory.OutOfResources, "The helper ran out of memory.", pageCount);

        return ScanOutcome.Failed(ErrorCategory.Unknown, error.GetType().Name + ": " + error.Message, pageCount);
    }

    private async Task<EngineScanRequest> BuildRequestAsync(CancellationToken cancel)
    {
        var request = new EngineScanRequest
        {
            DeviceId = _job.DeviceId,
            UseDriverUi = _job.UseDriverUi,
            ParentWindow = _job.ParentWindow,
        };
        if (_job.UseDriverUi) return request;

        var settings = _job.Settings ?? throw new InvalidOperationException("Settings are required.");
        var caps = await _getCaps(_job.DeviceId, cancel).ConfigureAwait(false);
        var effective = SettingsValidator.Resolve(settings, caps);
        if (effective.Resolution != settings.Resolution)
            _log.Info($"Resolution {settings.Resolution} DPI is not supported; using {effective.Resolution} DPI.");
        if (effective.PageSize != settings.PageSize)
            _log.Info($"Page size {settings.PageSize} reduced to {effective.PageSize} to fit the scan area.");

        request.PaperSource = effective.PaperSource;
        request.Resolution = effective.Resolution;
        request.ColorMode = effective.ColorMode;
        request.PageSize = effective.PageSize;
        request.Brightness = effective.Brightness;
        request.Contrast = effective.Contrast;
        return request;
    }

    private sealed class Sink : IScanSink
    {
        private readonly ScanSession _session;
        private readonly Stopwatch _sinceProgress = Stopwatch.StartNew();
        private readonly object _outputGate = new object();
        private int _pageCount;
        private bool _anyProgress;
        private int _completedPage = -1;
        private bool _closed;

        public Sink(ScanSession session)
        {
            _session = session;
        }

        public int PageCount => Volatile.Read(ref _pageCount);

        /// <summary>
        /// Ignore late SDK timers and callbacks from a driver that ignored cancellation.
        /// Never hold the gate during file IO, which might itself be stalled.
        /// </summary>
        public void Close()
        {
            lock (_outputGate) _closed = true;
        }

        public void Progress(int pageIndex, double fraction)
        {
            if (double.IsNaN(fraction) || double.IsInfinity(fraction)) return;
            lock (_outputGate)
            {
                if (_closed) return;
                // Progress is advisory: drop updates that come faster than anyone can show them.
                // A page's completion is let through once, so the last value shown is 100%.
                bool completes = fraction >= 1 && pageIndex != _completedPage;
                if (_anyProgress && !completes && _sinceProgress.Elapsed < ProgressInterval) return;
                if (fraction >= 1) _completedPage = pageIndex;
                _anyProgress = true;
                _sinceProgress.Restart();
                _session._output.Progress(pageIndex, Math.Max(0, Math.Min(1, fraction)));
            }
        }

        public void Page(ScannedPage page)
        {
            int index;
            lock (_outputGate)
            {
                if (_closed) return;
                index = _pageCount;
            }
            var stored = _session._store.Save(page, index);
            lock (_outputGate)
            {
                if (_closed)
                {
                    _session._store.Discard(stored);
                    return;
                }
                Interlocked.Increment(ref _pageCount);
                _session._output.Page(stored);
            }
        }
    }
}
