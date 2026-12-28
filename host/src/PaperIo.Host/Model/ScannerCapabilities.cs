using System.Collections.Generic;

namespace PaperIo.Host.Model;

/// <summary>What a device supports. Null members are unknown.</summary>
internal sealed class ScannerCapabilities
{
    public string? Manufacturer { get; set; }
    public string? Model { get; set; }
    public string? SerialNumber { get; set; }
    public IReadOnlyList<PaperSource>? PaperSources { get; set; }
    public SourceCapabilities? Flatbed { get; set; }
    public SourceCapabilities? Feeder { get; set; }
    public SourceCapabilities? Duplex { get; set; }

    /// <summary>Capabilities of a source. Duplex falls back to the feeder's.</summary>
    public SourceCapabilities? For(PaperSource source)
    {
        switch (source)
        {
            case PaperSource.Flatbed: return Flatbed;
            case PaperSource.Feeder: return Feeder;
            default: return Duplex ?? Feeder;
        }
    }
}

/// <summary>
/// What one paper source supports. A null member means the scanner did not report it, which is
/// different from "supports nothing".
/// </summary>
internal sealed class SourceCapabilities
{
    public IReadOnlyList<int>? Resolutions { get; set; }
    public IReadOnlyList<ColorMode>? ColorModes { get; set; }
    public PageSize? MaxScanArea { get; set; }
}
