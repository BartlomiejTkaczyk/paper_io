using System;
using System.Collections.Generic;
using System.Linq;
using NAPS2.Scan;
using PaperIo.Host.Model;
using PaperSource = PaperIo.Host.Model.PaperSource;

namespace PaperIo.Host.Engines.Naps2;

/// <summary>Translates NAPS2.Sdk capabilities into the shared model, keeping "unknown" as null.</summary>
internal static class CapsMapper
{
    public static ScannerCapabilities Map(ScanCaps caps)
    {
        var result = new ScannerCapabilities
        {
            Manufacturer = Clean(caps.MetadataCaps?.Manufacturer),
            Model = Clean(caps.MetadataCaps?.Model),
            SerialNumber = Clean(caps.MetadataCaps?.SerialNumber),
            Flatbed = Map(caps.FlatbedCaps),
            Feeder = Map(caps.FeederCaps),
            Duplex = Map(caps.DuplexCaps),
        };

        var sources = caps.PaperSourceCaps;
        if (sources != null)
        {
            var list = new List<PaperSource>();
            if (sources.SupportsFlatbed) list.Add(PaperSource.Flatbed);
            if (sources.SupportsFeeder) list.Add(PaperSource.Feeder);
            if (sources.SupportsDuplex) list.Add(PaperSource.Duplex);
            // A device with no source at all is a driver that did not answer, not a useless scanner.
            if (list.Count > 0) result.PaperSources = list;
        }
        return result;
    }

    private static SourceCapabilities? Map(PerSourceCaps? caps)
    {
        if (caps == null) return null;
        var result = new SourceCapabilities();

        var dpi = caps.DpiCaps?.Values;
        if (dpi != null && dpi.Count > 0) result.Resolutions = dpi.Where(v => v > 0).Distinct().OrderBy(v => v).ToList();
        if (result.Resolutions != null && result.Resolutions.Count == 0) result.Resolutions = null;

        var depth = caps.BitDepthCaps;
        if (depth != null)
        {
            var modes = new List<ColorMode>();
            if (depth.SupportsColor) modes.Add(ColorMode.Color);
            if (depth.SupportsGrayscale) modes.Add(ColorMode.Grayscale);
            if (depth.SupportsBlackAndWhite) modes.Add(ColorMode.BlackAndWhite);
            if (modes.Count > 0) result.ColorModes = modes;
        }

        var area = caps.PageSizeCaps?.ScanArea;
        if (area != null && area.WidthInInches > 0 && area.HeightInInches > 0)
        {
            result.MaxScanArea = new PageSize(
                Math.Round((double) area.WidthInInches * 25.4, 2),
                Math.Round((double) area.HeightInInches * 25.4, 2));
        }
        return result;
    }

    private static string? Clean(string? text) => string.IsNullOrWhiteSpace(text) ? null : text!.Trim();
}
