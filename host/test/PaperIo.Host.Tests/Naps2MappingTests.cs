using System;
using System.Collections.Immutable;
using System.Linq;
using NAPS2.Images;
using NAPS2.Scan;
using NAPS2.Scan.Exceptions;
using PaperIo.Host.Engines;
using PaperIo.Host.Engines.Naps2;
using Xunit;
using PaperSource = PaperIo.Host.Engines.PaperSource;

namespace PaperIo.Host.Tests;

public sealed class Naps2MappingTests
{
    // ---- device list ----

    [Fact]
    public void A_driver_installed_in_both_versions_is_listed_once_and_served_by_the_32_bit_one()
    {
        var result = DeviceListBuilder.Build(
            new[] { new RawDevice("Both", "Both"), new RawDevice("Only32", "Only32") },
            new[] { new RawDevice("Both", "Both"), new RawDevice("Only64", "Only64") },
            new[] { new RawDevice("{guid}\\0000", "Flatbed via WIA") });

        Assert.Equal(new[] { "twain:Both", "twain:Only32", "twain:Only64", "wia:{guid}\\0000" },
            result.Devices.Select(d => d.Id));
        Assert.False(result.TwainIs64Bit["Both"]);
        Assert.False(result.TwainIs64Bit["Only32"]);
        Assert.True(result.TwainIs64Bit["Only64"]);
        Assert.Equal(Technology.Wia, result.Devices.Last().Technology);
        Assert.Equal("Flatbed via WIA", result.Devices.Last().Name);
    }

    [Fact]
    public void The_64_bit_driver_can_be_preferred_without_changing_the_list()
    {
        var twain32 = new[] { new RawDevice("Both", "Both"), new RawDevice("Only32", "Only32") };
        var twain64 = new[] { new RawDevice("Only64", "Only64"), new RawDevice("Both", "Both") };
        var usual = DeviceListBuilder.Build(twain32, twain64, new RawDevice[0]);
        var preferred = DeviceListBuilder.Build(twain32, twain64, new RawDevice[0], preferTwain64: true);

        Assert.Equal(usual.Devices.Select(d => d.Id), preferred.Devices.Select(d => d.Id));
        Assert.True(preferred.TwainIs64Bit["Both"]);
        Assert.False(preferred.TwainIs64Bit["Only32"]);
        Assert.True(preferred.TwainIs64Bit["Only64"]);
    }

    [Fact]
    public void Entries_windows_adds_to_the_twain_list_for_wia_scanners_are_skipped()
    {
        var result = DeviceListBuilder.Build(
            new[] { new RawDevice("WIA-Some Scanner", "WIA-Some Scanner"), new RawDevice("Real", "Real") },
            new[] { new RawDevice("WIA-Some Scanner", "WIA-Some Scanner") },
            new RawDevice[0]);
        Assert.Equal(new[] { "twain:Real" }, result.Devices.Select(d => d.Id));
    }

    // ---- capabilities ----

    [Fact]
    public void Capabilities_are_translated_per_source()
    {
        var feeder = new PerSourceCaps
        {
            DpiCaps = new DpiCaps { Values = ImmutableList.Create(300, 100, 200, 200) },
            BitDepthCaps = new BitDepthCaps { SupportsColor = true, SupportsBlackAndWhite = true },
            PageSizeCaps = new PageSizeCaps { ScanArea = new PageSize(8.5m, 14m, PageSizeUnit.Inch) },
        };
        var caps = CapsMapper.Map(new ScanCaps
        {
            MetadataCaps = new MetadataCaps { Manufacturer = " Example ", Model = "X1", SerialNumber = "" },
            PaperSourceCaps = new PaperSourceCaps { SupportsFeeder = true, SupportsDuplex = true },
            FeederCaps = feeder,
            DuplexCaps = feeder,
        });

        Assert.Equal("Example", caps.Manufacturer);
        Assert.Equal("X1", caps.Model);
        Assert.Null(caps.SerialNumber);
        Assert.Equal(new[] { PaperSource.Feeder, PaperSource.Duplex }, caps.PaperSources);
        Assert.Null(caps.Flatbed);
        Assert.Equal(new[] { 100, 200, 300 }, caps.Feeder!.Resolutions);
        Assert.Equal(new[] { ColorMode.Color, ColorMode.BlackAndWhite }, caps.Feeder.ColorModes);
        Assert.Equal(215.9, caps.Feeder.MaxScanArea!.WidthMm);
        Assert.Equal(355.6, caps.Feeder.MaxScanArea.HeightMm);
        Assert.NotNull(caps.Duplex);
    }

    [Fact]
    public void What_the_library_did_not_get_stays_unknown()
    {
        // NAPS2.Sdk returns empty capabilities when a TWAIN driver cannot be opened.
        var empty = CapsMapper.Map(new ScanCaps());
        Assert.Null(empty.PaperSources);
        Assert.Null(empty.Flatbed);
        Assert.Null(empty.Manufacturer);

        // An old WIA driver: sources are known, nothing else.
        var partial = CapsMapper.Map(new ScanCaps
        {
            PaperSourceCaps = new PaperSourceCaps { SupportsFlatbed = true },
            FlatbedCaps = new PerSourceCaps
            {
                DpiCaps = new DpiCaps(),
                BitDepthCaps = new BitDepthCaps(),
                PageSizeCaps = new PageSizeCaps(),
            },
        });
        Assert.Equal(new[] { PaperSource.Flatbed }, partial.PaperSources);
        Assert.Null(partial.Flatbed!.Resolutions);
        Assert.Null(partial.Flatbed.ColorModes);
        Assert.Null(partial.Flatbed.MaxScanArea);

        // No source at all is a driver that did not answer, not a scanner without sources.
        Assert.Null(CapsMapper.Map(new ScanCaps { PaperSourceCaps = new PaperSourceCaps() }).PaperSources);
    }

