using System;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;

namespace PaperIo.Host.Scanning;

/// <summary>How a scan ended.</summary>
internal sealed class ScanOutcome
{
    private ScanOutcome(bool success, ScanErrorCategory category, string message, int pageCount)
    {
        Success = success;
        Category = category;
        Message = message;
        PageCount = pageCount;
    }

    public bool Success { get; }
    public ScanErrorCategory Category { get; }
    public string Message { get; }
    public int PageCount { get; }

    public static ScanOutcome Finished(int pageCount) =>
        new ScanOutcome(true, ScanErrorCategory.Unknown, "", pageCount);

    public static ScanOutcome Failed(ScanErrorCategory category, string message, int pageCount) =>
        new ScanOutcome(false, category, message, pageCount);
}

/// <summary>Where a session reports to. Calls arrive in order; <see cref="End"/> is last.</summary>
internal interface IScanEvents
{
    void Page(StoredPage page);
    void End(ScanOutcome outcome);
}

/// <summary>What a session needs to know about the request, independent of the wire format.</summary>
internal sealed class ScanPlan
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
    private readonly ScanPlan _plan;
    private readonly IScanEngine _engine;
    private readonly Func<string, CancellationToken, Task<ScannerCapabilities>> _getCaps;
    private readonly PageStore _store;
    private readonly IScanEvents _events;
    private readonly ILog _log;

    public ScanSession(ScanPlan plan, IScanEngine engine, Func<string, CancellationToken, Task<ScannerCapabilities>> getCaps,
        PageStore store, IScanEvents events, ILog log)
    {
        _plan = plan;
        _engine = engine;
        _getCaps = getCaps;
        _store = store;
        _events = events;
        _log = log;
    }

    /// <summary>Never throws. Always ends with exactly one call to <see cref="IScanEvents.End"/>.</summary>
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
        var outcome = Decide(error, cancel.IsCancellationRequested, sink.PageCount, _plan.UseDriverUi,
            _plan.Settings?.PaperSource);
        if (outcome.Success) _log.Info($"Scan finished with {outcome.PageCount} page(s).");
        else if (error != null && outcome.Category != ScanErrorCategory.Cancelled)
            _log.Error($"Scan failed after {outcome.PageCount} page(s): {outcome.Category}: {outcome.Message}", error);
        else _log.Info($"Scan ended after {outcome.PageCount} page(s): {outcome.Category}: {outcome.Message}");
        _events.End(outcome);
    }

    /// <summary>
    /// Turns the raw result of a scan into its outcome. Holds the empty-feeder rule from
    /// docs/architecture.md, "Pusty podajnik".
    /// </summary>
    internal static ScanOutcome Decide(Exception? error, bool cancelRequested, int pageCount, bool useDriverUi,
        PaperSource? source)
    {
        if (cancelRequested)
            return ScanOutcome.Failed(ScanErrorCategory.Cancelled, "The scan was cancelled.", pageCount);

        // Only the client cancels a scan. A cancellation it did not ask for means the driver or
        // the library gave the scan up, and the application must not take that for its own cancel.
        if (error is OperationCanceledException)
            return ScanOutcome.Failed(ScanErrorCategory.DriverFailure, "The scan was cancelled, but not by the client.",
                pageCount);

        // With the driver window the plugin does not know which paper source the user picked.
        bool feederRule = !useDriverUi;

        if (error == null)
        {
            if (feederRule && pageCount == 0 && source != null && source != PaperSource.Flatbed)
            {
                return ScanOutcome.Failed(ScanErrorCategory.NoPaper,
                    "The scan ended without pages and without an error, so the feeder is taken to be empty.", 0);
            }
            return ScanOutcome.Finished(pageCount);
        }

        if (error is ScanException failure)
        {
            if (feederRule && failure.Category == ScanErrorCategory.NoPaper && pageCount > 0)
                return ScanOutcome.Finished(pageCount);
            return ScanOutcome.Failed(failure.Category, failure.Message, pageCount);
        }

        if (error is OutOfMemoryException)
            return ScanOutcome.Failed(ScanErrorCategory.OutOfResources, "The helper ran out of memory.", pageCount);

        return ScanOutcome.Failed(ScanErrorCategory.Unknown, error.GetType().Name + ": " + error.Message, pageCount);
    }

    private async Task<EngineScanRequest> BuildRequestAsync(CancellationToken cancel)
    {
        var request = new EngineScanRequest
        {
            DeviceId = _plan.DeviceId,
            UseDriverUi = _plan.UseDriverUi,
            ParentWindow = _plan.ParentWindow,
        };
        if (_plan.UseDriverUi) return request;

        var settings = _plan.Settings ?? throw new InvalidOperationException("Settings are required.");
        var caps = await _getCaps(_plan.DeviceId, cancel).ConfigureAwait(false);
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
        private readonly object _eventsGate = new object();
        private int _pageCount;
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
            lock (_eventsGate) _closed = true;
        }

        /// <summary>
        /// Nothing is reported for progress. It only tells the supervisor that the scan is moving;
        /// see <see cref="SupervisedEngine"/>.
        /// </summary>
        public void Progress(int pageIndex, double fraction)
        {
        }

        public void Page(RawPage page)
        {
            int index;
            lock (_eventsGate)
            {
                if (_closed) return;
                index = _pageCount;
            }
            var stored = _session._store.Save(page, index);
            lock (_eventsGate)
            {
                if (_closed)
                {
                    _session._store.Discard(stored);
                    return;
                }
                Interlocked.Increment(ref _pageCount);
                _session._events.Page(stored);
            }
        }
    }
}
