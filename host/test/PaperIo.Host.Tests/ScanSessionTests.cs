using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;
using PaperIo.Host.Protocol;
using PaperIo.Host.Scanning;
using Xunit;

namespace PaperIo.Host.Tests;

public sealed class ScanSessionTests : IDisposable
{
    private readonly TempDir _dir = new TempDir();

    public void Dispose() => _dir.Dispose();

    // ---- how a scan ends ----

    [Theory]
    [InlineData(PaperSource.Feeder)]
    [InlineData(PaperSource.Duplex)]
    public void A_feeder_scan_without_pages_and_without_error_means_no_paper(PaperSource source)
    {
        var outcome = ScanSession.Decide(null, false, 0, false, source);
        Assert.False(outcome.Success);
        Assert.Equal(ScanErrorCategory.NoPaper, outcome.Category);
    }

    [Fact]
    public void A_flatbed_scan_without_pages_is_not_turned_into_an_error()
    {
        Assert.True(ScanSession.Decide(null, false, 0, false, PaperSource.Flatbed).Success);
    }

    [Fact]
    public void An_empty_feeder_reported_after_pages_is_a_normal_end()
    {
        var empty = new ScanException(ScanErrorCategory.NoPaper, "empty");
        var outcome = ScanSession.Decide(empty, false, 4, false, PaperSource.Duplex);
        Assert.True(outcome.Success);
        Assert.Equal(4, outcome.PageCount);
    }

    [Fact]
    public void An_empty_feeder_reported_before_any_page_is_an_error()
    {
        var empty = new ScanException(ScanErrorCategory.NoPaper, "empty");
        var outcome = ScanSession.Decide(empty, false, 0, false, PaperSource.Feeder);
        Assert.Equal(ScanErrorCategory.NoPaper, outcome.Category);
        Assert.Equal("empty", outcome.Message);
    }

    [Fact]
    public void With_the_driver_window_the_empty_feeder_rule_does_not_apply()
    {
        // Closing the window without scanning: no pages, no error.
        Assert.True(ScanSession.Decide(null, false, 0, true, null).Success);
        // And what the driver reports is passed on as it is.
        var empty = new ScanException(ScanErrorCategory.NoPaper, "empty");
        Assert.Equal(ScanErrorCategory.NoPaper, ScanSession.Decide(empty, false, 3, true, null).Category);
    }

    [Fact]
    public void Cancellation_wins_over_whatever_else_happened()
    {
        var jam = new ScanException(ScanErrorCategory.PaperJam, "jam");
        Assert.Equal(ScanErrorCategory.Cancelled, ScanSession.Decide(jam, true, 2, false, PaperSource.Feeder).Category);
        Assert.Equal(ScanErrorCategory.Cancelled, ScanSession.Decide(null, true, 0, false, PaperSource.Feeder).Category);
        Assert.Equal(ScanErrorCategory.Cancelled,
            ScanSession.Decide(new OperationCanceledException(), true, 1, false, PaperSource.Feeder).Category);
    }

    [Fact]
    public void A_cancellation_the_client_did_not_ask_for_is_a_driver_failure()
    {
        var outcome = ScanSession.Decide(new OperationCanceledException(), false, 1, false, PaperSource.Feeder);
        Assert.Equal(ScanErrorCategory.DriverFailure, outcome.Category);
        Assert.Equal(1, outcome.PageCount);
    }

    [Fact]
    public void Other_failures_keep_their_category_and_page_count()
    {
        var jam = new ScanException(ScanErrorCategory.PaperJam, "jam");
        var outcome = ScanSession.Decide(jam, false, 7, false, PaperSource.Duplex);
        Assert.Equal(ScanErrorCategory.PaperJam, outcome.Category);
        Assert.Equal(7, outcome.PageCount);

        Assert.Equal(ScanErrorCategory.OutOfResources,
            ScanSession.Decide(new OutOfMemoryException(), false, 1, false, PaperSource.Feeder).Category);
        Assert.Equal(ScanErrorCategory.Unknown,
            ScanSession.Decide(new InvalidOperationException("x"), false, 1, false, PaperSource.Feeder).Category);
    }

    // ---- the session itself ----

