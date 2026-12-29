using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using PaperIo.Host.Engines;
using PaperIo.Host.Engines.Virtual;
using PaperIo.Host.Imaging;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;
using Xunit;
using ColorMode = PaperIo.Host.Model.ColorMode;

namespace PaperIo.Host.Tests;

public sealed class ImagingTests : IDisposable
{
    private readonly TempDir _dir = new TempDir();

    public void Dispose() => _dir.Dispose();

    [Theory]
    [InlineData(ColorMode.Color)]
    [InlineData(ColorMode.Grayscale)]
    [InlineData(ColorMode.BlackAndWhite)]
    public void The_actual_parameters_come_from_the_image(ColorMode mode)
    {
        using var page = VirtualPageFactory.Create(1, new PageSize(210, 297), 150, mode);
        var info = PageEncoder.Describe(page.Image);
        Assert.Equal(1240, info.Width);
        Assert.Equal(1754, info.Height);
        Assert.Equal(150, info.DpiX);
        Assert.Equal(150, info.DpiY);
        Assert.Equal(mode, info.ColorMode);
    }

    [Fact]
    public void An_indexed_image_with_a_coloured_palette_counts_as_colour()
    {
        using var image = new Bitmap(4, 4, PixelFormat.Format8bppIndexed); // default palette has colours
        Assert.Equal(ColorMode.Color, PageEncoder.Describe(image).ColorMode);
    }

    public static TheoryData<ImageFormatKind, ColorMode> EveryFormatAndMode()
    {
        var data = new TheoryData<ImageFormatKind, ColorMode>();
        foreach (ImageFormatKind format in Enum.GetValues(typeof(ImageFormatKind)))
        foreach (ColorMode mode in Enum.GetValues(typeof(ColorMode)))
            data.Add(format, mode);
        return data;
    }

    [Theory]
    [MemberData(nameof(EveryFormatAndMode))]
    public void Every_format_encodes_every_colour_mode_keeping_size_and_resolution(ImageFormatKind format,
        ColorMode mode)
    {
        using var page = VirtualPageFactory.Create(3, new PageSize(100, 150), 200, mode);
        var stream = new MemoryStream();
        PageEncoder.Encode(page.Image, format, 90, stream);

        stream.Position = 0;
        using var decoded = Image.FromStream(stream);
        Assert.Equal(page.Image.Width, decoded.Width);
        Assert.Equal(page.Image.Height, decoded.Height);
        Assert.InRange(decoded.HorizontalResolution, 199.5, 200.5);
        Assert.InRange(decoded.VerticalResolution, 199.5, 200.5);
        Assert.Equal(ExpectedGuid(format), decoded.RawFormat.Guid);
    }

    [Theory]
    [InlineData(ImageFormatKind.Png)]
    [InlineData(ImageFormatKind.Tiff)]
    [InlineData(ImageFormatKind.Bmp)]
    public void Lossless_formats_keep_black_and_white_at_one_bit_per_pixel(ImageFormatKind format)
    {
        using var page = VirtualPageFactory.Create(1, new PageSize(100, 150), 200, ColorMode.BlackAndWhite);
        var stream = new MemoryStream();
        PageEncoder.Encode(page.Image, format, 90, stream);
        stream.Position = 0;
        using var decoded = (Bitmap) Image.FromStream(stream);
        Assert.Equal(PixelFormat.Format1bppIndexed, decoded.PixelFormat);
        Assert.Equal(page.Image.GetPixel(5, 5).ToArgb(), decoded.GetPixel(5, 5).ToArgb());
    }

    [Theory]
    [InlineData(ImageFormatKind.Png)]
    [InlineData(ImageFormatKind.Tiff)]
    [InlineData(ImageFormatKind.Bmp)]
    public void Lossless_formats_keep_every_pixel(ImageFormatKind format)
    {
        using var page = VirtualPageFactory.Create(1, new PageSize(60, 80), 100, ColorMode.Color);
        var stream = new MemoryStream();
        PageEncoder.Encode(page.Image, format, 90, stream);
        stream.Position = 0;
        using var decoded = (Bitmap) Image.FromStream(stream);
        for (int y = 0; y < decoded.Height; y += 7)
        for (int x = 0; x < decoded.Width; x += 7)
            Assert.Equal(page.Image.GetPixel(x, y).ToArgb(), decoded.GetPixel(x, y).ToArgb());
    }

