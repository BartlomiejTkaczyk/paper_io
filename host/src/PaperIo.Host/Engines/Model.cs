using System;
using System.Collections.Generic;

namespace PaperIo.Host.Engines;

internal enum Technology
{
    Twain,
    Wia,
}

public enum PaperSource
{
    Flatbed,
    Feeder,
    Duplex,
}

public enum ColorMode
{
    Color,
    Grayscale,
    BlackAndWhite,
}

/// <summary>A scanner as seen through one technology.</summary>
internal sealed class DeviceInfo
{
    public DeviceInfo(string id, string name, Technology technology)
    {
        Id = id;
        Name = name;
        Technology = technology;
    }

    public string Id { get; }
    public string Name { get; }
    public Technology Technology { get; }
}

/// <summary>A size in millimetres: a page format or a maximum scan area.</summary>
internal sealed class PageSizeMm
{
    public PageSizeMm(double widthMm, double heightMm)
    {
        WidthMm = widthMm;
        HeightMm = heightMm;
    }

    public double WidthMm { get; }
    public double HeightMm { get; }

    public override string ToString() =>
        FormattableString.Invariant($"{WidthMm:0.##} x {HeightMm:0.##} mm");
}

/// <summary>
/// What one paper source supports. A null member means the scanner did not report it, which is
/// different from "supports nothing".
/// </summary>
internal sealed class SourceCaps
{
    public IReadOnlyList<int>? Resolutions { get; set; }
    public IReadOnlyList<ColorMode>? ColorModes { get; set; }
    public PageSizeMm? MaxScanArea { get; set; }
}

/// <summary>What a device supports. Null members are unknown.</summary>
internal sealed class DeviceCaps
{
    public string? Manufacturer { get; set; }
    public string? Model { get; set; }
    public string? SerialNumber { get; set; }
    public IReadOnlyList<PaperSource>? PaperSources { get; set; }
    public SourceCaps? Flatbed { get; set; }
    public SourceCaps? Feeder { get; set; }
    public SourceCaps? Duplex { get; set; }

    /// <summary>Capabilities of a source. Duplex falls back to the feeder's.</summary>
    public SourceCaps? For(PaperSource source)
    {
        switch (source)
        {
            case PaperSource.Flatbed: return Flatbed;
            case PaperSource.Feeder: return Feeder;
            default: return Duplex ?? Feeder;
        }
    }
}
