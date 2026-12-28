using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;
using PaperIo.Host.Protocol;
using PaperIo.Host.Scanning;

namespace PaperIo.Host;

/// <summary>
/// The helper's main loop: reads requests, answers them and runs at most one scan at a time.
/// Lifecycle rules (idle shutdown, exit when the client is gone) live here too.
/// See docs/protocol.md.
/// </summary>
internal sealed class HostServer
{
    public const int DefaultIdleTimeoutSeconds = 300;

    private const string EmptyDeviceId = "Device id must not be empty.";

    private static readonly TimeSpan OperationStopTimeout = SupervisedEngine.DefaultGrace + TimeSpan.FromSeconds(2);
    private static readonly TimeSpan DrainTimeout = TimeSpan.FromSeconds(2);
    private static readonly TimeSpan EngineStopTimeout = TimeSpan.FromSeconds(3);

    private readonly Stream _input;
    private readonly Func<ILog, IScanEngine> _engineFactory;
    private readonly HostLog _log;
    private readonly Action<int> _exit;
    private readonly OutboundQueue _outbound;
    private readonly SemaphoreSlim _engineGate = new SemaphoreSlim(1, 1);
    private readonly object _state = new object();
    private readonly Stopwatch _sinceActivity = Stopwatch.StartNew();

    private readonly HostOptions _options;
    private readonly CancellationTokenSource _shutdown = new();
    private SupervisedEngine? _engine;
    private bool _helloDone;
    private ActiveScan? _activeScan;
    private int _lastScanId;
    private int _pendingCalls;

    // Set under _state when the stop looks at what is running. Work is also taken under _state,
    // so the stop either sees a scan or a query, or that request finds the helper closed.
    private bool _closed;
    private int _idleTimeoutSeconds = DefaultIdleTimeoutSeconds;
    private Timer? _idleTimer;
    private int _stopping;
    private readonly ManualResetEventSlim _stopped = new ManualResetEventSlim(false);

    /// <param name="exit">Ends the process with the given exit code.</param>
    public HostServer(Stream input, Stream output, Func<ILog, IScanEngine> engineFactory, HostLog log,
        Action<int> exit, HostOptions options)
    {
        _options = options;
        _input = input;
        _engineFactory = engineFactory;
        _log = log;
        _exit = exit;
        _outbound = new OutboundQueue(output, log, () => Stop("the client stopped reading", 0));
    }

    public static string HostVersion =>
        typeof(HostServer).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion
        ?? typeof(HostServer).Assembly.GetName().Version?.ToString() ?? "unknown";

    /// <summary>
    /// Serves requests until the helper stops, whichever thread stops it. Returns only when the
    /// stop is complete.
    /// </summary>
    public void Run()
    {
        _log.Info($"paper_io_host {HostVersion} started, protocol {ProtocolVersion.Current}, pid {Process.GetCurrentProcess().Id}.");
        _idleTimer = new Timer(_ => CheckIdle(), null, TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(1));
        var reader = new FrameReader(_input);
        try
        {
            while (Volatile.Read(ref _stopping) == 0)
            {
                var frame = reader.Read();
                if (frame == null)
                {
                    Stop("the client closed the connection", 0);
                    return;
                }
                Touch();
                Handle(frame.Text);
            }
        }
        catch (Exception e) when (Volatile.Read(ref _stopping) == 0)
        {
            _log.Error("The request stream is broken.", e);
            Stop("the request stream is broken", 2);
        }
        finally
        {
            // Another thread may still be stopping the helper. It decides the exit code and tidies
            // up, so this thread must not return, and end the process with that, before it is done.
            if (Volatile.Read(ref _stopping) != 0) _stopped.Wait();
        }
    }