    [Fact]
    public void Jpeg_quality_changes_the_size()
    {
        using var page = VirtualPageFactory.Create(1, new PageSize(210, 297), 100, ColorMode.Color);
        var low = new MemoryStream();
        var high = new MemoryStream();
        PageEncoder.Encode(page.Image, ImageFormatKind.Jpeg, 10, low);
        PageEncoder.Encode(page.Image, ImageFormatKind.Jpeg, 95, high);
        Assert.True(low.Length < high.Length);
    }

    // ---- greyscale kept in a 24-bit image ----

    [Fact]
    public void A_24_bit_image_with_only_grey_pixels_becomes_8_bit_greyscale_without_changing_a_pixel()
    {
        using var source = new Bitmap(37, 21, PixelFormat.Format24bppRgb); // odd width: rows are padded
        source.SetResolution(300, 300);
        for (int y = 0; y < source.Height; y++)
        for (int x = 0; x < source.Width; x++)
        {
            int v = (x * 7 + y * 13) % 256;
            source.SetPixel(x, y, Color.FromArgb(v, v, v));
        }

        using var gray = GrayscaleConverter.TryToGray8(source);
        Assert.NotNull(gray);
        Assert.Equal(PixelFormat.Format8bppIndexed, gray!.PixelFormat);
        Assert.Equal(300, gray.HorizontalResolution);
        Assert.Equal(ColorMode.Grayscale, PageEncoder.Describe(gray).ColorMode);
        for (int y = 0; y < source.Height; y++)
        for (int x = 0; x < source.Width; x++)
            Assert.Equal(source.GetPixel(x, y).ToArgb(), gray.GetPixel(x, y).ToArgb());
    }

    [Fact]
    public void An_image_with_any_coloured_pixel_is_left_alone()
    {
        using var source = new Bitmap(10, 10, PixelFormat.Format24bppRgb);
        using (var g = Graphics.FromImage(source)) g.Clear(Color.White);
        source.SetPixel(9, 9, Color.FromArgb(200, 201, 200));
        Assert.Null(GrayscaleConverter.TryToGray8(source));

        using var oneBit = new Bitmap(10, 10, PixelFormat.Format1bppIndexed);
        Assert.Null(GrayscaleConverter.TryToGray8(oneBit));
    }

    // ---- page store ----

    [Fact]
    public void Pages_are_written_into_the_given_folder_with_names_in_scan_order()
    {
        string folder = _dir.File("out");
        var store = Store(new OutputSettings
        {
            Directory = folder, FileNamePrefix = "ankieta", Format = ImageFormatKind.Tiff,
        });
        store.Prepare();
        var pages = Enumerable.Range(0, 12).Select(i => Save(store, i)).ToList();

        Assert.All(pages, p => Assert.Equal(folder, Path.GetDirectoryName(p.Path)));
        Assert.All(pages, p => Assert.StartsWith("ankieta-", Path.GetFileName(p.Path)));
        Assert.All(pages, p => Assert.EndsWith(".tif", p.Path));
        Assert.Equal(pages.Select(p => p.Path), pages.Select(p => p.Path).OrderBy(p => p, StringComparer.Ordinal));
        Assert.All(pages, p => Assert.True(new FileInfo(p.Path).Length > 0));
        Assert.Equal(12, Directory.GetFiles(folder).Length);
    }

    [Fact]
    public void An_existing_file_is_never_overwritten()
    {
        string folder = _dir.File("out");
        var started = new DateTime(2026, 12, 21, 10, 15, 0, 123, DateTimeKind.Utc);
        var output = new OutputSettings { Directory = folder, Format = ImageFormatKind.Png };
        var first = new PageStore(output, started, NullLog.Instance);
        var second = new PageStore(output, started, NullLog.Instance); // same instant, same names
        first.Prepare();

        var a = Save(first, 0);
        byte[] original = File.ReadAllBytes(a.Path);
        var b = Save(second, 0);

        Assert.NotEqual(a.Path, b.Path);
        Assert.Equal("page-20261221T101500123-0001.png", Path.GetFileName(a.Path));
        Assert.Equal(original, File.ReadAllBytes(a.Path));

        var discarded = Save(second, 1);
        Assert.True(File.Exists(discarded.Path));
        second.Discard(discarded);
        Assert.False(File.Exists(discarded.Path));
    }

