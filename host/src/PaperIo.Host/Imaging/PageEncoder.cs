using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using PaperIo.Host.Engines;
using ColorMode = PaperIo.Host.Engines.ColorMode;

namespace PaperIo.Host.Imaging;

/// <summary>What a page really is, read from the image and not from the request.</summary>
internal sealed class PageInfo
{
    public int Width { get; set; }
    public int Height { get; set; }
    public double DpiX { get; set; }
    public double DpiY { get; set; }
    public ColorMode ColorMode { get; set; }
}

internal static class PageEncoder
{
    public static PageInfo Describe(Bitmap image) => new PageInfo
    {
        Width = image.Width,
        Height = image.Height,
        DpiX = image.HorizontalResolution,
        DpiY = image.VerticalResolution,
        ColorMode = ColorModeOf(image),
    };

    public static string Extension(ImageFormatKind format)
    {
        switch (format)
        {
            case ImageFormatKind.Png: return "png";
            case ImageFormatKind.Jpeg: return "jpg";
            case ImageFormatKind.Tiff: return "tif";
            default: return "bmp";
        }
    }

    /// <summary>Writes the image in the requested format. The stream must be seekable.</summary>
    public static void Encode(Bitmap image, ImageFormatKind format, int jpegQuality, Stream output)
    {
        switch (format)
        {
            case ImageFormatKind.Png:
                image.Save(output, ImageFormat.Png);
                break;
            case ImageFormatKind.Bmp:
                image.Save(output, ImageFormat.Bmp);
                break;
            case ImageFormatKind.Jpeg:
                using (var parameters = new EncoderParameters(1))
                {
                    parameters.Param[0] = new EncoderParameter(Encoder.Quality, (long) jpegQuality);
                    image.Save(output, Codec(ImageFormat.Jpeg), parameters);
                }
                break;
            case ImageFormatKind.Tiff:
                using (var parameters = new EncoderParameters(1))
                {
                    // Group 4 only encodes black and white; everything else uses lossless LZW.
                    var compression = image.PixelFormat == PixelFormat.Format1bppIndexed
                        ? EncoderValue.CompressionCCITT4
                        : EncoderValue.CompressionLZW;
                    parameters.Param[0] = new EncoderParameter(Encoder.Compression, (long) compression);
                    image.Save(output, Codec(ImageFormat.Tiff), parameters);
                }
                break;
            default:
                throw new ArgumentOutOfRangeException(nameof(format));
        }
    }

    private static ColorMode ColorModeOf(Bitmap image)
    {
        switch (image.PixelFormat)
        {
            case PixelFormat.Format1bppIndexed:
                return ColorMode.BlackAndWhite;
            case PixelFormat.Format16bppGrayScale:
                return ColorMode.Grayscale;
            case PixelFormat.Format4bppIndexed:
            case PixelFormat.Format8bppIndexed:
                return image.Palette.Entries.All(c => c.R == c.G && c.G == c.B)
                    ? ColorMode.Grayscale
                    : ColorMode.Color;
            default:
                return ColorMode.Color;
        }
    }

    private static ImageCodecInfo Codec(ImageFormat format) =>
        ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == format.Guid);
}
