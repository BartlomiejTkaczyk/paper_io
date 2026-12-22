using System;
using System.Globalization;
using System.IO;
using System.Linq;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;

namespace PaperIo.Host.Scanning;

/// <summary>The request itself is wrong, whatever the scanner supports.</summary>
internal sealed class InvalidSettingsException : Exception
{
    public InvalidSettingsException(string message) : base(message)
    {
    }
}

/// <summary>
/// Rules that hold for every technology: value ranges, and what happens when the scanner does not
/// support a setting. See docs/architecture.md, "Ustawienia skanu".
/// </summary>
internal static class SettingsValidator
{
    public const int MinAdjustment = -1000;
    public const int MaxAdjustment = 1000;
    public const int MaxResolution = 9600;
    public const double MaxPageSideMm = 5000;

    /// <summary>
    /// A scan area reported by a scanner can be marginally smaller than the standard format it
    /// covers, so a page may exceed the area by this fraction and still fit.
    /// </summary>
    public const double AreaTolerance = 0.01;

    /// <summary>Checks everything that does not depend on the device.</summary>
    public static void CheckRequest(ScanSettings? settings, OutputSettings output, bool useDriverUi)
    {
        if (!useDriverUi)
        {
            if (settings == null) throw new InvalidSettingsException("Scan settings are required.");
            if (settings.Resolution < 1 || settings.Resolution > MaxResolution)
                throw new InvalidSettingsException($"Resolution must be between 1 and {MaxResolution} DPI.");
            CheckSide(settings.PageSize.WidthMm, "width");
            CheckSide(settings.PageSize.HeightMm, "height");
            CheckAdjustment(settings.Brightness, "Brightness");
            CheckAdjustment(settings.Contrast, "Contrast");
        }

        if (output.JpegQuality < 1 || output.JpegQuality > 100)
            throw new InvalidSettingsException("JPEG quality must be between 1 and 100.");
        if (output.Delivery == Delivery.File)
        {
            if (string.IsNullOrWhiteSpace(output.Directory))
                throw new InvalidSettingsException("File delivery needs an output directory.");
            if (!IsAbsolutePath(output.Directory!))
                throw new InvalidSettingsException("The output directory must be an absolute path.");
            if (string.IsNullOrEmpty(output.FileNamePrefix) ||
                output.FileNamePrefix.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
                throw new InvalidSettingsException("The file name prefix is empty or has characters not allowed in file names.");
        }
    }

    /// <summary>
    /// Compares the settings with what the device reported and returns the settings to scan with.
    /// Only reported capabilities are checked: an unknown one never blocks the scan.
    /// </summary>
    /// <exception cref="ScanFailureException">Category UnsupportedSetting.</exception>
    public static ScanSettings Resolve(ScanSettings requested, DeviceCaps caps)
    {
        var result = requested.Clone();

        if (caps.PaperSources != null && !caps.PaperSources.Contains(requested.PaperSource))
            throw Unsupported($"The scanner has no paper source '{requested.PaperSource}'.");

        var source = caps.For(requested.PaperSource);
        if (source == null) return result;

        if (source.ColorModes != null && source.ColorModes.Count > 0 &&
            !source.ColorModes.Contains(requested.ColorMode))
            throw Unsupported($"The scanner does not support colour mode '{requested.ColorMode}'.");

        if (source.Resolutions != null && source.Resolutions.Count > 0 &&
            !source.Resolutions.Contains(requested.Resolution))
        {
            if (requested.UnsupportedResolution == UnsupportedResolutionPolicy.Reject)
            {
                throw Unsupported(string.Format(CultureInfo.InvariantCulture,
                    "The scanner does not support {0} DPI. Supported: {1}.", requested.Resolution,
                    string.Join(", ", source.Resolutions)));
            }
            result.Resolution = Nearest(source.Resolutions, requested.Resolution);
        }

        if (source.MaxScanArea != null)
            result.PageSize = FitPage(requested.PageSize, source.MaxScanArea, requested.OversizedPage);

        return result;
    }

    private static PageSizeMm FitPage(PageSizeMm page, PageSizeMm area, OversizedPagePolicy policy)
    {
        bool fits = page.WidthMm <= area.WidthMm * (1 + AreaTolerance) &&
                    page.HeightMm <= area.HeightMm * (1 + AreaTolerance);
        if (!fits && policy == OversizedPagePolicy.Reject)
            throw Unsupported($"Page size {page} is larger than the scan area {area}.");

        // Also applies within the tolerance: the driver never gets a frame larger than its area.
        if (page.WidthMm <= area.WidthMm && page.HeightMm <= area.HeightMm) return page;
        return new PageSizeMm(Math.Min(page.WidthMm, area.WidthMm), Math.Min(page.HeightMm, area.HeightMm));
    }

    /// <summary>The closest supported value; the lower one when two are equally close.</summary>
    private static int Nearest(System.Collections.Generic.IReadOnlyList<int> values, int wanted) =>
        values.OrderBy(v => Math.Abs(v - wanted)).ThenBy(v => v).First();

    private static void CheckSide(double mm, string side)
    {
        if (!(mm > 0) || mm > MaxPageSideMm)
            throw new InvalidSettingsException($"Page {side} must be greater than 0 and at most {MaxPageSideMm} mm.");
    }

    private static void CheckAdjustment(int value, string name)
    {
        if (value < MinAdjustment || value > MaxAdjustment)
            throw new InvalidSettingsException($"{name} must be between {MinAdjustment} and {MaxAdjustment}.");
    }

    private static bool IsAbsolutePath(string path)
    {
        try
        {
            string? root = Path.GetPathRoot(path);
            return root != null && Path.GetFullPath(path).Length > 0 &&
                   (root.Length == 3 && char.IsLetter(root[0]) && root[1] == ':' && root[2] == '\\' ||
                    root.StartsWith(@"\\", StringComparison.Ordinal));
        }
        catch (Exception)
        {
            return false;
        }
    }

    private static ScanFailureException Unsupported(string message) =>
        new ScanFailureException(ErrorCategory.UnsupportedSetting, message);
}
