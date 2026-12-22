using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace PaperIo.Host.Imaging;

/// <summary>
/// Turns a 24-bit image that holds only shades of grey into a real 8-bit greyscale image.
/// The scanning library keeps greyscale scans in 24-bit bitmaps; without this step such a page
/// would be reported as colour and take three times the space in uncompressed formats.
/// </summary>
internal static class GrayscaleConverter
{
    /// <summary>
    /// Returns an 8-bit greyscale copy with the same pixels and resolution, or null when the image
    /// is not 24-bit or has at least one coloured pixel. Nothing is lost: only images whose every
    /// pixel is already grey are converted.
    /// </summary>
    public static Bitmap? TryToGray8(Bitmap source)
    {
        if (source.PixelFormat != PixelFormat.Format24bppRgb) return null;

        int width = source.Width, height = source.Height;
        var target = new Bitmap(width, height, PixelFormat.Format8bppIndexed);
        bool converted = false;
        try
        {
            SetGrayPalette(target);
            target.SetResolution(source.HorizontalResolution, source.VerticalResolution);

            var area = new Rectangle(0, 0, width, height);
            var from = source.LockBits(area, ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
            try
            {
                var to = target.LockBits(area, ImageLockMode.WriteOnly, PixelFormat.Format8bppIndexed);
                try
                {
                    converted = CopyIfGray(from, to, width, height);
                }
                finally
                {
                    target.UnlockBits(to);
                }
            }
            finally
            {
                source.UnlockBits(from);
            }
            return converted ? target : null;
        }
        finally
        {
            if (!converted) target.Dispose();
        }
    }

    internal static void SetGrayPalette(Bitmap target)
    {
        var palette = target.Palette;
        for (int i = 0; i < 256; i++) palette.Entries[i] = Color.FromArgb(i, i, i);
        target.Palette = palette;
    }

    private static bool CopyIfGray(BitmapData from, BitmapData to, int width, int height)
    {
        var inRow = new byte[Math.Abs(from.Stride)];
        var outRow = new byte[Math.Abs(to.Stride)];
        long fromStart = from.Scan0.ToInt64(), toStart = to.Scan0.ToInt64();
        for (int y = 0; y < height; y++)
        {
            Marshal.Copy(new IntPtr(fromStart + (long) y * from.Stride), inRow, 0, inRow.Length);
            for (int x = 0, i = 0; x < width; x++, i += 3)
            {
                byte value = inRow[i];
                if (inRow[i + 1] != value || inRow[i + 2] != value) return false;
                outRow[x] = value;
            }
            Marshal.Copy(outRow, 0, new IntPtr(toStart + (long) y * to.Stride), outRow.Length);
        }
        return true;
    }
}