    [Fact]
    public async Task Capabilities_are_checked_before_the_engine_is_asked_to_scan()
    {
        var engine = new FakeEngine();
        var events = new RecordingEvents();
        var caps = new ScannerCapabilities { PaperSources = new[] { PaperSource.Flatbed } };
        await Session(engine, events, caps, PaperSource.Feeder).RunAsync(CancellationToken.None);

        Assert.Equal(0, engine.ScanCalls);
        Assert.Equal(ScanErrorCategory.UnsupportedSetting, events.Outcome!.Category);
    }

    [Fact]
    public async Task The_engine_gets_the_settings_after_the_flags_were_applied()
    {
        var engine = new FakeEngine();
        var events = new RecordingEvents();
        var caps = new ScannerCapabilities
        {
            Feeder = new SourceCapabilities { Resolutions = new[] { 200, 600 }, MaxScanArea = new PageSize(100, 150) },
        };
        var session = Session(engine, events, caps, PaperSource.Feeder, s =>
        {
            s.Resolution = 250;
            s.UnsupportedResolution = UnsupportedResolutionPolicy.Nearest;
            s.OversizedPage = OversizedPagePolicy.Clip;
            s.Brightness = -40;
            s.Contrast = 15;
        });
        await session.RunAsync(CancellationToken.None);

        Assert.Equal(200, engine.LastRequest!.Resolution);
        Assert.Equal(100, engine.LastRequest.PageSize.WidthMm);
        Assert.Equal(150, engine.LastRequest.PageSize.HeightMm);
        Assert.Equal(-40, engine.LastRequest.Brightness);
        Assert.Equal(15, engine.LastRequest.Contrast);
    }

    [Fact]
    public async Task With_the_driver_window_capabilities_are_not_read_at_all()
    {
        var engine = new FakeEngine { Pages = 1 };
        var events = new RecordingEvents();
        bool capsRead = false;
        var store = new PageStore(new OutputSettings { Directory = _dir.File("pages") }, DateTime.UtcNow,
            NullLog.Instance);
        var session = new ScanSession(new ScanPlan { DeviceId = "d", UseDriverUi = true }, engine,
            (_, _) =>
            {
                capsRead = true;
                return Task.FromResult(new ScannerCapabilities());
            }, store, events, NullLog.Instance);
        await session.RunAsync(CancellationToken.None);

        Assert.False(capsRead);
        Assert.True(engine.LastRequest!.UseDriverUi);
        Assert.True(events.Outcome!.Success);
    }

    [Fact]
    public async Task Pages_are_stored_and_reported_in_order_before_the_end()
    {
        var engine = new FakeEngine { Pages = 3 };
        var events = new RecordingEvents();
        await Session(engine, events, new ScannerCapabilities(), PaperSource.Feeder).RunAsync(CancellationToken.None);

        Assert.Equal(new[] { "page 0", "page 1", "page 2", "end" }, events.Calls);
        Assert.True(events.Outcome!.Success);
        Assert.Equal(3, events.Outcome.PageCount);
        Assert.All(events.Pages, p => Assert.True(File.Exists(p.Path)));
    }

    [Fact]
    public async Task A_failure_while_reading_capabilities_ends_the_scan_with_that_failure()
    {
        var engine = new FakeEngine();
        var events = new RecordingEvents();
        var store = new PageStore(new OutputSettings { Directory = _dir.File("pages") }, DateTime.UtcNow,
            NullLog.Instance);
        var session = new ScanSession(new ScanPlan { DeviceId = "d", Settings = Settings(PaperSource.Feeder) }, engine,
            (_, _) => throw new ScanException(ScanErrorCategory.DeviceUnavailable, "gone"), store, events,
            NullLog.Instance);
        await session.RunAsync(CancellationToken.None);

        Assert.Equal(0, engine.ScanCalls);
        Assert.Equal(ScanErrorCategory.DeviceUnavailable, events.Outcome!.Category);
    }

    [Fact]
    public async Task A_page_that_cannot_be_stored_ends_the_scan_and_keeps_earlier_pages()
    {
        var engine = new FakeEngine { Pages = 5 };
        var events = new RecordingEvents();
        string folder = _dir.File("gone");
        var store = new PageStore(new OutputSettings { Directory = folder }, DateTime.UtcNow, NullLog.Instance);
        engine.BeforePage = index =>
        {
            if (index == 2) Directory.Delete(folder, true);
        };
        var session = new ScanSession(new ScanPlan { DeviceId = "d", Settings = Settings(PaperSource.Feeder) }, engine,
            (_, _) => Task.FromResult(new ScannerCapabilities()), store, events, NullLog.Instance);
        await session.RunAsync(CancellationToken.None);

        Assert.False(events.Outcome!.Success);
        Assert.Equal(2, events.Outcome.PageCount);
        Assert.Equal(2, events.Pages.Count);
    }

