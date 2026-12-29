using System;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using PaperIo.Host.Engines.Naps2;
using PaperIo.Host.Imaging;
using PaperIo.Host.Model;
using PaperIo.Host.Protocol;
using Xunit;
using Xunit.Abstractions;
using ColorMode = PaperIo.Host.Model.ColorMode;

namespace PaperIo.Host.Tests;

/// <summary>
/// The real paper_io_host.exe with its real engine: NAPS2.Sdk, its worker processes and the
/// drivers of this computer. Every other test that starts the helper gives it virtual scanners,
/// and the tests of the engine itself replace the library with a stand-in.
///
/// The first test needs no scanner. The second scans with the sample driver of the TWAIN Working
/// Group and is skipped on a computer without it. Scanning with a device stays a manual test, see
/// docs/project_structure.md.
/// </summary>
public sealed class RealEngineProcessTests : IDisposable
{
    /// <summary>The name under which the sample driver appears in the list of scanners.</summary>
    private const string SampleScanner = "twain:TWAIN2 FreeImage Software Scanner";

    /// <summary>Listing asks every driver on the computer; a scan starts a worker and a driver.</summary>
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(60);

    /// <summary>How many lines of a log go to the output of a test.</summary>
    private const int LogLines = 300;

    private readonly TempDir _dir = new TempDir();
    private readonly ITestOutputHelper _output;

    public RealEngineProcessTests(ITestOutputHelper output) => _output = output;

    private string HostLog => _dir.File("host.log");

    /// <summary>
    /// Puts the logs of the helper into the output of the test, which is shown when the test fails.
    /// The test alone cannot tell what the drivers of a computer did: a source of scanners that
    /// hangs only shows as a request without an answer.
    /// </summary>
    public void Dispose()
    {
        _output.WriteLine(LogTail(HostLog));
        _output.WriteLine(LogTail(Naps2Workers.WorkerLogPath(HostLog)));
        _dir.Dispose();
    }

    private static string LogTail(string path)
    {
        string name = Path.GetFileName(path);
        if (!File.Exists(path)) return $"--- {name}: not written";
        try
        {
            // The helper, or a worker it left behind, may still have the file open.
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(stream, Encoding.UTF8);
            var lines = reader.ReadToEnd().Split(new[] { "\r\n", "\n" }, StringSplitOptions.None);
            int skipped = Math.Max(0, lines.Length - LogLines);
            string title = skipped == 0 ? $"--- {name}" : $"--- {name}, the last {LogLines} lines";
            return title + Environment.NewLine + string.Join(Environment.NewLine, lines.Skip(skipped));
        }
        catch (IOException e)
        {
            return $"--- {name}: cannot be read: {e.Message}";
        }
    }

    [Fact]
    public void Lists_the_scanners_of_this_computer_and_refuses_unknown_ones()
    {
        using var client = Start();

        var listed = client.Call(new ListDevicesParams(), Patience);
        Assert.Null(listed.Error);
        foreach (var device in ((ListDevicesResult) listed.Result!).Devices)
        {
            Assert.StartsWith(device.Technology == ScannerTechnology.Twain ? "twain:" : "wia:", device.Id);
            Assert.False(string.IsNullOrWhiteSpace(device.Name));
        }

        var noSuchId = client.Call(new GetCapabilitiesParams { DeviceId = "nonsense" }, Patience);
        Assert.Equal("deviceUnavailable", noSuchId.Error!.Category);
        var noSuchDriver = client.Call(new GetCapabilitiesParams { DeviceId = "twain:no such driver" }, Patience);
        Assert.Equal("deviceUnavailable", noSuchDriver.Error!.Category);

        int scanId = StartScan(client, "twain:no such driver", ColorMode.Color, Output(ImageFormatKind.Png));
        var error = Assert.IsType<ErrorEvent>(Assert.Single(client.ReadScan(scanId, Patience)));
        Assert.Equal(ScanErrorCategory.DeviceUnavailable, error.Category);
        Assert.Equal(0, error.PageCount);

        client.CloseInput();
        Assert.True(client.WaitForExit(TimeSpan.FromSeconds(15)));
        Assert.Equal(0, client.ExitCode);
    }