    private void Handle(string json)
    {
        Request request;
        try
        {
            request = MessageCodec.ParseRequest(json);
        }
        catch (InvalidMessageException e)
        {
            _log.Warn("Invalid request: " + e.Message);
            Reply(Response.Fail(e.RequestId, new ErrorInfo(ProtocolErrors.InvalidRequest, e.Message)));
            return;
        }

        _log.Debug($"Request {request.Id}: {request.Params.Method}");
        switch (request.Params)
        {
            case HelloParams hello:
                HandleHello(request.Id, hello);
                return;
            case PingParams _:
                Reply(Response.Ok(request.Id, new EmptyResult()));
                return;
            case ShutdownParams _:
                Reply(Response.Ok(request.Id, new EmptyResult()));
                Stop("the client asked for shutdown", 0);
                return;
        }

        if (!_helloDone)
        {
            Reject(request.Id, "The first request must be 'hello'.");
            return;
        }

        // A helper on its way out takes no new work and says nothing about it. The client sends a
        // query that got no answer again, to a new helper; an answer from here, such as "a scan
        // is running", it would take for the result.
        if (IsGoingDown && request.Params is not CancelScanParams)
        {
            LeaveUnanswered(request.Id);
            return;
        }

        switch (request.Params)
        {
            case ListDevicesParams _:
                RunEngineCall(request.Id, async engine =>
                    new ListDevicesResult { Devices = await engine.ListDevicesAsync(_shutdown.Token).ConfigureAwait(false) });
                break;
            case GetCapabilitiesParams caps:
                if (string.IsNullOrWhiteSpace(caps.DeviceId))
                {
                    Reject(request.Id, EmptyDeviceId);
                    break;
                }
                RunEngineCall(request.Id, async engine =>
                {
                    var result = await engine.GetCapabilitiesAsync(caps.DeviceId, _shutdown.Token).ConfigureAwait(false);
                    return new CapabilitiesResult { Caps = result };
                });
                break;
            case StartScanParams start:
                HandleStartScan(request.Id, start);
                break;
            case CancelScanParams cancel:
                HandleCancel(request.Id, cancel);
                break;
        }
    }

    /// <summary>True once the helper is stopping, or has given up on a driver and stops for that next.</summary>
    private bool IsGoingDown => Volatile.Read(ref _stopping) != 0 || _engine?.Abandoned == true;

    private void LeaveUnanswered(int id) =>
        _log.Info($"Request {id} is left unanswered: the helper is going down.");

    private void HandleHello(int id, HelloParams hello)
    {
        if (_helloDone)
        {
            Reject(id, "'hello' was already sent.");
            return;
        }
        if (hello.LogFile != null && !_log.Open(hello.LogFile))
        {
            // Diagnostics are optional; scanning still works without them.
        }
        if (hello.ProtocolVersion != ProtocolVersion.Current)
        {
            string message = $"The helper speaks protocol {ProtocolVersion.Current}, the client asked for {hello.ProtocolVersion}.";
            _log.Error(message);
            Reply(Response.Fail(id, new ErrorInfo(ProtocolErrors.VersionMismatch, message)));
            Stop("protocol version mismatch", 3);
            return;
        }
        if (hello.IdleTimeoutSeconds != null && hello.IdleTimeoutSeconds < 0)
        {
            Reject(id, "idleTimeoutSeconds must not be negative.");
            return;
        }
        if (hello.ParentProcessId != null && hello.ParentProcessId <= 0)
        {
            Reject(id, "parentProcessId must be positive.");
            return;
        }

        if (hello.IdleTimeoutSeconds != null)
            Volatile.Write(ref _idleTimeoutSeconds, hello.IdleTimeoutSeconds.Value);
        if (hello.ParentProcessId != null && !WatchParent(hello.ParentProcessId.Value)) return;
        if (Volatile.Read(ref _stopping) != 0) return;

        _helloDone = true;
        _log.Info($"Client connected. Idle timeout: {Volatile.Read(ref _idleTimeoutSeconds)} s.");
        Reply(Response.Ok(id, new HelloResult
        {
            ProtocolVersion = ProtocolVersion.Current,
            HostVersion = HostVersion,
        }));
    }

