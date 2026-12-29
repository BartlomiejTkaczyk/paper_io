using System.Collections.Generic;

namespace PaperIo.Host.Model;

/// <summary>What a device supports. Null members are unknown.</summary>
internal sealed class ScannerInfo
{
    public string? Manufacturer { get; set; }
    public string? Model { get; set; }
    public string? SerialNumber { get; set; }
    public IReadOnlyList<ScanMethod>? Methods { get; set; }
    public ScanCapabilities? Flatbed { get; set; }
    public ScanCapabilities? Feeder { get; set; }
    public ScanCapabilities? Duplex { get; set; }

    /// <summary>Capabilities of a scan method. Duplex falls back to the feeder's.</summary>
    public ScanCapabilities? For(ScanMethod method)
    {
        switch (method)
        {
            case ScanMethod.Flatbed: return Flatbed;
            case ScanMethod.Feeder: return Feeder;
            default: return Duplex ?? Feeder;
        }
    }
}

/// <summary>
/// What one scan method supports. A null member means the scanner did not report it, which is
/// different from "supports nothing".
/// </summary>
internal sealed class ScanCapabilities
{
    public IReadOnlyList<int>? Resolutions { get; set; }
    public IReadOnlyList<ColorMode>? ColorModes { get; set; }
    public PageSize? MaxScanArea { get; set; }
}
