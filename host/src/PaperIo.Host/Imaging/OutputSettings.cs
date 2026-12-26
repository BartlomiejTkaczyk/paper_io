namespace PaperIo.Host.Imaging;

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

    /// <summary>The folder the pages are written to. An absolute path.</summary>
    public string Directory { get; set; } = "";

    public string FileNamePrefix { get; set; } = DefaultFileNamePrefix;
    public ImageFormatKind Format { get; set; }
    public int JpegQuality { get; set; } = DefaultJpegQuality;
}
