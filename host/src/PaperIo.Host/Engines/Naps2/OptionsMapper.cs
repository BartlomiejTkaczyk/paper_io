using System;
using NAPS2.Images;
using NAPS2.Scan;
using PaperIo.Host.Model;
using PaperSource = PaperIo.Host.Model.PaperSource;

namespace PaperIo.Host.Engines.Naps2;

/// <summary>A device id resolved to what NAPS2.Sdk needs to address it.</summary>
internal sealed class Naps2Device
{
    public Naps2Device(Driver driver, string id, bool twain64Bit)
    {
        Driver = driver;
        Id = id;
        Twain64Bit = twain64Bit;
    }

    public Driver Driver { get; }
    public string Id { get; }
    public bool Twain64Bit { get; }

    public ScannerTechnology Technology => Driver == Driver.Twain ? ScannerTechnology.Twain : ScannerTechnology.Wia;
}

/// <summary>Builds NAPS2.Sdk scan options. Every setting is passed explicitly; see docs/twain.md and docs/wia.md.</summary>
internal static class OptionsMapper
{
    /// <summary>Options that only address the device, for listing and capabilities.</summary>
    public static ScanOptions ForDevice(Naps2Device device)
    {
        var options = new ScanOptions
        {
            Driver = device.Driver,
            Device = new ScanDevice(device.Driver, device.Id, device.Id),
        };
        options.TwainOptions.Dsm = device.Twain64Bit ? TwainDsm.NewX64 : TwainDsm.New;
        return options;
    }

    public static ScanOptions ForScan(EngineScanRequest request, Naps2Device device)
    {
        var options = ForDevice(device);
        // Never let the library drop or alter pages on its own.
        options.ExcludeBlankPages = false;
        options.MaxQuality = true;
        options.TwainOptions.ShowProgress = false;
        options.DialogParent = request.ParentWindow;

        if (request.UseDriverUi)
        {
            options.UseNativeUI = true;
            return options;
        }

        options.UseNativeUI = false;
        options.PaperSource = Map(request.PaperSource);
        options.Dpi = request.Resolution;
        options.BitDepth = Map(request.ColorMode);
        options.PageSize = new NAPS2.Images.PageSize((decimal) Math.Round(request.PageSize.WidthMm, 2),
            (decimal) Math.Round(request.PageSize.HeightMm, 2), PageSizeUnit.Millimetre);
        // Applied by the driver while scanning, also when zero, so driver defaults never decide.
        options.Brightness = request.Brightness;
        options.Contrast = request.Contrast;
        options.BrightnessContrastAfterScan = false;
        return options;
    }

    private static NAPS2.Scan.PaperSource Map(PaperSource source)
    {
        switch (source)
        {
            case PaperSource.Flatbed: return NAPS2.Scan.PaperSource.Flatbed;
            case PaperSource.Feeder: return NAPS2.Scan.PaperSource.Feeder;
            case PaperSource.Duplex: return NAPS2.Scan.PaperSource.Duplex;
            default: throw new ArgumentOutOfRangeException(nameof(source), source, "Unknown paper source.");
        }
    }

    private static BitDepth Map(ColorMode mode)
    {
        switch (mode)
        {
            case ColorMode.Color: return BitDepth.Color;
            case ColorMode.Grayscale: return BitDepth.Grayscale;
            case ColorMode.BlackAndWhite: return BitDepth.BlackAndWhite;
            default: throw new ArgumentOutOfRangeException(nameof(mode), mode, "Unknown colour mode.");
        }
    }
}
