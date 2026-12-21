namespace PaperIo.Host.Imaging;

internal enum Delivery
{
    /// <summary>Pages are written to the application's folder; the client gets paths.</summary>
    File,

    /// <summary>Pages are sent as bytes, read back from a temporary file.</summary>
    Memory,
}

public enum ImageFormatKind
{
    Png,
    Jpeg,
    Tiff,
    Bmp,
}

internal sealed class OutputSettings
{
    public const int DefaultJpegQuality = 90;
    public const string DefaultFileNamePrefix = "page";

    public Delivery Delivery { get; set; }

    /// <summary>Target folder. Required for <see cref="Delivery.File"/>.</summary>
    public string? Directory { get; set; }

    public string FileNamePrefix { get; set; } = DefaultFileNamePrefix;
    public ImageFormatKind Format { get; set; }
    public int JpegQuality { get; set; } = DefaultJpegQuality;
}