    // ---- options ----

    [Fact]
    public void Every_setting_is_passed_to_the_library_explicitly()
    {
        var request = new EngineScanRequest
        {
            DeviceId = "twain:X",
            PaperSource = PaperSource.Duplex,
            Resolution = 300,
            ColorMode = ColorMode.Grayscale,
            PageSize = new PageSizeMm(210, 297),
            Brightness = -100,
            Contrast = 250,
        };
        var options = OptionsMapper.ForScan(request, new Naps2Device(Driver.Twain, "X", true));

        Assert.Equal(Driver.Twain, options.Driver);
        Assert.Equal("X", options.Device!.ID);
        Assert.Equal(TwainDsm.NewX64, options.TwainOptions.Dsm);
        Assert.False(options.TwainOptions.ShowProgress);
        Assert.False(options.UseNativeUI);
        Assert.Equal(NAPS2.Scan.PaperSource.Duplex, options.PaperSource);
        Assert.Equal(300, options.Dpi);
        Assert.Equal(BitDepth.Grayscale, options.BitDepth);
        // 210 x 297 mm; the library rounds down to a thousandth of an inch (under 0.03 mm).
        Assert.InRange(options.PageSize!.WidthInThousandthsOfAnInch, 8267, 8268);
        Assert.InRange(options.PageSize.HeightInThousandthsOfAnInch, 11692, 11693);
        Assert.Equal(-100, options.Brightness);
        Assert.Equal(250, options.Contrast);
        Assert.False(options.BrightnessContrastAfterScan);
        Assert.False(options.ExcludeBlankPages);
    }

    [Fact]
    public void A_32_bit_driver_uses_the_32_bit_twain_manager_and_the_driver_window_is_passed_on()
    {
        var request = new EngineScanRequest { DeviceId = "twain:X", UseDriverUi = true, ParentWindow = new IntPtr(77) };
        var options = OptionsMapper.ForScan(request, new Naps2Device(Driver.Twain, "X", false));
        Assert.Equal(TwainDsm.New, options.TwainOptions.Dsm);
        Assert.True(options.UseNativeUI);
        Assert.Equal(new IntPtr(77), options.DialogParent);
    }

    // ---- errors ----

    public static TheoryData<Exception, ErrorCategory> KnownErrors() => new TheoryData<Exception, ErrorCategory>
    {
        { new DeviceFeederEmptyException(), ErrorCategory.NoPaper },
        { new DevicePaperJamException(), ErrorCategory.PaperJam },
        { new DeviceNotFoundException(), ErrorCategory.DeviceUnavailable },
        { new DeviceOfflineException(), ErrorCategory.DeviceUnavailable },
        { new DeviceBusyException(), ErrorCategory.DeviceBusy },
        { new DeviceCoverOpenException(), ErrorCategory.CoverOpen },
        { new DeviceWarmingUpException(), ErrorCategory.WarmingUp },
        { new DeviceCommunicationException(), ErrorCategory.Communication },
        { new NoFeederSupportException(), ErrorCategory.UnsupportedSetting },
        { new NoDuplexSupportException(), ErrorCategory.UnsupportedSetting },
        { new AlreadyHandledDriverException(), ErrorCategory.Unknown },
        { new DeviceException("TWAIN error: NoMedia"), ErrorCategory.NoPaper },
        { new DeviceException("TWAIN error: Interlock"), ErrorCategory.CoverOpen },
        { new DeviceException("TWAIN error: PaperDoubleFeed"), ErrorCategory.Unknown },
        { new DeviceException("TWAIN session open error: Failure"), ErrorCategory.Unknown },
        { new ScanDriverUnknownException(new InvalidOperationException("boom")), ErrorCategory.Unknown },
        { new InvalidOperationException("Could not start a worker process; see logs for details"), ErrorCategory.DriverFailure },
        { new OutOfMemoryException(), ErrorCategory.OutOfResources },
        { new FormatException("anything else"), ErrorCategory.Unknown },
    };

    [Theory]
    [MemberData(nameof(KnownErrors))]
    public void Library_errors_map_to_the_shared_categories(Exception error, ErrorCategory expected)
    {
        var failure = ErrorMapper.Map(error, Technology.Twain);
        Assert.Equal(expected, failure.Category);
        Assert.Same(error, failure.InnerException);
        Assert.False(string.IsNullOrWhiteSpace(failure.Message));
    }

    [Fact]
    public void An_unclassified_twain_code_is_kept_in_the_message()
    {
        var failure = ErrorMapper.Map(new DeviceException("TWAIN error: PaperDoubleFeed"), Technology.Twain);
        Assert.Contains("PaperDoubleFeed", failure.Message);
    }

    [Fact]
    public void A_driver_that_showed_its_own_message_is_noted()
    {
        var failure = ErrorMapper.Map(new AlreadyHandledDriverException(), Technology.Twain);
        Assert.Contains("showed its own message", failure.Message);
    }

    [Fact]
    public void A_failure_that_is_already_classified_is_left_alone()
    {
        var original = new ScanFailureException(ErrorCategory.PaperJam, "jam");
        Assert.Same(original, ErrorMapper.Map(original, Technology.Wia));
        Assert.Same(original, ErrorMapper.Map(new AggregateException(original), Technology.Wia));
    }
}