    private void HandleStartScan(int id, StartScanParams start)
    {
        if (string.IsNullOrWhiteSpace(start.DeviceId))
        {
            Reject(id, EmptyDeviceId);
            return;
        }
        try
        {
            SettingsValidator.CheckRequest(start.Settings, start.Output, start.UseDriverUi);
        }
        catch (Exception e)
        {
            Reject(id, e is InvalidSettingsException
                ? e.Message
                : $"Cannot use output directory '{start.Output.Directory}': {e.Message}");
            return;
        }

        // A second scan is refused before its folder is touched. The slot itself is taken below.
        lock (_state)
        {
            if (_activeScan != null)
            {
                Reject(id, "A scan is already running.");
                return;
            }
        }
        try
        {
            Directory.CreateDirectory(start.Output.Directory);
        }
        catch (Exception e)
        {
            Reject(id, $"Cannot use output directory '{start.Output.Directory}': {e.Message}");
            return;
        }

        var store = new PageStore(start.Output, DateTime.UtcNow, _log);
        var plan = new ScanPlan
        {
            DeviceId = start.DeviceId,
            UseDriverUi = start.UseDriverUi,
            ParentWindow = new IntPtr(start.ParentWindow ?? 0),
            Settings = start.Settings,
        };

        // Taking the slot, queueing the response and starting the task are one step for a stop on
        // another thread. It either finds the helper without this scan, and the request finds it
        // closed, or it finds the scan together with the task it has to wait for.
        lock (_state)
        {
            if (_closed)
            {
                LeaveUnanswered(id);
                return;
            }
            if (_activeScan != null)
            {
                Reject(id, "A scan is already running.");
                return;
            }
            var scan = new ActiveScan(++_lastScanId);
            var events = new ScanEvents(this, scan);
            _activeScan = scan;
            _log.Info($"Scan {scan.Id} requested on '{start.DeviceId}': {Describe(start)}");

            // The response is queued before the scan starts, so it always precedes the scan's events.
            Reply(Response.Ok(id, new StartScanResult { ScanId = scan.Id }));
            scan.Task = Task.Run(() => RunScanAsync(scan, plan, store, events));
        }
    }

