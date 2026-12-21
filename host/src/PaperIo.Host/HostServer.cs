using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;
using PaperIo.Host.Logging;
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

    private static readonly TimeSpan CapsCacheLifetime = TimeSpan.FromMinutes(5);
    private static readonly TimeSpan ScanStopTimeout = TimeSpan.FromSeconds(5);
    private static readonly TimeSpan DrainTimeout = TimeSpan.FromSeconds(2);
    private static readonly TimeSpan EngineStopTimeout = TimeSpan.FromSeconds(3);

    private readonly Stream _input;
    private readonly Func<ILog, IScanEngine> _engineFactory;
    private readonly HostLog _log;
    private readonly Action<int> _exit;
    private readonly OutboundQueue _outbound;
    private readonly SemaphoreSlim _engineGate = new SemaphoreSlim(1, 1);
    private readonly object _state = new object();
    private readonly Dictionary<string, CachedCaps> _capsCache = new Dictionary<string, CachedCaps>();
    private readonly Stopwatch _sinceActivity = Stopwatch.StartNew();

    private IScanEngine? _engine;
    private TempFolder? _temp;
    private string _tempRoot = TempFolder.DefaultRoot;
    private bool _helloDone;
    private ActiveScan? _activeScan;
    private int _lastScanId;
    private int _pendingCalls;
    private int _idleTimeoutSeconds = DefaultIdleTimeoutSeconds;
    private Timer? _idleTimer;
    private int _stopping;

    /// <param name="exit">Ends the process with the given exit code.</param>
    public HostServer(Stream input, Stream output, Func<ILog, IScanEngine> engineFactory, HostLog log,
        Action<int> exit)
    {
        _input = input;
        _engineFactory = engineFactory;
        _log = log;
        _exit = exit;
        _outbound = new OutboundQueue(output, log, () => Stop("the client stopped reading", 0));
    }

    public static string HostVersion =>
        typeof(HostServer).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion
        ?? typeof(HostServer).Assembly.GetName().Version?.ToString() ?? "unknown";

    /// <summary>Serves requests until the client goes away or asks for shutdown.</summary>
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
                if (frame.Kind != FrameKind.Json) throw new FramingException("The client sent a binary frame.");
                Touch();
                Handle(frame.Text);
            }
        }
        catch (Exception e) when (Volatile.Read(ref _stopping) == 0)
        {
            _log.Error("The request stream is broken.", e);
            Stop("the request stream is broken", 2);
        }
    }

    private void Handle(string json)
    {
        Request request;
        try
        {
            request = MessageSerializer.ParseRequest(json);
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

        switch (request.Params)
        {
            case ListDevicesParams _:
                RunEngineCall(request.Id, async engine =>
                    new ListDevicesResult { Devices = await engine.ListDevicesAsync(CancellationToken.None).ConfigureAwait(false) });
                break;
            case GetCapabilitiesParams caps:
                RunEngineCall(request.Id, async engine =>
                {
                    var result = await engine.GetCapabilitiesAsync(caps.DeviceId, CancellationToken.None).ConfigureAwait(false);
                    Remember(caps.DeviceId, result);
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

        if (!string.IsNullOrWhiteSpace(hello.TempDir)) _tempRoot = hello.TempDir!;
        if (hello.IdleTimeoutSeconds != null) _idleTimeoutSeconds = hello.IdleTimeoutSeconds.Value;
        if (hello.ParentProcessId != null) WatchParent(hello.ParentProcessId.Value);
        if (Volatile.Read(ref _stopping) != 0) return;
        try
        {
            _temp = new TempFolder(_tempRoot, _log);
        }
        catch (Exception e)
        {
            _log.Error($"Cannot use temporary folder {_tempRoot}.", e);
            Reject(id, $"Cannot use temporary folder '{_tempRoot}': {e.Message}");
            return;
        }

        _helloDone = true;
        _log.Info($"Client connected. Temporary folder: {_temp.Path}. Idle timeout: {_idleTimeoutSeconds} s.");
        Reply(Response.Ok(id, new HelloResult
        {
            ProtocolVersion = ProtocolVersion.Current,
            HostVersion = HostVersion,
        }));
    }

    private void HandleStartScan(int id, StartScanParams start)
    {
        try
        {
            SettingsValidator.CheckRequest(start.Settings, start.Output, start.UseDriverUi);
            if (start.Output.Delivery == Delivery.File) Directory.CreateDirectory(start.Output.Directory!);
        }
        catch (Exception e)
        {
            Reject(id, e is InvalidSettingsException
                ? e.Message
                : $"Cannot use output directory '{start.Output.Directory}': {e.Message}");
            return;
        }

        ActiveScan scan;
        lock (_state)
        {
            if (_activeScan != null)
            {
                Reject(id, "A scan is already running.");
                return;
            }
            scan = new ActiveScan(++_lastScanId);
            _activeScan = scan;
        }

        var store = new PageStore(start.Output, _temp!.Path, scan.Id, DateTime.UtcNow, _log);
        var job = new ScanJob
        {
            DeviceId = start.DeviceId,
            UseDriverUi = start.UseDriverUi,
            ParentWindow = new IntPtr(start.ParentWindow ?? 0),
            Settings = start.Settings,
        };
        var output = new ScanOutput(this, scan, store);
        _log.Info($"Scan {scan.Id} requested on '{start.DeviceId}': {Describe(start)}");

        // The response is queued before the scan starts, so it always precedes the scan's events.
        Reply(Response.Ok(id, new StartScanResult { ScanId = scan.Id }));
        scan.Task = Task.Run(async () =>
        {
            await _engineGate.WaitAsync().ConfigureAwait(false);
            try
            {
                IScanEngine engine;
                try
                {
                    engine = Engine();
                }
                catch (Exception e)
                {
                    _log.Error("The scan engine could not start.", e);
                    output.End(ScanOutcome.Failed(ErrorCategory.DriverFailure,
                        "The scan engine could not start: " + e.Message, 0));
                    return;
                }
                var session = new ScanSession(job, engine, CapsForScan, store, output, _log);
                await session.RunAsync(scan.Cancel.Token).ConfigureAwait(false);
            }
            finally
            {
                _engineGate.Release();
                Touch();
            }
        });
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
            if (_activeScan != null)
            {
                Reject(id, "Not available while a scan is running.");
                return;
            }
            _pendingCalls++;
        }
        Task.Run(async () =>
        {
            await _engineGate.WaitAsync().ConfigureAwait(false);
            try
            {
                Reply(Response.Ok(id, await call(Engine()).ConfigureAwait(false)));
            }
            catch (ScanFailureException e)
            {
                _log.Error($"Request {id} failed: {e.Category}: {e.Message}", e.InnerException);
                Reply(Response.Fail(id, new ErrorInfo(Names.Categories.Name(e.Category), e.Message)));
            }
            catch (Exception e)
            {
                _log.Error($"Request {id} failed.", e);
                Reply(Response.Fail(id, new ErrorInfo(Names.Categories.Name(ErrorCategory.Unknown),
                    e.GetType().Name + ": " + e.Message)));
            }
            finally
            {
                _engineGate.Release();
                lock (_state) _pendingCalls--;
                Touch();
            }
        });
    }

    /// <summary>Created on first use and only ever used while holding the engine gate.</summary>
    private IScanEngine Engine() => _engine ??= _engineFactory(_log);

    /// <summary>
    /// Capabilities used to check scan settings. Opening a driver just to read them can take
    /// seconds, so a recent answer is reused. Unknown capabilities are never cached.
    /// </summary>
    private async Task<DeviceCaps> CapsForScan(string deviceId, CancellationToken cancel)
    {
        lock (_capsCache)
        {
            if (_capsCache.TryGetValue(deviceId, out var cached) && cached.Age.Elapsed < CapsCacheLifetime)
                return cached.Caps;
        }
        var caps = await Engine().GetCapabilitiesAsync(deviceId, cancel).ConfigureAwait(false);
        Remember(deviceId, caps);
        return caps;
    }

    private void Remember(string deviceId, DeviceCaps caps)
    {
        lock (_capsCache)
        {
            if (caps.PaperSources == null) _capsCache.Remove(deviceId);
            else _capsCache[deviceId] = new CachedCaps(caps);
        }
    }

    private void Reply(Response response) => _outbound.Send(MessageSerializer.Serialize(response));

    private void Reject(int id, string message)
    {
        _log.Warn($"Request {id} rejected: {message}");
        Reply(Response.Fail(id, new ErrorInfo(ProtocolErrors.InvalidRequest, message)));
    }

    private void Touch() => _sinceActivity.Restart();

    private void CheckIdle()
    {
        if (_idleTimeoutSeconds <= 0) return;
        lock (_state)
        {
            if (_activeScan != null || _pendingCalls > 0) return;
        }
        if (_sinceActivity.Elapsed.TotalSeconds >= _idleTimeoutSeconds)
            Stop($"idle for {_idleTimeoutSeconds} s", 0);
    }

    private void WatchParent(int processId)
    {
        Process parent;
        try
        {
            parent = Process.GetProcessById(processId);
        }
        catch (Exception)
        {
            Stop($"the client process {processId} is not running", 0);
            return;
        }
        var watcher = new Thread(() =>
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
            Stop("the client process exited", 0);
        }) { IsBackground = true, Name = "paper_io parent watch" };
        watcher.Start();
    }

    /// <summary>Stops the helper once: ends a running scan, removes temporary files, exits.</summary>
    private void Stop(string reason, int exitCode)
    {
        if (Interlocked.Exchange(ref _stopping, 1) != 0) return;
        _log.Info($"Stopping: {reason}.");
        _idleTimer?.Dispose();

        ActiveScan? scan;
        lock (_state) scan = _activeScan;
        if (scan != null)
        {
            scan.Cancel.Cancel();
            try
            {
                if (scan.Task != null && !scan.Task.Wait(ScanStopTimeout))
                    _log.Warn("The running scan did not stop in time.");
            }
            catch (Exception e)
            {
                _log.Error("The running scan failed while stopping.", e);
            }
        }

        if (!_outbound.Drain(DrainTimeout)) _log.Warn("Not everything could be sent before stopping.");
        _outbound.Dispose();

        var engine = _engine;
        if (engine != null)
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

        _temp?.Dispose();
        _log.Info("Stopped.");
        _log.Dispose();
        _exit(exitCode);
    }

    private static string Describe(StartScanParams start)
    {
        var o = start.Output;
        string output = $"{o.Format} via {o.Delivery}";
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
        public Task? Task { get; set; }
    }

    private sealed class CachedCaps
    {
        public CachedCaps(DeviceCaps caps)
        {
            Caps = caps;
        }

        public DeviceCaps Caps { get; }
        public Stopwatch Age { get; } = Stopwatch.StartNew();
    }

    /// <summary>Turns what a session reports into protocol events.</summary>
    private sealed class ScanOutput : IScanOutput
    {
        private readonly HostServer _server;
        private readonly ActiveScan _scan;
        private readonly PageStore _store;

        public ScanOutput(HostServer server, ActiveScan scan, PageStore store)
        {
            _server = server;
            _scan = scan;
            _store = store;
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
            };
            if (page.IsTemporary)
            {
                e.ByteLength = page.ByteLength;
                _server._outbound.SendPage(MessageSerializer.Serialize(e), page.Path, page.ByteLength,
                    () => _store.Delivered(page));
            }
            else
            {
                e.Path = page.Path;
                _server._outbound.SendPage(MessageSerializer.Serialize(e), null, 0, null);
            }
        }

        public void Progress(int pageIndex, double fraction)
        {
            _server._outbound.Send(MessageSerializer.Serialize(new ProgressEvent
            {
                ScanId = _scan.Id,
                PageIndex = pageIndex,
                Fraction = fraction,
            }));
        }

        public void End(ScanOutcome outcome)
        {
            // Free the slot before the final event goes out, so a client that reacts to the event
            // by starting the next scan is not turned away.
            lock (_server._state)
            {
                if (_server._activeScan == _scan) _server._activeScan = null;
            }
            EventMessage e = outcome.Success
                ? new FinishedEvent { ScanId = _scan.Id, PageCount = outcome.PageCount }
                : new ErrorEvent
                {
                    ScanId = _scan.Id,
                    Category = outcome.Category,
                    Message = outcome.Message,
                    PageCount = outcome.PageCount,
                };
            _server._outbound.Send(MessageSerializer.Serialize(e));
            _server._outbound.Post(_store.Cleanup);
        }
    }
}
