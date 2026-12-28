using PaperIo.Host.Imaging;
using PaperIo.Host.Model;
using PaperIo.Host.Scanning;
using Xunit;

namespace PaperIo.Host.Tests;

public sealed class SettingsValidatorTests
{
    private static ScanSettings A4(PaperSource source = PaperSource.Feeder, int resolution = 300,
        ColorMode mode = ColorMode.Color) => new ScanSettings
    {
        PaperSource = source, Resolution = resolution, ColorMode = mode, PageSize = new PageSize(210, 297),
    };

    private static ScannerCapabilities Caps(PageSize? area = null) => new ScannerCapabilities
    {
        PaperSources = new[] { PaperSource.Flatbed, PaperSource.Feeder },
        Flatbed = new SourceCapabilities
        {
            Resolutions = new[] { 200, 400 },
            ColorModes = new[] { ColorMode.Color, ColorMode.Grayscale },
            MaxScanArea = area ?? new PageSize(215.9, 297),
        },
        Feeder = new SourceCapabilities
        {
            Resolutions = new[] { 200, 400 },
            ColorModes = new[] { ColorMode.Color },
            MaxScanArea = area ?? new PageSize(215.9, 355.6),
        },
    };

    private static OutputSettings Output() => new OutputSettings { Directory = "C:\\scans" };

    // ---- device-independent checks ----

    [Theory]
    [InlineData(-1000, true)]
    [InlineData(1000, true)]
    [InlineData(-1001, false)]
    [InlineData(1001, false)]
    public void Brightness_and_contrast_must_be_within_range(int value, bool valid)
    {
        foreach (bool brightness in new[] { true, false })
        {
            var settings = A4();
            if (brightness) settings.Brightness = value;
            else settings.Contrast = value;
            if (valid) SettingsValidator.CheckRequest(settings, Output(), false);
            else Assert.Throws<InvalidSettingsException>(() => SettingsValidator.CheckRequest(settings, Output(), false));
        }
    }

    [Theory]
    [InlineData(0)]
    [InlineData(-300)]
    [InlineData(100000)]
    public void A_nonsensical_resolution_is_refused(int resolution)
    {
        Assert.Throws<InvalidSettingsException>(() =>
            SettingsValidator.CheckRequest(A4(resolution: resolution), Output(), false));
    }

    [Theory]
    [InlineData(0, 297)]
    [InlineData(210, -1)]
    [InlineData(double.NaN, 297)]
    [InlineData(210, 100000)]
    public void A_nonsensical_page_size_is_refused(double width, double height)
    {
        var settings = A4();
        settings.PageSize = new PageSize(width, height);
        Assert.Throws<InvalidSettingsException>(() => SettingsValidator.CheckRequest(settings, Output(), false));
    }

    [Fact]
    public void With_the_driver_window_the_scan_settings_are_not_needed_or_checked()
    {
        SettingsValidator.CheckRequest(null, Output(), true);
        Assert.Throws<InvalidSettingsException>(() => SettingsValidator.CheckRequest(null, Output(), false));
    }

    [Theory]
    [InlineData("")]
    [InlineData("  ")]
    [InlineData("relative\\folder")]
    [InlineData("\\rooted-but-no-drive")]
    [InlineData("C:relative\\folder")]
    [InlineData("C:")]
    public void The_output_directory_must_be_an_absolute_path(string directory)
    {
        var output = new OutputSettings { Directory = directory };
        Assert.Throws<InvalidSettingsException>(() => SettingsValidator.CheckRequest(A4(), output, false));
    }

    [Theory]
    [InlineData("C:\\scans", "page", true)]
    [InlineData("C:/scans", "page", true)]
    [InlineData("\\\\server\\share\\scans", "page", true)]
    [InlineData("//server/share/scans", "page", true)]
    [InlineData("C:\\scans", "", false)]
    [InlineData("C:\\scans", "a\\b", false)]
    [InlineData("C:\\scans", "what?", false)]
    public void The_file_name_prefix_must_be_usable_in_a_file_name(string directory, string prefix, bool valid)
    {
        var output = new OutputSettings { Directory = directory, FileNamePrefix = prefix };
        if (valid) SettingsValidator.CheckRequest(A4(), output, false);
        else Assert.Throws<InvalidSettingsException>(() => SettingsValidator.CheckRequest(A4(), output, false));
    }

    [Theory]
    [InlineData(0)]
    [InlineData(101)]
    public void Jpeg_quality_must_be_a_percentage(int quality)
    {
        var output = Output();
        output.JpegQuality = quality;
        Assert.Throws<InvalidSettingsException>(() => SettingsValidator.CheckRequest(A4(), output, false));
    }

    // ---- checks against the device ----

    [Fact]
    public void Supported_settings_pass_unchanged()
    {
        var requested = A4(resolution: 200);
        var result = SettingsValidator.Resolve(requested, Caps());
        Assert.Equal(200, result.Resolution);
        Assert.Same(requested.PageSize, result.PageSize);
    }

    [Fact]
    public void A_missing_paper_source_is_refused()
    {
        var error = Assert.Throws<ScanException>(() =>
            SettingsValidator.Resolve(A4(PaperSource.Duplex, 200), Caps()));
        Assert.Equal(ScanErrorCategory.UnsupportedSetting, error.Category);
    }

