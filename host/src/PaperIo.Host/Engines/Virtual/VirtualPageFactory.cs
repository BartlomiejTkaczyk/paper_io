using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace PaperIo.Host.Engines.Virtual;

/// <summary>Draws the pages a virtual scanner returns, in the pixel format a driver would use.</summary>
internal static class VirtualPageFactory
{
    public static ScannedPage Create(int pageNumber, PageSizeMm size, int dpi, ColorMode mode)
    {
        int width = Math.Max(1, (int) Math.Round(size.WidthMm / 25.4 * dpi));
        int height = Math.Max(1, (int) Math.Round(size.HeightMm / 25.4 * dpi));

        Bitmap result;
        using (var canvas = Draw(pageNumber, width, height, dpi))
        {
            result = mode == ColorMode.Color ? (Bitmap) canvas.Clone() : Convert(canvas, mode);
        }
        result.SetResolution(dpi, dpi);
        return new ScannedPage(result);
    }

    private static Bitmap Draw(int pageNumber, int width, int height, int dpi)
    {
        var canvas = new Bitmap(width, height, PixelFormat.Format24bppRgb);
        using (var g = Graphics.FromImage(canvas))
        {
            g.Clear(Color.White);
            float unit = Math.Max(1f, dpi / 10f);
            using (var pen = new Pen(Color.Black, Math.Max(1f, unit / 4)))
                g.DrawRectangle(pen, unit, unit, Math.Max(1, width - 2 * unit), Math.Max(1, height - 2 * unit));
            using (var red = new SolidBrush(Color.FromArgb(200, 30, 30)))
                g.FillRectangle(red, 2 * unit, 2 * unit, 4 * unit, 4 * unit);
            using (var gray = new SolidBrush(Color.FromArgb(150, 150, 150)))
                g.FillRectangle(gray, 7 * unit, 2 * unit, 4 * unit, 4 * unit);
            using (var font = new Font(FontFamily.GenericSansSerif, Math.Max(6f, unit * 3), GraphicsUnit.Pixel))
                g.DrawString("Page " + pageNumber, font, Brushes.Black, 2 * unit, 8 * unit);
        }
        return canvas;
    }

    private static Bitmap Convert(Bitmap source, ColorMode mode)
    {
        bool gray = mode == ColorMode.Grayscale;
        int width = source.Width, height = source.Height;
        var target = new Bitmap(width, height, gray ? PixelFormat.Format8bppIndexed : PixelFormat.Format1bppIndexed);
        if (gray)
        {
            var palette = target.Palette;
            for (int i = 0; i < 256; i++) palette.Entries[i] = Color.FromArgb(i, i, i);
            target.Palette = palette;
        }

        var area = new Rectangle(0, 0, width, height);
        var from = source.LockBits(area, ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
        var to = target.LockBits(area, ImageLockMode.WriteOnly, target.PixelFormat);
        try
        {
            var inRow = new byte[from.Stride];
            var outRow = new byte[to.Stride];
            for (int y = 0; y < height; y++)
            {
                Marshal.Copy(from.Scan0 + y * from.Stride, inRow, 0, inRow.Length);
                Array.Clear(outRow, 0, outRow.Length);
                for (int x = 0; x < width; x++)
                {
                    int luminance = (inRow[x * 3] * 114 + inRow[x * 3 + 1] * 587 + inRow[x * 3 + 2] * 299) / 1000;
                    if (gray) outRow[x] = (byte) luminance;
                    else if (luminance >= 128) outRow[x >> 3] |= (byte) (0x80 >> (x & 7)); // set bit = white
                }
                Marshal.Copy(outRow, 0, to.Scan0 + y * to.Stride, outRow.Length);
            }
        }
        finally
        {
            source.UnlockBits(from);
            target.UnlockBits(to);
        }
        return target;
    }
}