    [Fact]
    public void Exhausted_collision_names_fail_without_deleting_existing_files()
    {
        string folder = _dir.File("full");
        Directory.CreateDirectory(folder);
        var started = new DateTime(2026, 12, 21, 10, 15, 0, 123, DateTimeKind.Utc);
        string prefix = "page-20261221T101500123-0001";
        for (int attempt = 1; attempt <= 100; attempt++)
        {
            string name = attempt == 1 ? prefix : prefix + "-" + attempt;
            File.WriteAllText(Path.Combine(folder, name + ".png"), "keep-" + attempt);
        }

        var output = new OutputSettings { Directory = folder, Format = ImageFormatKind.Png };
        var store = new PageStore(output, started, NullLog.Instance);
        Assert.Throws<ScanException>(() => Save(store, 0));
        Assert.Equal("keep-100", File.ReadAllText(Path.Combine(folder, prefix + "-100.png")));
    }

    [Fact]
    public void A_page_whose_folder_is_missing_is_a_scan_failure_and_creates_nothing()
    {
        string folder = _dir.File("missing");
        var store = Store(new OutputSettings { Directory = folder });
        // Prepare() was not called: the folder does not exist.
        Assert.Throws<ScanException>(() => Save(store, 0));
        Assert.False(Directory.Exists(folder));
    }

    [Fact]
    public void A_page_that_fails_after_its_file_was_created_is_a_scan_failure_and_leaves_no_partial_file()
    {
        string folder = _dir.File("out");
        var store = Store(new OutputSettings { Directory = folder, Format = ImageFormatKind.Tiff });
        store.Prepare();
        var first = Save(store, 0);
        byte[] original = File.ReadAllBytes(first.Path);

        // GDI+ cannot encode 16-bit greyscale. As TIFF it gives up only after the first bytes of the
        // file are written.
        using var page = new RawPage(new Bitmap(8, 8, PixelFormat.Format16bppGrayScale));
        var failure = Assert.Throws<ScanException>(() => store.Save(page, 1));

        Assert.Equal(ScanErrorCategory.Unknown, failure.Category);
        Assert.Equal(new[] { first.Path }, Directory.GetFiles(folder));
        Assert.Equal(original, File.ReadAllBytes(first.Path));
    }

    [Fact]
    public void Log_rotates_above_the_size_limit_and_flushes_buffered_lines_in_order()
    {
        string logPath = _dir.File("logs\\rotate.log");
        Directory.CreateDirectory(Path.GetDirectoryName(logPath)!);
        using (var big = new FileStream(logPath, FileMode.Create, FileAccess.Write))
        {
            var marker = System.Text.Encoding.UTF8.GetBytes("previous-session");
            big.Write(marker, 0, marker.Length);
            big.SetLength(5 * 1024 * 1024);
        }

        using (var log = new HostLog())
        {
            for (int i = 0; i < 550; i++) log.Info("buffered-" + i);
            Assert.True(log.Open(logPath));
            log.Info("after-open");
        }

        Assert.True(File.Exists(logPath + ".old"));
        Assert.StartsWith("previous-session", File.ReadAllText(logPath + ".old").Substring(0, 16));
        string fresh = File.ReadAllText(logPath);
        Assert.Contains("buffered-0", fresh);
        Assert.Contains("buffered-499", fresh);
        Assert.DoesNotContain("buffered-500", fresh);
        Assert.Contains("after-open", fresh);
    }

    private PageStore Store(OutputSettings output) =>
        new PageStore(output, DateTime.UtcNow, NullLog.Instance);

    private static StoredPage Save(PageStore store, int index)
    {
        using var page = VirtualPageFactory.Create(index + 1, new PageSize(50, 70), 100, ColorMode.Grayscale);
        return store.Save(page, index);
    }

    private static Guid ExpectedGuid(ImageFormatKind format)
    {
        switch (format)
        {
            case ImageFormatKind.Png: return ImageFormat.Png.Guid;
            case ImageFormatKind.Jpeg: return ImageFormat.Jpeg.Guid;
            case ImageFormatKind.Tiff: return ImageFormat.Tiff.Guid;
            default: return ImageFormat.Bmp.Guid;
        }
    }
}