    /// <summary>
    /// Every accepted scan ends with exactly one final event, also when the helper stops before
    /// the session starts. Stop waits for this task before draining the queue, so it gets sent.
    /// </summary>
    private async Task RunScanAsync(ActiveScan scan, ScanPlan plan, PageStore store, ScanEvents events)
    {
        using var cancel = CancellationTokenSource.CreateLinkedTokenSource(scan.Cancel.Token, _shutdown.Token);
        bool gateTaken = false;
        try
        {
            await _engineGate.WaitAsync(cancel.Token).ConfigureAwait(false);
            gateTaken = true;
            scan.HasEngine = true;
            if (Volatile.Read(ref _stopping) != 0) throw new OperationCanceledException();
            IScanEngine engine;
            try
            {
                engine = Engine();
            }
            catch (Exception e)
            {
                _log.Error("The scan engine could not start.", e);
                events.End(ScanOutcome.Failed(ScanErrorCategory.DriverFailure,
                    "The scan engine could not start: " + e.Message, 0));
                return;
            }
            var session = new ScanSession(plan, engine,
                (deviceId, token) => engine.GetCapabilitiesAsync(deviceId, token, allowCached: true),
                store, events, _log);
            await session.RunAsync(cancel.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            // Only reached before the session started: a session always ends the scan itself.
            // The helper also stops when the driver of an earlier request ignored cancellation.
            // Nobody cancelled a scan that waited for the engine then, so it must not say so.
            if (_engine?.Abandoned == true && !scan.Cancel.IsCancellationRequested)
            {
                _log.Error($"Scan {scan.Id} could not start: the driver of an earlier request did not stop.");
                events.End(ScanOutcome.Failed(ScanErrorCategory.DriverFailure,
                    "The scan could not start: the driver of an earlier request did not stop.", 0));
            }
            else
            {
                events.End(ScanOutcome.Failed(ScanErrorCategory.Cancelled, "The scan was cancelled.", 0));
            }
        }
        finally
        {
            if (gateTaken) ReleaseEngine();
            Touch();
        }
    }

    private void HandleCancel(int id, CancelScanParams cancel)
    {
        lock (_state)
        {
            if (_activeScan != null && _activeScan.Id == cancel.ScanId)
            {
                _log.Info($"Scan {cancel.ScanId}: cancel requested.");
                _activeScan.Cancel.Cancel();
            }
        }
        // Cancelling a scan that already ended is not an error: the two can cross on the wire.
        Reply(Response.Ok(id, new EmptyResult()));
    }

    /// <summary>Runs a device query off the reader thread, so requests keep being read.</summary>
    private void RunEngineCall(int id, Func<IScanEngine, Task<ResultBody>> call)
    {
        lock (_state)
        {
            if (_closed)
            {
                LeaveUnanswered(id);
                return;
            }
            if (_activeScan != null)
            {
                Reject(id, "Not available while a scan is running.");
                return;
            }
            _pendingCalls++;
        }
        Task.Run(async () =>
        {
            bool gateTaken = false;
            try
            {
                await _engineGate.WaitAsync(_shutdown.Token).ConfigureAwait(false);
                gateTaken = true;
                if (Volatile.Read(ref _stopping) != 0) return;
                Reply(Response.Ok(id, await call(Engine()).ConfigureAwait(false)));
            }
            catch (OperationCanceledException) when (Volatile.Read(ref _stopping) != 0)
            {
            }
            catch (ScanException e)
            {
                _log.Error($"Request {id} failed: {e.Category}: {e.Message}", e.InnerException);
                Reply(Response.Fail(id, new ErrorInfo(ProtocolNames.Categories.Name(e.Category), e.Message)));
            }
            catch (Exception e)
            {
                _log.Error($"Request {id} failed.", e);
                Reply(Response.Fail(id, new ErrorInfo(ProtocolNames.Categories.Name(ScanErrorCategory.Unknown),
                    e.GetType().Name + ": " + e.Message)));
            }
            finally
            {
                Touch();
                lock (_state)
                {
                    if (--_pendingCalls == 0) Monitor.PulseAll(_state);
                }
                if (gateTaken) ReleaseEngine();
            }
        });
    }

    /// <summary>Created on first use and only ever used while holding the engine gate.</summary>
    private IScanEngine Engine() => _engine ??= new SupervisedEngine(_engineFactory(_log), _log, _options);

    private void ReleaseEngine()
    {
        if (_engine?.Abandoned == true)
        {
            // No other call may enter a context still running unresponsive SDK code.
            Stop("a driver ignored cancellation", 4);
            return;
        }
        _engineGate.Release();
    }

    private void Reply(Response response) => _outbound.Send(MessageCodec.Serialize(response));

    private void Reject(int id, string message)
    {
        _log.Warn($"Request {id} rejected: {message}");
        Reply(Response.Fail(id, new ErrorInfo(ProtocolErrors.InvalidRequest, message)));
    }

    private void Touch() => _sinceActivity.Restart();

    private void CheckIdle()
    {
        int idleTimeout = Volatile.Read(ref _idleTimeoutSeconds);
        if (idleTimeout <= 0) return;
        lock (_state)
        {
            if (_activeScan != null || _pendingCalls > 0) return;
        }
        if (_outbound.IsBusy)
        {
            // A slow client is still reading; idle time counts from the last byte sent.
            Touch();
            return;
        }
        if (_sinceActivity.Elapsed.TotalSeconds >= idleTimeout)
            Stop($"idle for {idleTimeout} s", 0);
    }

    private bool WatchParent(int processId)
    {
        Process parent;
        try
        {
            parent = Process.GetProcessById(processId);
        }
        catch (Exception)
        {
            Stop($"the client process {processId} is not running", 0);
            return false;
        }
        var watcher = new Thread(() =>
        {
            using (parent)
            {
                try
                {
                    parent.WaitForExit();
                }
                catch (Exception e)
                {
                    _log.Warn("Cannot watch the client process: " + e.Message);
                    return;
                }
            }
            Stop("the client process exited", 0);
        }) { IsBackground = true, Name = "paper_io parent watch" };
        watcher.Start();
        return true;
    }

    /// <summary>Stops the helper once: ends a running scan and exits.</summary>
    private void Stop(string reason, int exitCode)
    {
        if (Interlocked.Exchange(ref _stopping, 1) != 0) return;
        try
        {
            StopNow(reason, exitCode);
        }
        finally
        {
            _stopped.Set();
        }
    }

    private void StopNow(string reason, int exitCode)
    {
        _log.Info($"Stopping: {reason}.");
        _idleTimer?.Dispose();
        _shutdown.Cancel();

        ActiveScan? scan;
        lock (_state)
        {
            // From here on no scan and no query is taken, so what is seen now is all there is.
            _closed = true;
            scan = _activeScan;
        }
        bool abandoned = _engine?.Abandoned == true;
        // A scan the abandoned driver was running has ended already, and may be what stops the
        // helper. One that still waits for the engine ends on the shutdown signal alone: nobody
        // cancelled it, and it reports the driver. Its last event must be queued before the drain.
        if (scan != null && !(abandoned && scan.HasEngine))
        {
            if (!abandoned) scan.Cancel.Cancel();
            try
            {
                if (!scan.Task.Wait(OperationStopTimeout))
                    _log.Warn("The running scan did not stop in time.");
            }
            catch (Exception e)
            {
                _log.Error("The running scan failed while stopping.", e);
            }
        }

        if (!WaitForPendingCalls(OperationStopTimeout))
            _log.Warn("A running device query did not stop in time.");

        if (!_outbound.Drain(DrainTimeout)) _log.Warn("Not everything could be sent before stopping.");
        _outbound.Dispose();

        var engine = _engine;
        if (engine != null && !engine.Abandoned && _engineGate.Wait(EngineStopTimeout))
        {
            // A driver that hangs must not keep the helper alive.
            var dispose = Task.Run(() => engine.Dispose());
            try
            {
                if (!dispose.Wait(EngineStopTimeout)) _log.Warn("The scan engine did not shut down in time.");
            }
            catch (Exception e)
            {
                _log.Error("The scan engine failed while shutting down.", e);
            }
        }

        // A driver may ignore cancellation only while a stop for another reason is in progress;
        // the exit code must still tell the client that this process could not stop cleanly.
        if (_engine?.Abandoned == true && exitCode != 4)
        {
            _log.Warn($"A driver ignored cancellation; exiting with code 4 instead of {exitCode}.");
            exitCode = 4;
        }
        _log.Info("Stopped.");
        _log.Dispose();
        _exit(exitCode);
    }

    private bool WaitForPendingCalls(TimeSpan timeout)
    {
        var deadline = Stopwatch.StartNew();
        lock (_state)
        {
            while (_pendingCalls > 0 && _engine?.Abandoned != true)
            {
                var remaining = timeout - deadline.Elapsed;
                if (remaining <= TimeSpan.Zero || !Monitor.Wait(_state, remaining))
                    return false;
            }
            return true;
        }
    }

    private static string Describe(StartScanParams start)
    {
        var o = start.Output;
        string output = $"{o.Format} to {o.Directory}";
        if (start.UseDriverUi || start.Settings == null) return "driver window, " + output;
        var s = start.Settings;
        return $"{s.PaperSource}, {s.Resolution} DPI, {s.ColorMode}, {s.PageSize}, " +
               $"brightness {s.Brightness}, contrast {s.Contrast}, " +
               $"resolution policy {s.UnsupportedResolution}, page policy {s.OversizedPage}, {output}";
    }

    private sealed class ActiveScan
    {
        public ActiveScan(int id)
        {
            Id = id;
        }

        public int Id { get; }
        public CancellationTokenSource Cancel { get; } = new CancellationTokenSource();

        /// <summary>Set under the lock that publishes the scan, so whoever finds the scan finds it.</summary>
        public Task Task { get; set; } = System.Threading.Tasks.Task.CompletedTask;

        /// <summary>Set once the scan holds the engine. Until then it only waits for it.</summary>
        public volatile bool HasEngine;
    }

    /// <summary>Turns what a session reports into protocol events.</summary>
    private sealed class ScanEvents : IScanEvents
    {
        private readonly HostServer _server;
        private readonly ActiveScan _scan;

        public ScanEvents(HostServer server, ActiveScan scan)
        {
            _server = server;
            _scan = scan;
        }

        public void Page(StoredPage page)
        {
            var e = new PageEvent
            {
                ScanId = _scan.Id,
                Index = page.Index,
                Width = page.Info.Width,
                Height = page.Info.Height,
                DpiX = page.Info.DpiX,
                DpiY = page.Info.DpiY,
                ColorMode = page.Info.ColorMode,
                Format = page.Format,
                Path = page.Path,
            };
            _server._outbound.Send(MessageCodec.Serialize(e));
        }

        public void End(ScanOutcome outcome)
        {
            EventMessage e = outcome.Success
                ? new FinishedEvent { ScanId = _scan.Id, PageCount = outcome.PageCount }
                : new ErrorEvent
                {
                    ScanId = _scan.Id,
                    Category = outcome.Category,
                    Message = outcome.Message,
                    PageCount = outcome.PageCount,
                };
            string json = MessageCodec.Serialize(e);
            lock (_server._state)
            {
                // Only advertise a free slot if the context can actually serve another scan.
                if (_server._activeScan == _scan && _server._engine?.Abandoned != true)
                    _server._activeScan = null;
                // Queued under the lock that guards the slot, so the response that accepts the next
                // scan always comes after this event.
                _server._outbound.Send(json);
            }
        }
    }
}
