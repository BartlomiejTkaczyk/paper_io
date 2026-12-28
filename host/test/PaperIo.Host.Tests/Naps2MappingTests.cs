using System;
using System.Collections.Immutable;
using System.Linq;
using Grpc.Core;
using NAPS2.Images;
using NAPS2.Scan;
using NAPS2.Scan.Exceptions;
using NAPS2.Wia;
using PaperIo.Host.Engines;
using PaperIo.Host.Engines.Naps2;
using PaperIo.Host.Model;
using Xunit;
using PaperSource = PaperIo.Host.Model.PaperSource;
using PageSize = PaperIo.Host.Model.PageSize;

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
        Assert.Equal(ScannerTechnology.Wia, result.Devices.Last().Technology);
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

    // ---- listings ----

    [Fact]
    public void A_list_that_was_not_asked_for_is_not_a_success()
    {
        var failed32 = DeviceListing.Failed(new InvalidOperationException("32"));
        var failedWia = DeviceListing.Failed(new InvalidOperationException("wia"));
        var empty = DeviceListing.Of(new RawDevice[0]);

        // Without the 64-bit worker its list is not asked for; the two that were both failed.
        Assert.Same(failed32.Error, DeviceListing.ErrorIfAllFailed(failed32, null, failedWia));
        // One list answering, even with nothing in it, is enough.
        Assert.Null(DeviceListing.ErrorIfAllFailed(failed32, null, empty));
        Assert.Null(DeviceListing.ErrorIfAllFailed(failed32, empty, failedWia));
        Assert.Empty(failed32.Devices);
    }

    [Fact]
    public void A_twain_id_is_served_as_the_latest_listing_showed_it()
    {
        var both = new[] { new RawDevice("Both", "Both") };
        var catalog = new TwainDriverCatalog(preferTwain64: false);
        Assert.False(catalog.TryResolve("Both", out _));

        catalog.Update(DeviceListing.Of(both), DeviceListing.Of(both));
        Assert.Null(catalog.Error);
        Assert.True(catalog.TryResolve("Both", out bool is64Bit));
        Assert.False(is64Bit);

        // The 32-bit listing fails: the application now sees the driver through the 64-bit
        // list, so that is the one that must serve it.
        var failure = new InvalidOperationException("32-bit worker");
        catalog.Update(DeviceListing.Failed(failure), DeviceListing.Of(both));
        Assert.Same(failure, catalog.Error);
        Assert.True(catalog.TryResolve("Both", out is64Bit));
        Assert.True(is64Bit);

        // And back once the 32-bit drivers can be listed again.
        catalog.Update(DeviceListing.Of(both), DeviceListing.Of(both));
        Assert.Null(catalog.Error);
        Assert.True(catalog.TryResolve("Both", out is64Bit));
        Assert.False(is64Bit);
    }

    [Fact]
    public void A_driver_missing_from_an_incomplete_listing_is_not_taken_to_be_absent()
    {
        var failure = new InvalidOperationException("32-bit worker");
        var catalog = new TwainDriverCatalog(preferTwain64: false);

        // 64-bit drivers cannot be used and the 32-bit listing failed: nothing resolves, and
        // the failure is there to be reported instead of "no such driver".
        catalog.Update(DeviceListing.Failed(failure), null);
        Assert.False(catalog.TryResolve("Only32", out _));
        Assert.Same(failure, catalog.Error);

        catalog.Update(DeviceListing.Of(new[] { new RawDevice("Only32", "Only32") }), null);
        Assert.True(catalog.TryResolve("Only32", out bool is64Bit));
        Assert.False(is64Bit);
        Assert.Null(catalog.Error);
    }

    // ---- capabilities ----

    [Fact]
    public void Capabilities_are_translated_per_source()
    {
        var feeder = new PerSourceCaps
        {
            DpiCaps = new DpiCaps { Values = ImmutableList.Create(300, 100, 200, 200) },
            BitDepthCaps = new BitDepthCaps { SupportsColor = true, SupportsBlackAndWhite = true },
            PageSizeCaps = new PageSizeCaps { ScanArea = new NAPS2.Images.PageSize(8.5m, 14m, PageSizeUnit.Inch) },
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

        // Non-positive DPIs and dimensions reported by broken drivers are ignored.
        var bogusNumbers = CapsMapper.Map(new ScanCaps
        {
            FlatbedCaps = new PerSourceCaps
            {
                DpiCaps = new DpiCaps { Values = ImmutableList.Create(0, -100) },
                PageSizeCaps = new PageSizeCaps { ScanArea = new NAPS2.Images.PageSize(0m, 10m, PageSizeUnit.Inch) },
            },
        });
        Assert.Null(bogusNumbers.Flatbed!.Resolutions);
        Assert.Null(bogusNumbers.Flatbed.MaxScanArea);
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
            PageSize = new PageSize(210, 297),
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

    [Fact]
    public void A_setting_the_library_has_no_name_for_is_refused()
    {
        var device = new Naps2Device(Driver.Twain, "X", false);
        Assert.Throws<ArgumentOutOfRangeException>(() => OptionsMapper.ForScan(
            new EngineScanRequest { DeviceId = "twain:X", PaperSource = (PaperSource) 99 }, device));
        Assert.Throws<ArgumentOutOfRangeException>(() => OptionsMapper.ForScan(
            new EngineScanRequest { DeviceId = "twain:X", ColorMode = (ColorMode) 99 }, device));
    }

    // ---- errors ----

    public static TheoryData<Exception, ScanErrorCategory> KnownErrors() => new TheoryData<Exception, ScanErrorCategory>
    {
        { new DeviceFeederEmptyException(), ScanErrorCategory.NoPaper },
        { new DevicePaperJamException(), ScanErrorCategory.PaperJam },
        { new DeviceNotFoundException(), ScanErrorCategory.DeviceUnavailable },
        { new DeviceOfflineException(), ScanErrorCategory.DeviceUnavailable },
        { new DeviceBusyException(), ScanErrorCategory.DeviceBusy },
        { new DeviceCoverOpenException(), ScanErrorCategory.CoverOpen },
        { new DeviceWarmingUpException(), ScanErrorCategory.WarmingUp },
        { new DeviceCommunicationException(), ScanErrorCategory.Communication },
        { new NoFeederSupportException(), ScanErrorCategory.UnsupportedSetting },
        { new NoDuplexSupportException(), ScanErrorCategory.UnsupportedSetting },
        { new AlreadyHandledDriverException(), ScanErrorCategory.Unknown },
        { new DeviceException("TWAIN error: NoMedia"), ScanErrorCategory.NoPaper },
        { new DeviceException("TWAIN error: Interlock"), ScanErrorCategory.CoverOpen },
        { new DeviceException("TWAIN error: MaxConnections"), ScanErrorCategory.DeviceBusy },
        { new DeviceException("TWAIN error: LowMemory"), ScanErrorCategory.OutOfResources },
        { new DeviceException("TWAIN error: PaperDoubleFeed"), ScanErrorCategory.Unknown },
        { new DeviceException("TWAIN session open error: Failure"), ScanErrorCategory.Unknown },
        { new ScanDriverUnknownException(new InvalidOperationException("boom")), ScanErrorCategory.Unknown },
        { new ScanDriverUnknownException(new OutOfMemoryException()), ScanErrorCategory.OutOfResources },
        { new ScanDriverUnknownException(new WiaException(0x80210015u)), ScanErrorCategory.Unknown },
        { new AggregateException(new InvalidOperationException("one"), new InvalidOperationException("two")), ScanErrorCategory.Unknown },
        { new InvalidOperationException("Could not start a worker process; see logs for details"), ScanErrorCategory.DriverFailure },
        { new OutOfMemoryException(), ScanErrorCategory.OutOfResources },
        { new InvalidOperationException("unexpected worker setting"), ScanErrorCategory.Unknown },
        { new ScanDriverUnknownException("Other failure"), ScanErrorCategory.Unknown },
        { new ScanDriverUnknownException("The worker process crashed. Check the Windows event viewer."), ScanErrorCategory.DriverFailure },
        { new RpcException(new Status(StatusCode.Unavailable, "lost")), ScanErrorCategory.DriverFailure },
        { new RpcException(new Status(StatusCode.DeadlineExceeded, "slow")), ScanErrorCategory.DriverFailure },
        { new RpcException(new Status(StatusCode.ResourceExhausted, "full")), ScanErrorCategory.OutOfResources },
        { new RpcException(new Status(StatusCode.Cancelled, "stop")), ScanErrorCategory.DriverFailure },
        { new RpcException(new Status(StatusCode.InvalidArgument, "bad parameter")), ScanErrorCategory.Unknown },
        { new RpcException(new Status(StatusCode.DataLoss, "missing data")), ScanErrorCategory.Communication },
        // Only reached when this program did not ask for the cancellation.
        { new OperationCanceledException(), ScanErrorCategory.DriverFailure },
        { new System.Threading.Tasks.TaskCanceledException(), ScanErrorCategory.DriverFailure },
        { new FormatException("anything else"), ScanErrorCategory.Unknown },
    };

    [Theory]
    [MemberData(nameof(KnownErrors))]
    public void Library_errors_map_to_the_shared_categories(Exception error, ScanErrorCategory expected)
    {
        var failure = ErrorMapper.Map(error, ScannerTechnology.Twain);
        Assert.Equal(expected, failure.Category);
        Assert.Same(error, failure.InnerException);
        Assert.False(string.IsNullOrWhiteSpace(failure.Message));
    }

    [Fact]
    public void An_unclassified_twain_code_is_kept_in_the_message()
    {
        var failure = ErrorMapper.Map(new DeviceException("TWAIN error: PaperDoubleFeed"), ScannerTechnology.Twain);
        Assert.Contains("PaperDoubleFeed", failure.Message);
    }

    [Fact]
    public void A_driver_that_showed_its_own_message_is_noted()
    {
        var failure = ErrorMapper.Map(new AlreadyHandledDriverException(), ScannerTechnology.Twain);
        Assert.Contains("showed its own message", failure.Message);
    }

    [Fact]
    public void A_failure_that_is_already_classified_is_left_alone()
    {
        var original = new ScanException(ScanErrorCategory.PaperJam, "jam");
        Assert.Same(original, ErrorMapper.Map(original, ScannerTechnology.Wia));
        Assert.Same(original, ErrorMapper.Map(new AggregateException(original), ScannerTechnology.Wia));
    }

    [Fact]
    public void A_wrapped_wia_error_formats_its_hex_code()
    {
        var failure = ErrorMapper.Map(new ScanDriverUnknownException(new WiaException(0x80210015u)), ScannerTechnology.Wia);
        Assert.Contains("0x80210015", failure.Message);
    }
}
