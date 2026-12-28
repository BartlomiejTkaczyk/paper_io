namespace PaperIo.Host.Model;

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

internal enum UnsupportedResolutionPolicy
{
    Reject,
    Nearest,
}

internal enum OversizedPagePolicy
{
    Reject,
    Clip,
}

/// <summary>Scan settings chosen by the application. See docs/architecture.md, "Ustawienia skanu".</summary>
internal sealed class ScanSettings
{
    public PaperSource PaperSource { get; set; }
    public int Resolution { get; set; }
    public ColorMode ColorMode { get; set; }
    public PageSize PageSize { get; set; } = new PageSize(210, 297);
    public int Brightness { get; set; }
    public int Contrast { get; set; }
    public UnsupportedResolutionPolicy UnsupportedResolution { get; set; }
    public OversizedPagePolicy OversizedPage { get; set; }

    public ScanSettings Clone() => (ScanSettings) MemberwiseClone();
}