    [Fact]
    public void Lists_virtual_scanners_next_to_those_of_this_computer_and_scans_with_one()
    {
        using var client = Start("--engine=naps2+virtual");

        var devices = ((ListDevicesResult) client.Call(new ListDevicesParams(), Patience).Result!).Devices;
        var made = devices.Where(d => d.Id.StartsWith("virtual-")).Select(d => d.Id).ToList();
        Assert.Equal(new[] { "virtual-duplex", "virtual-empty-feeder", "virtual-paper-jam" }, made);
        // The real ones come first.
        Assert.Equal(made, devices.Skip(devices.Count - made.Count).Select(d => d.Id));
        Assert.All(devices.Take(devices.Count - made.Count),
            d => Assert.StartsWith(d.Technology == ScannerTechnology.Twain ? "twain:" : "wia:", d.Id));

        var caps = client.Call(new GetCapabilitiesParams { DeviceId = "virtual-duplex" }, Patience);
        Assert.Contains(ScanMethod.Duplex, ((CapabilitiesResult) caps.Result!).Caps.Methods!);
        int scanId = StartScan(client, "virtual-duplex", ColorMode.Color, Output(ImageFormatKind.Png));
        Assert.True(File.Exists(SinglePage(client, scanId).Path));

        // A scanner that is not virtual is still asked of the drivers.
        var noSuchDriver = client.Call(new GetCapabilitiesParams { DeviceId = "twain:no such driver" }, Patience);
        Assert.Equal("deviceUnavailable", noSuchDriver.Error!.Category);
    }

    [SampleDriverFact]
    public void Scans_twice_with_the_sample_driver()
    {
        using var client = Start();
        var devices = ((ListDevicesResult) client.Call(new ListDevicesParams(), Patience).Result!).Devices;
        Assert.Contains(SampleScanner, devices.Select(d => d.Id));

        var caps = ((CapabilitiesResult) client.Call(new GetCapabilitiesParams { DeviceId = SampleScanner },
            Patience).Result!).Caps;
        Assert.Contains(100, caps.Flatbed!.Resolutions!);
        Assert.Contains(ColorMode.Grayscale, caps.Flatbed.ColorModes!);

        int first = StartScan(client, SampleScanner, ColorMode.Grayscale, Output(ImageFormatKind.Png));
        var gray = SinglePage(client, first);
        Assert.Equal(ColorMode.Grayscale, gray.ColorMode);
        using (var image = Image.FromFile(gray.Path))
            AssertIsTheA4Page(gray, image);
        Assert.Single(Directory.GetFiles(_dir.File("out")));

        // A second scan in the same session, in another format.
        int second = StartScan(client, SampleScanner, ColorMode.Color, Output(ImageFormatKind.Jpeg));
        var color = SinglePage(client, second);
        Assert.Equal(ColorMode.Color, color.ColorMode);
        using (var image = Image.FromFile(color.Path))
            AssertIsTheA4Page(color, image);
        Assert.Equal(2, Directory.GetFiles(_dir.File("out")).Length);
    }

    private OutputSettings Output(ImageFormatKind format) =>
        new OutputSettings { Directory = _dir.File("out"), Format = format };

    private HostClient Start(string engine = "--engine=naps2")
    {
        var client = new HostClient(engine, "--list-timeout-seconds=10", "--scan-timeout-seconds=30");
        client.Hello(logFile: HostLog);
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
                Method = ScanMethod.Flatbed,
                Resolution = 100,
                ColorMode = mode,
                PageSize = new PageSize(210, 297),
            },
            Output = output,
        }, Patience);
        Assert.Null(response.Error);
        return ((StartScanResult) response.Result!).ScanId;
    }

    /// <summary>The flatbed gives one page, and the scan ends well.</summary>
    private static PageEvent SinglePage(HostClient client, int scanId)
    {
        var events = client.ReadScan(scanId, Patience);
        Assert.Equal(2, events.Count);
        Assert.Equal(1, Assert.IsType<FinishedEvent>(events[1]).PageCount);
        return Assert.IsType<PageEvent>(events[0]);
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