    [Fact]
    public async Task A_page_reported_after_the_scan_is_over_is_dropped()
    {
        // A driver that ignored cancellation can still call back after the scan ended.
        var engine = new FakeEngine { Pages = 1 };
        var events = new RecordingEvents();
        await Session(engine, events, new ScannerCapabilities(), PaperSource.Feeder).RunAsync(CancellationToken.None);

        engine.LastSink!.Progress(0, 1);
        using (var late = new RawPage(new Bitmap(20, 30)))
            engine.LastSink.Page(late);

        Assert.Equal("end", events.Calls.Last());
        Assert.Single(events.Pages);
    }

    [Fact]
    public async Task Progress_from_the_engine_is_not_reported()
    {
        var events = new RecordingEvents();
        var store = new PageStore(new OutputSettings { Directory = _dir.File("pages") }, DateTime.UtcNow,
            NullLog.Instance);
        var probe = new CustomSinkEngine(sink =>
        {
            sink.Progress(0, 0.2);
            sink.Progress(0, double.NaN);
            sink.Progress(0, 1);
            using var page = new RawPage(new Bitmap(20, 30));
            sink.Page(page);
        });
        var session = new ScanSession(new ScanPlan { DeviceId = "d", Settings = Settings(PaperSource.Feeder) }, probe,
            (_, _) => Task.FromResult(new ScannerCapabilities()), store, events, NullLog.Instance);
        await session.RunAsync(CancellationToken.None);

        Assert.Equal(new[] { "page 0", "end" }, events.Calls);
        Assert.True(events.Outcome!.Success);
    }

    [Fact]
    public void Broken_output_stream_is_reported_and_drains_on_its_own_thread()
    {
        var brokenCalled = new ManualResetEventSlim(false);
        bool? selfDrainResult = null;
        OutboundQueue? queue = null;
        queue = new OutboundQueue(new FailingWriteStream(), NullLog.Instance, () =>
        {
            selfDrainResult = queue!.Drain(TimeSpan.FromSeconds(2));
            brokenCalled.Set();
        });
        try
        {
            queue.Send(@"{""event"":""page""}");
            queue.Send(@"{""event"":""page""}");
            Assert.True(brokenCalled.Wait(TimeSpan.FromSeconds(5)));
            Assert.True(selfDrainResult);
            Assert.True(queue.Drain(TimeSpan.FromSeconds(5)));
        }
        finally
        {
            queue.Dispose();
        }
    }

    [Fact]
    public async Task Uncooperative_device_query_sends_the_error_and_exits_with_code_4()
    {
        var release = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var engine = new StuckCapsEngine(release.Task);

        // Both ends share one handle object. A second object made from the handle's number would
        // close that number once more when it is collected, by then the handle of another test.
        using var toServer = new AnonymousPipeServerStream(PipeDirection.Out);
        using var serverInput = new AnonymousPipeClientStream(PipeDirection.In, toServer.ClientSafePipeHandle);
        using var fromServer = new AnonymousPipeServerStream(PipeDirection.In);
        using var serverOutput = new AnonymousPipeClientStream(PipeDirection.Out, fromServer.ClientSafePipeHandle);
        using var log = new HostLog();

        var exited = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        var options = HostOptions.Parse(new[] { "--caps-timeout-seconds=1" });
        var server = new HostServer(serverInput, serverOutput, _ => engine, log,
            code => exited.TrySetResult(code), options);
        var serverTask = Task.Run(server.Run);
        var writer = new FrameWriter(toServer);
        var reader = new FrameReader(fromServer);

        try
        {
            writer.WriteJson(ClientSideCodec.Serialize(new Request(1, new HelloParams
            {
                ProtocolVersion = ProtocolVersion.Current,
            })));
            Assert.Null(ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.Hello).Error);

            writer.WriteJson(ClientSideCodec.Serialize(
                new Request(2, new GetCapabilitiesParams { DeviceId = "wia:stuck" })));
            var resp = ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.GetCapabilities);
            Assert.Equal("driverFailure", resp.Error!.Category);