    [Fact]
    public void A_missing_colour_mode_is_refused_per_source()
    {
        SettingsValidator.Resolve(A4(PaperSource.Flatbed, 200, ColorMode.Grayscale), Caps());
        var error = Assert.Throws<ScanException>(() =>
            SettingsValidator.Resolve(A4(PaperSource.Feeder, 200, ColorMode.Grayscale), Caps()));
        Assert.Equal(ScanErrorCategory.UnsupportedSetting, error.Category);
    }

    [Fact]
    public void An_unsupported_resolution_is_refused_unless_the_nearest_is_allowed()
    {
        var settings = A4(resolution: 350);
        Assert.Equal(ScanErrorCategory.UnsupportedSetting,
            Assert.Throws<ScanException>(() => SettingsValidator.Resolve(settings, Caps())).Category);

        settings.UnsupportedResolution = UnsupportedResolutionPolicy.Nearest;
        Assert.Equal(400, SettingsValidator.Resolve(settings, Caps()).Resolution);
        Assert.Equal(350, settings.Resolution); // the request itself is left alone
    }

    [Theory]
    [InlineData(300, 200)] // equally far from 200 and 400: the lower one
    [InlineData(50, 200)]
    [InlineData(1200, 400)]
    public void The_nearest_resolution_is_predictable(int requested, int expected)
    {
        var settings = A4(resolution: requested);
        settings.UnsupportedResolution = UnsupportedResolutionPolicy.Nearest;
        Assert.Equal(expected, SettingsValidator.Resolve(settings, Caps()).Resolution);
    }

    [Fact]
    public void A_page_larger_than_the_scan_area_is_refused_unless_clipping_is_allowed()
    {
        var settings = A4(PaperSource.Flatbed, 200);
        settings.PageSize = new PageSize(297, 420);
        Assert.Equal(ScanErrorCategory.UnsupportedSetting,
            Assert.Throws<ScanException>(() => SettingsValidator.Resolve(settings, Caps())).Category);

        settings.OversizedPage = OversizedPagePolicy.Clip;
        var clipped = SettingsValidator.Resolve(settings, Caps()).PageSize;
        Assert.Equal(215.9, clipped.WidthMm);
        Assert.Equal(297, clipped.HeightMm);
    }

    [Fact]
    public void Only_the_side_that_does_not_fit_is_clipped()
    {
        var settings = A4(PaperSource.Flatbed, 200);
        settings.PageSize = new PageSize(100, 420);
        settings.OversizedPage = OversizedPagePolicy.Clip;
        var clipped = SettingsValidator.Resolve(settings, Caps()).PageSize;
        Assert.Equal(100, clipped.WidthMm);
        Assert.Equal(297, clipped.HeightMm);
    }

    [Fact]
    public void A_scan_area_marginally_smaller_than_the_page_still_fits()
    {
        // A scanner that reports 11.69 in for A4 height: 296.93 mm, 0.07 mm short of 297.
        var caps = Caps(new PageSize(215.9, 296.93));
        var result = SettingsValidator.Resolve(A4(PaperSource.Flatbed, 200), caps);
        // Accepted even with "reject", and the driver is never asked for more than its area.
        Assert.Equal(296.93, result.PageSize.HeightMm);
        Assert.Equal(210, result.PageSize.WidthMm);
    }

    [Fact]
    public void Beyond_the_tolerance_the_page_does_not_fit()
    {
        var caps = Caps(new PageSize(215.9, 297 / (1 + SettingsValidator.AreaTolerance) - 0.5));
        Assert.Throws<ScanException>(() => SettingsValidator.Resolve(A4(PaperSource.Flatbed, 200), caps));
    }

    [Fact]
    public void What_the_scanner_did_not_report_is_not_checked_whatever_the_flags()
    {
        var settings = A4(PaperSource.Duplex, 1234, ColorMode.BlackAndWhite);
        settings.PageSize = new PageSize(1000, 2000);

        var nothing = SettingsValidator.Resolve(settings, new ScannerCapabilities());
        Assert.Equal(1234, nothing.Resolution);
        Assert.Same(settings.PageSize, nothing.PageSize);

        var sourcesOnly = new ScannerCapabilities { PaperSources = new[] { PaperSource.Duplex }, Feeder = new SourceCapabilities() };
        Assert.Equal(1234, SettingsValidator.Resolve(settings, sourcesOnly).Resolution);

        var emptyLists = new ScannerCapabilities
        {
            Feeder = new SourceCapabilities { Resolutions = new int[0], ColorModes = new ColorMode[0] },
        };
        Assert.Equal(1234, SettingsValidator.Resolve(settings, emptyLists).Resolution);
    }

    [Fact]
    public void Duplex_is_checked_against_the_feeder_when_it_has_no_capabilities_of_its_own()
    {
        var caps = Caps();
        caps.PaperSources = new[] { PaperSource.Feeder, PaperSource.Duplex };
        Assert.Throws<ScanException>(() =>
            SettingsValidator.Resolve(A4(PaperSource.Duplex, 200, ColorMode.Grayscale), caps));
        SettingsValidator.Resolve(A4(PaperSource.Duplex, 200), caps);
    }
}
