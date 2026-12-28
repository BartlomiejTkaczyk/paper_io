using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using PaperIo.Host.Imaging;
using PaperIo.Host.Model;
using PaperIo.Host.Protocol;
using Xunit;
using ColorMode = PaperIo.Host.Model.ColorMode;

namespace PaperIo.Host.Tests;

/// <summary>
/// End-to-end tests: the real paper_io_host.exe with the virtual engine, driven over the protocol.
/// </summary>
public sealed class HostProcessTests : IDisposable
{
    private const string Caps = @"{
        ""manufacturer"": ""Test"", ""model"": ""Model"", ""serialNumber"": null,
        ""paperSources"": [""flatbed"", ""feeder"", ""duplex""],
        ""flatbed"": { ""resolutions"": [100, 200, 400], ""colorModes"": [""color"", ""grayscale"", ""blackAndWhite""], ""maxScanArea"": { ""widthMm"": 215.9, ""heightMm"": 297.0 } },
        ""feeder"": { ""resolutions"": [100, 200, 400], ""colorModes"": [""color"", ""grayscale""], ""maxScanArea"": { ""widthMm"": 215.9, ""heightMm"": 355.6 } },
        ""duplex"": null }";

    private readonly TempDir _dir = new TempDir();

    public void Dispose() => _dir.Dispose();

    [Fact]
    public void Hello_reports_the_protocol_version()
    {
        using var client = HostClient.StartVirtual();
        var hello = client.Hello();
        Assert.Equal(ProtocolVersion.Current, hello.ProtocolVersion);
        Assert.False(string.IsNullOrEmpty(hello.HostVersion));
    }

    [Fact]
    public void A_different_protocol_version_is_refused_and_the_helper_exits()
    {
        using var client = HostClient.StartVirtual();
        var response = client.Call(new HelloParams { ProtocolVersion = ProtocolVersion.Current + 1 });
        Assert.Equal(ProtocolErrors.VersionMismatch, response.Error!.Category);
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(10)));
        Assert.Equal(3, client.ExitCode);
    }

    [Fact]
    public void Requests_before_hello_are_rejected()
    {
        using var client = HostClient.StartVirtual();
        var response = client.Call(new ListDevicesParams());
        Assert.Equal(ProtocolErrors.InvalidRequest, response.Error!.Category);
        // The connection stays usable.
        client.Hello();
    }

    [Fact]
    public void Malformed_requests_get_an_error_and_the_connection_survives()
    {
        using var client = Start(Device("a"));
        client.SendRaw("this is not json");
        var notJson = ClientSideCodec.ParseResponse(client.ReadRawResponse(), Methods.Ping);
        Assert.Null(notJson.Id);
        Assert.Equal(ProtocolErrors.InvalidRequest, notJson.Error!.Category);

        client.SendRaw(@"{""id"": 41, ""method"": ""noSuchMethod""}");
        var unknown = ClientSideCodec.ParseResponse(client.ReadRawResponse(), Methods.Ping);
        Assert.Equal(41, unknown.Id);
        Assert.Equal(ProtocolErrors.InvalidRequest, unknown.Error!.Category);

        Assert.Null(client.Call(new PingParams()).Error);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(2)]
    [InlineData(99)]
    public void A_frame_of_an_unknown_kind_ends_the_helper(byte kind)
    {
        using var client = Start(Device("a"));
        client.SendBytes(new byte[] { 1, 0, 0, 0, kind, 0 });
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(10)));
        Assert.Equal(2, client.ExitCode);
    }

    [Fact]
    public void Lists_devices_and_capabilities()
    {
        using var client = Start(Device("one", name: "First", technology: "twain"),
            Device("two", name: "Second", technology: "wia", caps: null));

        var list = (ListDevicesResult) client.Call(new ListDevicesParams()).Result!;
        Assert.Equal(new[] { "one", "two" }, list.Devices.Select(d => d.Id));
        Assert.Equal("First", list.Devices[0].Name);
        Assert.Equal(ScannerTechnology.Twain, list.Devices[0].Technology);
        Assert.Equal(ScannerTechnology.Wia, list.Devices[1].Technology);

        var caps = ((CapabilitiesResult) client.Call(new GetCapabilitiesParams { DeviceId = "one" }).Result!).Caps;
        Assert.Equal("Test", caps.Manufacturer);
        Assert.Null(caps.SerialNumber);
        Assert.Equal(new[] { PaperSource.Flatbed, PaperSource.Feeder, PaperSource.Duplex }, caps.PaperSources);
        Assert.Equal(new[] { 100, 200, 400 }, caps.Feeder!.Resolutions);
        Assert.Equal(355.6, caps.Feeder.MaxScanArea!.HeightMm);
        Assert.Null(caps.Duplex);

        var unknown = ((CapabilitiesResult) client.Call(new GetCapabilitiesParams { DeviceId = "two" }).Result!).Caps;
        Assert.Null(unknown.PaperSources);
        Assert.Null(unknown.Flatbed);

        var missing = client.Call(new GetCapabilitiesParams { DeviceId = "nope" });
        Assert.Equal("deviceUnavailable", missing.Error!.Category);
    }

    [Fact]
    public void A_scan_writes_pages_in_order_and_reports_actual_parameters()
    {
        using var client = Start(Device("a", scan: @"{ ""sheets"": 3 }"));
        string output = _dir.File("out");
        int scanId = StartScan(client, "a", Settings(PaperSource.Duplex, 100, ColorMode.Grayscale),
            FileOutput(output, ImageFormatKind.Png));
        var events = client.ReadScan(scanId);

        var pages = events.OfType<PageEvent>().ToList();
        Assert.Equal(6, pages.Count);
        Assert.Equal(Enumerable.Range(0, 6), pages.Select(p => p.Index));
        var finished = Assert.IsType<FinishedEvent>(events.Last());
        Assert.Equal(6, finished.PageCount);

        foreach (var page in pages)
        {
            Assert.StartsWith(output, page.Path);
            Assert.EndsWith(".png", page.Path);
            Assert.Equal(ColorMode.Grayscale, page.ColorMode);
            Assert.Equal(100, page.DpiX);
            using var image = Image.FromFile(page.Path);
            Assert.Equal(page.Width, image.Width);
            Assert.Equal(page.Height, image.Height);
            Assert.Equal(827, image.Width); // 210 mm at 100 DPI
        }
        // Names sort in scan order.
        Assert.Equal(pages.Select(p => p.Path), pages.Select(p => p.Path).OrderBy(p => p, StringComparer.Ordinal));
        Assert.Equal(6, Directory.GetFiles(output).Length);
    }

    [Fact]
    public void A_slow_client_does_not_stall_the_scan_or_lose_pages()
    {
        string log = _dir.File("slow-client.log");
        string scenario = _dir.File("slow-client.json");
        File.WriteAllText(scenario, "{ \"devices\": [" + Device("a", scan: @"{ ""sheets"": 30 }") + "] }");
        using var client = HostClient.StartVirtual(scenario);
        client.Hello(logFile: log);

        client.PauseReading();
        int id = client.Send(new StartScanParams
        {
            DeviceId = "a",
            Settings = Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output = Output(ImageFormatKind.Png),
        });
        // Nobody reads what the helper sends; prove the scan finishes all the same, before reading resumes.
        WaitUntil(() => SharedLogContains(log, "Scan finished with 30 page(s)."), TimeSpan.FromSeconds(20));
        client.ResumeReading();
        int scanId = ((StartScanResult) client.ReadResponse(Methods.StartScan, id).Result!).ScanId;
        var events = client.ReadScan(scanId, TimeSpan.FromSeconds(60));

        var pages = events.OfType<PageEvent>().ToList();
        Assert.Equal(Enumerable.Range(0, 30), pages.Select(p => p.Index));
        Assert.All(pages, p => Assert.True(File.Exists(p.Path)));
        Assert.IsType<FinishedEvent>(events.Last());
    }

    [Fact]
    public void Cancel_ends_the_scan_as_cancelled_and_keeps_delivered_pages()
    {
        using var client = Start(Device("a", scan: @"{ ""sheets"": 50, ""pageDelayMs"": 100 }"));
        int scanId = StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));
        var first = client.NextEvent();
        Assert.Equal(scanId, first.ScanId);

        Assert.Null(client.Call(new CancelScanParams { ScanId = scanId }).Error);
        var events = client.ReadScan(scanId);
        var error = Assert.IsType<ErrorEvent>(events.Last());
        Assert.Equal(ScanErrorCategory.Cancelled, error.Category);
        Assert.True(error.PageCount < 50);

        // Cancelling again, after the end, is not an error; and a new scan can start.
        Assert.Null(client.Call(new CancelScanParams { ScanId = scanId }).Error);
        int next = StartScan(client, "a", Settings(PaperSource.Flatbed, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));
        Assert.IsType<FinishedEvent>(client.ReadScan(next).Last());
    }

    [Fact]
    public void A_scanner_error_keeps_the_pages_delivered_before_it()
    {
        using var client = Start(Device("a", scan: @"{ ""sheets"": 5, ""failAfterPages"": 2,
            ""failure"": { ""category"": ""paperJam"", ""message"": ""jam"" } }"));
        int scanId = StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));
        var events = client.ReadScan(scanId);
        Assert.Equal(2, events.Count(e => e is PageEvent));
        var error = Assert.IsType<ErrorEvent>(events.Last());
        Assert.Equal(ScanErrorCategory.PaperJam, error.Category);
        Assert.Equal("jam", error.Message);
        Assert.Equal(2, error.PageCount);
    }

    [Fact]
    public void An_empty_feeder_without_any_page_is_reported_as_no_paper()
    {
        using var client = Start(Device("a", scan: @"{ ""sheets"": 0 }"));
        int scanId = StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));
        var error = Assert.IsType<ErrorEvent>(client.ReadScan(scanId).Last());
        Assert.Equal(ScanErrorCategory.NoPaper, error.Category);
        Assert.Equal(0, error.PageCount);
    }

    [Fact]
    public void An_empty_feeder_after_pages_is_a_normal_end()
    {
        using var client = Start(Device("a", scan: @"{ ""sheets"": 2, ""failAfterPages"": 2,
            ""failure"": { ""category"": ""noPaper"", ""message"": ""empty"" } }"));
        int scanId = StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));
        var finished = Assert.IsType<FinishedEvent>(client.ReadScan(scanId).Last());
        Assert.Equal(2, finished.PageCount);
    }

    [Fact]
    public void The_driver_window_closed_without_scanning_ends_without_pages_and_without_error()
    {
        using var client = Start(Device("a", scan: @"{ ""driverUiPages"": 0 }"));
        int id = client.Send(new StartScanParams
        {
            DeviceId = "a",
            UseDriverUi = true,
            Output = Output(ImageFormatKind.Png),
        });
        int scanId = ((StartScanResult) client.ReadResponse(Methods.StartScan, id).Result!).ScanId;
        var finished = Assert.IsType<FinishedEvent>(client.ReadScan(scanId).Last());
        Assert.Equal(0, finished.PageCount);
    }

    [Fact]
    public void An_unsupported_resolution_is_refused_by_default_and_replaced_on_request()
    {
        using var client = Start(Device("a"));
        var settings = Settings(PaperSource.Flatbed, 300, ColorMode.Color);

        int refused = StartScan(client, "a", settings, Output(ImageFormatKind.Png));
        var error = Assert.IsType<ErrorEvent>(client.ReadScan(refused).Last());
        Assert.Equal(ScanErrorCategory.UnsupportedSetting, error.Category);

        settings.UnsupportedResolution = UnsupportedResolutionPolicy.Nearest;
        int nearest = StartScan(client, "a", settings, Output(ImageFormatKind.Png));
        var page = client.ReadScan(nearest).OfType<PageEvent>().Single();
        Assert.Equal(200, page.DpiX); // 200 and 400 are equally close; the lower one wins
    }

    [Fact]
    public void An_oversized_page_is_refused_by_default_and_clipped_on_request()
    {
        using var client = Start(Device("a"));
        var settings = Settings(PaperSource.Flatbed, 100, ColorMode.Color);
        settings.PageSize = new PageSize(297, 420); // A3 on an A4 flatbed

        int refused = StartScan(client, "a", settings, Output(ImageFormatKind.Png));
        Assert.Equal(ScanErrorCategory.UnsupportedSetting,
            Assert.IsType<ErrorEvent>(client.ReadScan(refused).Last()).Category);

        settings.OversizedPage = OversizedPagePolicy.Clip;
        int clipped = StartScan(client, "a", settings, Output(ImageFormatKind.Png));
        var page = client.ReadScan(clipped).OfType<PageEvent>().Single();
        Assert.Equal(850, page.Width); // 215.9 mm at 100 DPI
        Assert.Equal(1169, page.Height); // 297 mm at 100 DPI
    }

    [Fact]
    public void An_unsupported_source_or_colour_mode_is_always_refused()
    {
        using var client = Start(Device("a"));
        int mode = StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.BlackAndWhite),
            Output(ImageFormatKind.Png));
        Assert.Equal(ScanErrorCategory.UnsupportedSetting,
            Assert.IsType<ErrorEvent>(client.ReadScan(mode).Last()).Category);
    }

    [Fact]
    public void Unknown_capabilities_do_not_block_a_scan()
    {
        using var client = Start(Device("a", caps: null, scan: @"{ ""sheets"": 1 }"));
        int scanId = StartScan(client, "a", Settings(PaperSource.Duplex, 123, ColorMode.BlackAndWhite),
            Output(ImageFormatKind.Tiff));
        var events = client.ReadScan(scanId);
        var page = events.OfType<PageEvent>().First();
        Assert.Equal(123, page.DpiX);
        Assert.Equal(ColorMode.BlackAndWhite, page.ColorMode);
        Assert.IsType<FinishedEvent>(events.Last());
    }

    [Fact]
    public void A_driver_that_ignores_settings_shows_in_the_page_parameters()
    {
        using var client = Start(Device("a", scan: @"{ ""sheets"": 1, ""actualResolution"": 150, ""actualColorMode"": ""color"" }"));
        int scanId = StartScan(client, "a", Settings(PaperSource.Feeder, 200, ColorMode.Grayscale),
            Output(ImageFormatKind.Png));
        var events = client.ReadScan(scanId);
        var page = events.OfType<PageEvent>().Single();
        Assert.Equal(150, page.DpiX);
        Assert.Equal(ColorMode.Color, page.ColorMode);
        Assert.IsType<FinishedEvent>(events.Last()); // the plugin does not abort; the application decides
    }

    [Fact]
    public void Out_of_range_values_are_rejected_before_the_scan_as_invalid_requests()
    {
        using var client = Start(Device("a"));
        var settings = Settings(PaperSource.Flatbed, 100, ColorMode.Color);
        settings.Brightness = 1001;
        var response = client.Call(new StartScanParams
        {
            DeviceId = "a", Settings = settings, Output = Output(ImageFormatKind.Png),
        });
        Assert.Equal(ProtocolErrors.InvalidRequest, response.Error!.Category);

        var noDirectory = client.Call(new StartScanParams
        {
            DeviceId = "a",
            Settings = Settings(PaperSource.Flatbed, 100, ColorMode.Color),
            Output = new OutputSettings { Format = ImageFormatKind.Png },
        });
        Assert.Equal(ProtocolErrors.InvalidRequest, noDirectory.Error!.Category);
    }

    [Fact]
    public void Only_one_scan_runs_at_a_time_and_device_queries_wait_for_it_to_end()
    {
        using var client = Start(Device("a", scan: @"{ ""sheets"": 50, ""pageDelayMs"": 100 }"));
        var settings = Settings(PaperSource.Feeder, 100, ColorMode.Color);
        int scanId = StartScan(client, "a", settings, Output(ImageFormatKind.Png));

        // The second scan is refused before its folder is made.
        string untouched = _dir.File("second-scan-out");
        var second = client.Call(new StartScanParams
        {
            DeviceId = "a", Settings = settings, Output = FileOutput(untouched, ImageFormatKind.Png),
        });
        Assert.Equal(ProtocolErrors.InvalidRequest, second.Error!.Category);
        Assert.False(Directory.Exists(untouched));
        Assert.Equal(ProtocolErrors.InvalidRequest, client.Call(new ListDevicesParams()).Error!.Category);
        Assert.Null(client.Call(new PingParams()).Error);

        client.Call(new CancelScanParams { ScanId = scanId });
        client.ReadScan(scanId);
        Assert.Null(client.Call(new ListDevicesParams()).Error);
    }

    [Fact]
    public void A_crash_during_a_scan_ends_the_process_and_leaves_the_pages_it_wrote()
    {
        string output = _dir.File("out");
        using var client = Start(Device("a", scan: @"{ ""sheets"": 5, ""crashAfterPages"": 2, ""pageDelayMs"": 50 }"));
        client.Send(new StartScanParams
        {
            DeviceId = "a",
            Settings = Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output = FileOutput(output, ImageFormatKind.Png),
        });
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(15)));
        Assert.NotEqual(0, client.ExitCode);
        Assert.NotEmpty(Directory.GetFiles(output, "*.png"));
    }

    [Fact]
    public void Closing_the_connection_ends_the_helper()
    {
        using var client = Start(Device("a", scan: @"{ ""sheets"": 100, ""pageDelayMs"": 100 }"));
        StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.Color), Output(ImageFormatKind.Png));
        client.NextEvent();

        client.CloseInput();
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(15)));
        Assert.Equal(0, client.ExitCode);
    }

    [Theory]
    [InlineData("--scan-timeout-seconds=1", ScanErrorCategory.DriverFailure)]
    [InlineData("--scan-memory-mib=1", ScanErrorCategory.OutOfResources)]
    public void A_blocked_scan_is_stopped_even_when_the_host_responds_to_ping(string option, ScanErrorCategory expected)
    {
        string scenario = _dir.File("blocked.json");
        File.WriteAllText(scenario, "{ \"devices\": [" + Device("a", scan: @"{ ""hangAfterPages"": 1 }") + "] }");
        using var client = new HostClient("--engine=virtual", "--virtual-scenario=" + scenario, option);
        client.Hello();
        int scanId = StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));
        Assert.Null(client.Call(new PingParams()).Error);
        var events = client.ReadScan(scanId);
        var error = Assert.IsType<ErrorEvent>(events.Last());
        Assert.Equal(expected, error.Category);
        Assert.Equal(1, error.PageCount);
        Assert.Null(client.Call(new ListDevicesParams()).Error);
    }

    [Fact]
    public void Ignored_cancel_ends_the_process_after_reporting_the_last_completed_page()
    {
        using var client = Start(Device("a", scan: @"{ ""hangAfterPages"": 1, ""ignoreCancel"": true }"));
        int scanId = StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));
        Assert.IsType<PageEvent>(client.NextEvent());
        Assert.Null(client.Call(new CancelScanParams { ScanId = scanId }).Error);
        var error = Assert.IsType<ErrorEvent>(client.ReadScan(scanId).Last());
        Assert.Equal(ScanErrorCategory.Cancelled, error.Category);
        Assert.Equal(1, error.PageCount);
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(10)));
        Assert.Equal(4, client.ExitCode);
    }

    [Fact]
    public void Shutdown_is_answered_and_ends_the_helper_even_with_a_hanging_driver()
    {
        string log = _dir.File("hanging-shutdown.log");
        string scenario = _dir.File("hanging.json");
        File.WriteAllText(scenario, "{ \"devices\": [" +
            Device("a", scan: @"{ ""sheets"": 5, ""hangAfterPages"": 1, ""ignoreCancel"": true }") + "] }");
        using var client = HostClient.StartVirtual(scenario);
        client.Hello(logFile: log);
        int scanId = StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));
        Assert.Equal(scanId, client.NextEvent().ScanId);

        Assert.Null(client.Call(new ShutdownParams()).Error);
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(20)));
        Assert.DoesNotContain("did not stop in time", File.ReadAllText(log, Encoding.UTF8));
        Assert.Equal(4, client.ExitCode); // the driver ignored cancellation, even during a shutdown
    }

    [Fact]
    public void Shutdown_while_a_scan_waits_for_the_engine_still_ends_that_scan()
    {
        string scenario = _dir.File("slow-list.json");
        File.WriteAllText(scenario, "{ \"listDelayMs\": 30000, \"devices\": [" + Device("a") + "] }");
        using var client = HostClient.StartVirtual(scenario);
        client.Hello();
        client.Send(new ListDevicesParams()); // holds the engine
        Thread.Sleep(300);
        int scanId = StartScan(client, "a", Settings(PaperSource.Flatbed, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));

        Assert.Null(client.Call(new ShutdownParams()).Error);
        var error = Assert.IsType<ErrorEvent>(Assert.Single(client.ReadScan(scanId)));
        Assert.Equal(ScanErrorCategory.Cancelled, error.Category);
        Assert.Equal(0, error.PageCount);
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(15)));
        Assert.Equal(0, client.ExitCode);
    }

    [Fact]
    public void The_idle_timeout_waits_for_a_slow_client_to_receive_every_event()
    {
        const int pages = 150; // their events are far more than the pipe holds
        string log = _dir.File("slow-idle.log");
        string scenario = _dir.File("slow-idle.json");
        File.WriteAllText(scenario,
            "{ \"devices\": [" + Device("a", scan: @"{ ""sheets"": " + pages + " }") + "] }");
        using var client = HostClient.StartVirtual(scenario);
        client.Hello(logFile: log, idleTimeoutSeconds: 1);
        client.PauseReading();
        int id = client.Send(new StartScanParams
        {
            DeviceId = "a",
            Settings = Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output = Output(ImageFormatKind.Png),
        });
        WaitUntil(() => SharedLogContains(log, $"Scan finished with {pages} page(s)."), TimeSpan.FromSeconds(60));
        Thread.Sleep(4000); // well past the idle timeout and the drain limit
        Assert.False(client.HasExited);
        client.ResumeReading();

        int scanId = ((StartScanResult) client.ReadResponse("startScan", id).Result!).ScanId;
        var events = client.ReadScan(scanId);
        Assert.IsType<FinishedEvent>(events.Last());
        Assert.Equal(pages, events.OfType<PageEvent>().Count());
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(15)));
        Assert.Equal(0, client.ExitCode);
    }

    [Fact]
    public void Invalid_hello_parameters_are_rejected_without_killing_or_poisoning_the_helper()
    {
        using var client = HostClient.StartVirtual();
        var zeroPid = client.Call(new HelloParams { ProtocolVersion = ProtocolVersion.Current, ParentProcessId = 0 });
        Assert.Equal(ProtocolErrors.InvalidRequest, zeroPid.Error!.Category);

        var negPid = client.Call(new HelloParams { ProtocolVersion = ProtocolVersion.Current, ParentProcessId = -5 });
        Assert.Equal(ProtocolErrors.InvalidRequest, negPid.Error!.Category);

        var negIdle = client.Call(new HelloParams { ProtocolVersion = ProtocolVersion.Current, IdleTimeoutSeconds = -1 });
        Assert.Equal(ProtocolErrors.InvalidRequest, negIdle.Error!.Category);

        // A valid hello still works after the refused ones; 0 disables idle exit.
        var ok = client.Hello(idleTimeoutSeconds: 0);
        Assert.Equal(ProtocolVersion.Current, ok.ProtocolVersion);

        var secondHello = client.Call(new HelloParams { ProtocolVersion = ProtocolVersion.Current });
        Assert.Equal(ProtocolErrors.InvalidRequest, secondHello.Error!.Category);
        Assert.False(client.WaitForExit(TimeSpan.FromMilliseconds(1500)));
        Assert.Null(client.Call(new PingParams()).Error);
    }

    [Fact]
    public void Hello_with_a_parent_process_that_already_exited_stops_immediately()
    {
        using var client = HostClient.StartVirtual();
        client.Send(new HelloParams { ProtocolVersion = ProtocolVersion.Current, ParentProcessId = int.MaxValue });
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(10)));
        Assert.Equal(0, client.ExitCode);
    }

    [Fact]
    public void Scenario_and_engine_startup_failures_are_reported_through_the_protocol()
    {
        string scripted = _dir.File("failures.json");
        File.WriteAllText(scripted, @"{
            ""listFailure"": { ""category"": ""driverFailure"", ""message"": ""no dsm"" },
            ""devices"": [{ ""id"": ""a"", ""capabilitiesFailure"": { ""category"": ""deviceBusy"", ""message"": ""in use"" } }]
        }");
        using (var client = HostClient.StartVirtual(scripted))
        {
            client.Hello();
            var listErr = client.Call(new ListDevicesParams()).Error!;
            Assert.Equal("driverFailure", listErr.Category);
            Assert.Equal("no dsm", listErr.Message);

            var capsErr = client.Call(new GetCapabilitiesParams { DeviceId = "a" }).Error!;
            Assert.Equal("deviceBusy", capsErr.Category);
            Assert.Equal("in use", capsErr.Message);
        }

        using (var broken = HostClient.StartVirtual(_dir.File("missing-scenario.json")))
        {
            broken.Hello();
            Assert.Equal("unknown", broken.Call(new ListDevicesParams()).Error!.Category);

            int scanId = StartScan(broken, "a", Settings(PaperSource.Flatbed, 100, ColorMode.Color),
                Output(ImageFormatKind.Png));
            var scanErr = Assert.IsType<ErrorEvent>(broken.ReadScan(scanId).Last());
            Assert.Equal(ScanErrorCategory.DriverFailure, scanErr.Category);
            Assert.Null(broken.Call(new PingParams()).Error);
        }
    }

    [Fact]
    public void Scan_timeout_on_an_uncooperative_driver_reports_driver_failure_and_exits_with_code_4()
    {
        string scenario = _dir.File("uncooperative-timeout.json");
        File.WriteAllText(scenario, "{ \"devices\": [" +
            Device("a", scan: @"{ ""hangAfterPages"": 1, ""ignoreCancel"": true }") + "] }");
        using var client = new HostClient("--engine=virtual", "--virtual-scenario=" + scenario,
            "--scan-timeout-seconds=1");
        client.Hello();

        int scanId = StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));
        var error = Assert.IsType<ErrorEvent>(client.ReadScan(scanId).Last());
        Assert.Equal(ScanErrorCategory.DriverFailure, error.Category);
        Assert.Equal(1, error.PageCount);
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(15)));
        Assert.Equal(4, client.ExitCode);
    }

    [Fact]
    public void A_request_sent_after_a_driver_ignored_cancellation_gets_no_answer()
    {
        string scenario = _dir.File("uncooperative-request.json");
        File.WriteAllText(scenario, "{ \"devices\": [" +
            Device("a", scan: @"{ ""hangAfterPages"": 1, ""ignoreCancel"": true }") + "] }");
        using var client = new HostClient("--engine=virtual", "--virtual-scenario=" + scenario,
            "--scan-timeout-seconds=1");
        client.Hello();

        int scanId = StartScan(client, "a", Settings(PaperSource.Feeder, 100, ColorMode.Color),
            Output(ImageFormatKind.Png));
        Assert.IsType<ErrorEvent>(client.ReadScan(scanId).Last());

        // The helper has given up on the driver and is about to exit. It once answered a request
        // sent now with "a scan is running", which a client takes for the result. Left unanswered,
        // the client sends the request again, to a new helper.
        try
        {
            client.Send(new ListDevicesParams());
        }
        catch (IOException)
        {
            // The helper was quicker and is gone, so nobody is there to answer.
        }

        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(15)));
        Assert.Equal(4, client.ExitCode);
        Assert.Throws<TimeoutException>(() => client.ReadRawResponse(TimeSpan.FromMilliseconds(500)));
    }

    [Fact]
    public void Empty_device_id_is_rejected_before_touching_disk_or_engine()
    {
        using var client = Start(Device("a"));
        Assert.Equal(ProtocolErrors.InvalidRequest,
            client.Call(new GetCapabilitiesParams { DeviceId = "" }).Error!.Category);

        string untouched = _dir.File("untouched-out");
        var start = client.Call(new StartScanParams
        {
            DeviceId = "   ",
            Settings = Settings(PaperSource.Flatbed, 100, ColorMode.Color),
            Output = FileOutput(untouched, ImageFormatKind.Png),
        });
        Assert.Equal(ProtocolErrors.InvalidRequest, start.Error!.Category);
        Assert.False(Directory.Exists(untouched));
    }

    [Fact]
    public void The_helper_exits_after_being_idle()
    {
        using var client = HostClient.StartVirtual();
        client.Hello(idleTimeoutSeconds: 2);
        Assert.False(client.WaitForExit(TimeSpan.FromMilliseconds(500)));
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(15)));
        Assert.Equal(0, client.ExitCode);
    }

    [Fact]
    public void The_helper_exits_when_the_client_process_is_gone()
    {
        using var stand_in = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
        {
            FileName = "cmd.exe", Arguments = "/c pause", UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true,
        })!;
        using var client = HostClient.StartVirtual();
        client.Hello(parentProcessId: stand_in.Id);
        Assert.False(client.WaitForExit(TimeSpan.FromMilliseconds(500)));
        stand_in.Kill();
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(15)));
    }

    [Fact]
    public void The_log_file_named_in_hello_records_the_session()
    {
        string log = _dir.File("logs\\host.log");
        using (var client = HostClient.StartVirtual())
        {
            client.Hello(logFile: log);
            client.Call(new ListDevicesParams());
            client.Call(new ShutdownParams());
            Assert.True(client.WaitForExit(TimeSpan.FromSeconds(10)));
        }
        string text = File.ReadAllText(log, Encoding.UTF8);
        Assert.Contains("started", text);
        Assert.Contains("listDevices", text);
        Assert.Contains("Stopped.", text);
    }

    [Fact]
    public void A_locked_rotated_log_file_does_not_disable_logging()
    {
        string logPath = _dir.File("logs\\locked.log");
        Directory.CreateDirectory(Path.GetDirectoryName(logPath)!);
        using (var big = new FileStream(logPath, FileMode.Create, FileAccess.Write))
            big.SetLength(6 * 1024 * 1024);

        using var lockedOld = new FileStream(logPath + ".old", FileMode.Create, FileAccess.ReadWrite, FileShare.None);
        using (var log = new Logging.HostLog())
        {
            Assert.True(log.Open(logPath));
            log.Info("still logging");
        }
        Assert.Contains("still logging", File.ReadAllText(logPath, Encoding.UTF8));
    }

    // ---- helpers ----

    private HostClient Start(params string[] devices)
    {
        string scenario = _dir.File("scenario-" + Guid.NewGuid().ToString("N") + ".json");
        File.WriteAllText(scenario, "{ \"devices\": [" + string.Join(",", devices) + "] }");
        var client = HostClient.StartVirtual(scenario);
        client.Hello();
        return client;
    }

    private static string Device(string id, string? name = null, string technology = "twain", string? caps = Caps,
        string scan = "{}")
    {
        return "{ \"id\": \"" + id + "\", \"name\": \"" + (name ?? id) + "\", \"technology\": \"" + technology +
               "\", \"capabilities\": " + (caps ?? "null") + ", \"scan\": " + scan + " }";
    }

    private static int StartScan(HostClient client, string deviceId, ScanSettings settings, OutputSettings output)
    {
        var response = client.Call(new StartScanParams { DeviceId = deviceId, Settings = settings, Output = output });
        Assert.Null(response.Error);
        return ((StartScanResult) response.Result!).ScanId;
    }

    private static ScanSettings Settings(PaperSource source, int resolution, ColorMode mode) => new ScanSettings
    {
        PaperSource = source,
        Resolution = resolution,
        ColorMode = mode,
        PageSize = new PageSize(210, 297),
    };

    /// <summary>Into a folder of this test, for the tests that do not look at the files.</summary>
    private OutputSettings Output(ImageFormatKind format) => FileOutput(_dir.File("pages"), format);

    private static OutputSettings FileOutput(string directory, ImageFormatKind format) =>
        new OutputSettings { Directory = directory, Format = format };

    private static void WaitUntil(Func<bool> condition, TimeSpan timeout)
    {
        var elapsed = Stopwatch.StartNew();
        while (elapsed.Elapsed < timeout)
        {
            if (condition()) return;
            Thread.Sleep(25);
        }
        Assert.True(condition(), $"Condition was not met within {timeout.TotalSeconds} s.");
    }

    private static bool SharedLogContains(string path, string expected)
    {
        if (!File.Exists(path)) return false;
        using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var reader = new StreamReader(stream, Encoding.UTF8);
        return reader.ReadToEnd().Contains(expected);
    }
}