            Assert.Same(exited.Task, await Task.WhenAny(exited.Task, Task.Delay(TimeSpan.FromSeconds(10))));
            Assert.Equal(4, await exited.Task);
        }
        finally
        {
            release.TrySetResult(true);
            serverOutput.Dispose();
            toServer.Dispose();
            await serverTask;
        }
    }

    [Fact]
    public async Task A_scan_that_waited_for_a_driver_which_never_stopped_ends_as_a_driver_failure()
    {
        var release = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var engine = new StuckCapsEngine(release.Task);

        using var toServer = new AnonymousPipeServerStream(PipeDirection.Out);
        using var serverInput = new AnonymousPipeClientStream(PipeDirection.In, toServer.ClientSafePipeHandle);
        using var fromServer = new AnonymousPipeServerStream(PipeDirection.In);
        using var serverOutput = new AnonymousPipeClientStream(PipeDirection.Out, fromServer.ClientSafePipeHandle);
        using var log = new HostLog();

        var exited = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        var options = HostOptions.Parse(new[] { "--caps-timeout-seconds=1" });
        var server = new HostServer(serverInput, serverOutput, _ => engine, log,
            code => exited.TrySetResult(code), options);
        var serverTask = Task.Run(server.Run);
        var writer = new FrameWriter(toServer);
        var reader = new FrameReader(fromServer);

        void Send(int id, RequestParams p) => writer.WriteJson(ClientSideCodec.Serialize(new Request(id, p)));

        try
        {
            Send(1, new HelloParams { ProtocolVersion = ProtocolVersion.Current });
            Assert.Null(ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.Hello).Error);

            // The query holds the engine, so the scan is accepted and waits for it.
            Send(2, new GetCapabilitiesParams { DeviceId = "wia:stuck" });
            Assert.Same(engine.Entered.Task, await Task.WhenAny(engine.Entered.Task, Task.Delay(5000)));
            Send(3, new StartScanParams
            {
                DeviceId = "wia:other",
                Settings = Settings(PaperSource.Flatbed),
                Output = new OutputSettings { Directory = _dir.File("pages"), Format = ImageFormatKind.Png },
            });
            Assert.Null(ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.StartScan).Error);

            var query = ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.GetCapabilities);
            Assert.Equal("driverFailure", query.Error!.Category);
            // Nobody cancelled the scan: the application must see the driver failure, not a cancel.
            var scan = Assert.IsType<ErrorEvent>(ClientSideCodec.ParseEvent(reader.Read()!.Text));
            Assert.Equal(ScanErrorCategory.DriverFailure, scan.Category);
            Assert.Equal(0, scan.PageCount);

            Assert.Same(exited.Task, await Task.WhenAny(exited.Task, Task.Delay(TimeSpan.FromSeconds(10))));
            Assert.Equal(4, await exited.Task);
        }
        finally
        {
            release.TrySetResult(true);
            serverOutput.Dispose();
            toServer.Dispose();
            await serverTask;
        }
    }

    private sealed class FailingWriteStream : Stream
    {
        public override bool CanRead => false;
        public override bool CanSeek => false;
        public override bool CanWrite => true;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() => throw new IOException("Pipe is broken.");
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new IOException("Pipe is broken.");
    }

    private sealed class StuckCapsEngine : IScanEngine
    {
        private readonly Task _release;
        public StuckCapsEngine(Task release) => _release = release;
        public TaskCompletionSource<bool> Entered { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) => throw new NotSupportedException();
        public async Task<ScannerCapabilities> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false)
        {
            Entered.TrySetResult(true);
            await _release.ConfigureAwait(false);
            return new ScannerCapabilities();
        }
        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel) => throw new NotSupportedException();
        public void Dispose() { }
    }

    private sealed class CustomSinkEngine : IScanEngine
    {
        private readonly Action<IScanSink> _scan;
        public CustomSinkEngine(Action<IScanSink> scan) => _scan = scan;
        public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) => throw new NotSupportedException();
        public Task<ScannerCapabilities> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) => throw new NotSupportedException();
        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel) { _scan(sink); return Task.CompletedTask; }
        public void Dispose() { }
    }

    [Fact]
    public async Task A_scan_cancelled_while_waiting_for_the_engine_gate_ends_immediately()
    {
        var enteredList = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var releaseList = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var engine = new BlockingListEngine(enteredList, releaseList);

        using var toServer = new AnonymousPipeServerStream(PipeDirection.Out);
        using var serverInput = new AnonymousPipeClientStream(PipeDirection.In, toServer.ClientSafePipeHandle);
        using var fromServer = new AnonymousPipeServerStream(PipeDirection.In);
        using var serverOutput = new AnonymousPipeClientStream(PipeDirection.Out, fromServer.ClientSafePipeHandle);
        using var log = new HostLog();

        int? exitCode = null;
        var server = new HostServer(serverInput, serverOutput, _ => engine, log, code => exitCode = code, new HostOptions());
        var serverTask = Task.Run(server.Run);
        var writer = new FrameWriter(toServer);
        var reader = new FrameReader(fromServer);

        void Send(int id, RequestParams p) => writer.WriteJson(ClientSideCodec.Serialize(new Request(id, p)));

        Send(1, new HelloParams { ProtocolVersion = ProtocolVersion.Current });
        Assert.Null(ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.Hello).Error);

        Send(2, new ListDevicesParams());
        Assert.Same(enteredList.Task, await Task.WhenAny(enteredList.Task, Task.Delay(5000)));

        Send(3, new StartScanParams
        {
            DeviceId = "d",
            Settings = Settings(PaperSource.Flatbed),
            Output = new OutputSettings { Directory = _dir.File("pages"), Format = ImageFormatKind.Png },
        });
        var startResp = ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.StartScan);
        int scanId = ((StartScanResult) startResp.Result!).ScanId;

        Send(4, new CancelScanParams { ScanId = scanId });
        // Receive the cancel response and the cancelled error event while listDevices is still blocked.
        var frames = new[] { reader.Read()!.Text, reader.Read()!.Text };
        var eventJson = frames.Single(ClientSideCodec.IsEvent);
        var err = Assert.IsType<ErrorEvent>(ClientSideCodec.ParseEvent(eventJson));
        Assert.Equal(ScanErrorCategory.Cancelled, err.Category);
        Assert.Equal(0, err.PageCount);

        releaseList.TrySetResult(true);
        Assert.Null(ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.ListDevices).Error);

        Send(5, new ShutdownParams());
        Assert.Null(ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.Shutdown).Error);
        serverOutput.Dispose();
        toServer.Dispose();
        await serverTask;
        Assert.Equal(0, exitCode);
    }

    private sealed class BlockingListEngine : IScanEngine
    {
        private readonly TaskCompletionSource<bool> _entered, _release;
        public BlockingListEngine(TaskCompletionSource<bool> entered, TaskCompletionSource<bool> release)
        {
            _entered = entered;
            _release = release;
        }
        public async Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel)
        {
            _entered.TrySetResult(true);
            await _release.Task.ConfigureAwait(false);
            return Array.Empty<ScannerDevice>();
        }
        public Task<ScannerCapabilities> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) =>
            Task.FromResult(new ScannerCapabilities());
        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel) => Task.CompletedTask;
        public void Dispose() { }
    }

    [Fact]
    public async Task Run_returns_only_after_a_stop_begun_by_another_thread_is_complete()
    {
        var disposing = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var finishDispose = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var engine = new SlowDisposeEngine(disposing, finishDispose.Task);

        using var toServer = new AnonymousPipeServerStream(PipeDirection.Out);
        using var serverInput = new AnonymousPipeClientStream(PipeDirection.In, toServer.ClientSafePipeHandle);
        using var fromServer = new AnonymousPipeServerStream(PipeDirection.In);
        using var serverOutput = new AnonymousPipeClientStream(PipeDirection.Out, fromServer.ClientSafePipeHandle);
        using var log = new HostLog();

        var exited = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        var server = new HostServer(serverInput, serverOutput, _ => engine, log,
            code => exited.TrySetResult(code), new HostOptions());
        var serverTask = Task.Run(server.Run);
        var writer = new FrameWriter(toServer);
        var reader = new FrameReader(fromServer);

        void Send(int id, RequestParams p) => writer.WriteJson(ClientSideCodec.Serialize(new Request(id, p)));

        try
        {
            Send(1, new HelloParams
            {
                ProtocolVersion = ProtocolVersion.Current, IdleTimeoutSeconds = 1,
            });
            Assert.Null(ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.Hello).Error);
            // Creates the engine, so that the stop has something to wait for.
            Send(2, new ListDevicesParams());
            Assert.Null(ClientSideCodec.ParseResponse(reader.Read()!.Text, Methods.ListDevices).Error);

            // The idle stop runs on a timer thread, which the engine now holds up.
            Assert.Same(disposing.Task, await Task.WhenAny(disposing.Task, Task.Delay(TimeSpan.FromSeconds(10))));

            // A request that arrives now ends the read loop. Run once returned at this point, and the
            // real program then ended with exit code 0 in the middle of the stop.
            Send(3, new PingParams());
            Assert.NotSame(serverTask, await Task.WhenAny(serverTask, Task.Delay(TimeSpan.FromMilliseconds(500))));
            Assert.False(exited.Task.IsCompleted);

            finishDispose.TrySetResult(true);
            Assert.Same(exited.Task, await Task.WhenAny(exited.Task, Task.Delay(TimeSpan.FromSeconds(10))));
            Assert.Equal(0, await exited.Task);
            Assert.Same(serverTask, await Task.WhenAny(serverTask, Task.Delay(TimeSpan.FromSeconds(10))));
        }
        finally
        {
            finishDispose.TrySetResult(true);
            serverOutput.Dispose();
            toServer.Dispose();
            await serverTask;
        }
    }

    private sealed class SlowDisposeEngine : IScanEngine
    {
        private readonly TaskCompletionSource<bool> _disposing;
        private readonly Task _finish;
        public SlowDisposeEngine(TaskCompletionSource<bool> disposing, Task finish)
        {
            _disposing = disposing;
            _finish = finish;
        }
        public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) =>
            Task.FromResult<IReadOnlyList<ScannerDevice>>(Array.Empty<ScannerDevice>());
        public Task<ScannerCapabilities> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) => throw new NotSupportedException();
        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel) => throw new NotSupportedException();
        public void Dispose()
        {
            _disposing.TrySetResult(true);
            _finish.Wait(TimeSpan.FromSeconds(10));
        }
    }

    private ScanSession Session(FakeEngine engine, RecordingEvents events, ScannerCapabilities caps, PaperSource source,
        Action<ScanSettings>? adjust = null)
    {
        var settings = Settings(source);
        adjust?.Invoke(settings);
        var store = new PageStore(new OutputSettings { Directory = _dir.File("pages") }, DateTime.UtcNow,
            NullLog.Instance);
        return new ScanSession(new ScanPlan { DeviceId = "d", Settings = settings }, engine,
            (_, _) => Task.FromResult(caps), store, events, NullLog.Instance);
    }

    private static ScanSettings Settings(PaperSource source) => new ScanSettings
    {
        PaperSource = source, Resolution = 200, ColorMode = ColorMode.Color, PageSize = new PageSize(210, 297),
    };

    private sealed class FakeEngine : IScanEngine
    {
        public int Pages { get; set; }
        public int ScanCalls { get; private set; }
        public EngineScanRequest? LastRequest { get; private set; }
        public IScanSink? LastSink { get; private set; }
        public Action<int>? BeforePage { get; set; }

        public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) =>
            throw new NotSupportedException();

        public Task<ScannerCapabilities> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) =>
            throw new NotSupportedException();

        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
        {
            ScanCalls++;
            LastRequest = request;
            LastSink = sink;
            for (int i = 0; i < Pages; i++)
            {
                BeforePage?.Invoke(i);
                sink.Progress(i, 0.5);
                using var page = new RawPage(new Bitmap(20, 30));
                sink.Page(page);
            }
            return Task.CompletedTask;
        }

        public void Dispose()
        {
        }
    }

    private sealed class RecordingEvents : IScanEvents
    {
        public List<string> Calls { get; } = new List<string>();
        public List<StoredPage> Pages { get; } = new List<StoredPage>();
        public ScanOutcome? Outcome { get; private set; }

        public void Page(StoredPage page)
        {
            Calls.Add("page " + page.Index);
            Pages.Add(page);
        }

        public void End(ScanOutcome outcome)
        {
            Calls.Add("end");
            Outcome = outcome;
        }
    }
}
