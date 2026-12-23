using System;
using System.Drawing;
using System.IO;
using System.Linq;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;
using PaperIo.Host.Protocol;
using PaperIo.Host.Scanning;
using Xunit;
using ColorMode = PaperIo.Host.Engines.ColorMode;

namespace PaperIo.Host.Tests;

/// <summary>
/// The real paper_io_host.exe with its real engine: NAPS2.Sdk, its worker processes and the
/// drivers of this computer. Every other test that starts the helper gives it virtual scanners,
/// and the tests of the engine itself replace the library with a stand-in.
///
/// The first test needs no scanner. The second scans with the sample driver of the TWAIN Working
/// Group and is skipped on a computer without it. Scanning with a device stays a manual test, see
/// TODO.md.
/// </summary>
public sealed class RealEngineProcessTests : IDisposable
{
    /// <summary>The name under which the sample driver appears in the list of scanners.</summary>
    private const string SampleScanner = "twain:TWAIN2 FreeImage Software Scanner";

    /// <summary>Listing asks every driver on the computer; a scan starts a worker and a driver.</summary>
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(60);

    private readonly TempDir _dir = new TempDir();

    public void Dispose() => _dir.Dispose();

    [Fact]
    public void Lists_the_scanners_of_this_computer_and_refuses_unknown_ones()
    {
        using var client = Start();

        var listed = client.Call(new ListDevicesParams(), Patience);
        Assert.Null(listed.Error);
        foreach (var device in ((ListDevicesResult) listed.Result!).Devices)
        {
            Assert.StartsWith(device.Technology == Technology.Twain ? "twain:" : "wia:", device.Id);
            Assert.False(string.IsNullOrWhiteSpace(device.Name));
        }

        var noSuchId = client.Call(new GetCapabilitiesParams { DeviceId = "nonsense" }, Patience);
        Assert.Equal("deviceUnavailable", noSuchId.Error!.Category);
        var noSuchDriver = client.Call(new GetCapabilitiesParams { DeviceId = "twain:no such driver" }, Patience);
        Assert.Equal("deviceUnavailable", noSuchDriver.Error!.Category);

        int scanId = StartScan(client, "twain:no such driver", ColorMode.Color,
            new OutputSettings { Delivery = Delivery.Memory, Format = ImageFormatKind.Png });
        var error = Assert.IsType<ErrorEvent>(Assert.Single(client.ReadScan(scanId, Patience)).Message);
        Assert.Equal(ErrorCategory.DeviceUnavailable, error.Category);
        Assert.Equal(0, error.PageCount);

        client.CloseInput();
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(15)));
        Assert.Equal(0, client.ExitCode);
    }

    [SampleDriverFact]
    public void Scans_with_the_sample_driver_to_a_file_and_to_memory()
    {
        using var client = Start();
        var devices = ((ListDevicesResult) client.Call(new ListDevicesParams(), Patience).Result!).Devices;
        Assert.Contains(SampleScanner, devices.Select(d => d.Id));

        var caps = ((CapabilitiesResult) client.Call(new GetCapabilitiesParams { DeviceId = SampleScanner },
            Patience).Result!).Caps;
        Assert.Contains(100, caps.Flatbed!.Resolutions!);
        Assert.Contains(ColorMode.Grayscale, caps.Flatbed.ColorModes!);

        string output = _dir.File("out");
        int toFile = StartScan(client, SampleScanner, ColorMode.Grayscale,
            new OutputSettings { Delivery = Delivery.File, Directory = output, Format = ImageFormatKind.Png });
        var file = SinglePage(client, toFile);
        Assert.Null(file.Data);
        Assert.Equal(ColorMode.Grayscale, ((PageEvent) file.Message).ColorMode);
        using (var image = Image.FromFile(((PageEvent) file.Message).Path!))
            AssertIsTheA4Page((PageEvent) file.Message, image);
        Assert.Single(Directory.GetFiles(output));

        // A second scan in the same session, on the other way of delivery.
        int toMemory = StartScan(client, SampleScanner, ColorMode.Color,
            new OutputSettings { Delivery = Delivery.Memory, Format = ImageFormatKind.Jpeg });
        var memory = SinglePage(client, toMemory);
        Assert.Equal(ColorMode.Color, ((PageEvent) memory.Message).ColorMode);
        using (var image = Image.FromStream(new MemoryStream(memory.Data!)))
            AssertIsTheA4Page((PageEvent) memory.Message, image);
    }

    private HostClient Start()
    {
        var client = new HostClient("--engine=naps2", "--list-timeout-seconds=10", "--scan-timeout-seconds=30");
        client.Hello(tempDir: _dir.File("tmp"));
        return client;
    }

    /// <summary>Asks for an A4 page from the flatbed at 100 DPI.</summary>
    private static int StartScan(HostClient client, string deviceId, ColorMode mode, OutputSettings output)
    {
        var response = client.Call(new StartScanParams
        {
            DeviceId = deviceId,
            Settings = new ScanSettings
            {
                PaperSource = PaperSource.Flatbed,
                Resolution = 100,
                ColorMode = mode,
                PageSize = new PageSizeMm(210, 297),
            },
            Output = output,
        }, Patience);
        Assert.Null(response.Error);
        return ((StartScanResult) response.Result!).ScanId;
    }

    /// <summary>The flatbed gives one page, and the scan ends well.</summary>
    private static ReceivedEvent SinglePage(HostClient client, int scanId)
    {
        var events = client.ReadScan(scanId, Patience);
        Assert.Equal(2, events.Count);
        Assert.IsType<PageEvent>(events[0].Message);
        Assert.Equal(1, Assert.IsType<FinishedEvent>(events[1].Message).PageCount);
        return events[0];
    }

    /// <summary>What the event says about the page is true of the image, and the page is the one asked for.</summary>
    private static void AssertIsTheA4Page(PageEvent page, Image image)
    {
        Assert.Equal(page.Width, image.Width);
        Assert.Equal(page.Height, image.Height);
        Assert.Equal(100, page.DpiX);
        Assert.Equal(100, page.DpiY);
        // 210 x 297 mm at 100 DPI is 827 x 1169 pixels; a driver may round the other way.
        Assert.InRange(image.Width, 825, 828);
        Assert.InRange(image.Height, 1168, 1170);
    }
}

/// <summary>
/// A test that scans with the sample driver of the TWAIN Working Group, a scanner that needs no
/// device. On a computer without the driver the test is reported as skipped, with the reason.
/// </summary>
public sealed class SampleDriverFactAttribute : FactAttribute
{
    public SampleDriverFactAttribute()
    {
        // The 32-bit driver: the helper prefers it, and the 64-bit one crashes (docs/twain.md).
        string driver = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),
            "twain_32", "sample2", "TWAINDS_Sample32.ds");
        if (!File.Exists(driver))
            Skip = "The sample driver of the TWAIN Working Group is not installed: " + driver;
    }
}
