using System;
using System.Collections.Generic;
using System.IO;
using Newtonsoft.Json.Linq;
using PaperIo.Host.Model;
using PaperIo.Host.Protocol;

namespace PaperIo.Host.Engines.Virtual;

internal sealed class VirtualFailure
{
    public VirtualFailure(ScanErrorCategory category, string message)
    {
        Category = category;
        Message = message;
    }

    public ScanErrorCategory Category { get; }
    public string Message { get; }

    public ScanException ToException() => new ScanException(Category, Message);
}

/// <summary>How a virtual scanner behaves during a scan. "After N pages" counts delivered pages.</summary>
internal sealed class VirtualScanBehavior
{
    /// <summary>Sheets in the feeder. The flatbed always gives one page; duplex gives two per sheet.</summary>
    public int Sheets { get; set; } = 3;

    /// <summary>Pages produced when the driver window is requested. Defaults to <see cref="Sheets"/>.</summary>
    public int? DriverUiPages { get; set; }

    public int PageDelayMs { get; set; }

    public int? FailAfterPages { get; set; }
    public VirtualFailure? Failure { get; set; }

    /// <summary>Ends the helper process abruptly, like a crashing driver.</summary>
    public int? CrashAfterPages { get; set; }

    /// <summary>Stops responding, like a hanging driver.</summary>
    public int? HangAfterPages { get; set; }

    /// <summary>A hanging driver that does not react to cancellation either.</summary>
    public bool IgnoreCancel { get; set; }

    /// <summary>Simulates a driver that silently ignores the requested resolution.</summary>
    public int? ActualResolution { get; set; }

    /// <summary>Simulates a driver that silently ignores the requested colour mode.</summary>
    public ColorMode? ActualColorMode { get; set; }
}

internal sealed class VirtualDevice
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public ScannerTechnology Technology { get; set; }

    /// <summary>All members null when the scenario gives no capabilities: everything is unknown.</summary>
    public ScannerCapabilities Caps { get; set; } = new ScannerCapabilities();

    public VirtualFailure? CapabilitiesFailure { get; set; }
    public VirtualScanBehavior Scan { get; set; } = new VirtualScanBehavior();
}

/// <summary>The set of virtual scanners and their scripted behaviour. See host/README.md.</summary>
internal sealed class VirtualScenario
{
    public List<VirtualDevice> Devices { get; } = new List<VirtualDevice>();
    public VirtualFailure? ListFailure { get; set; }

    /// <summary>How long listing takes, like a slow driver.</summary>
    public int ListDelayMs { get; set; }

    public static VirtualScenario Load(string path) => Parse(File.ReadAllText(path));

    public static VirtualScenario Parse(string json)
    {
        var root = JObject.Parse(json);
        var scenario = new VirtualScenario
        {
            ListFailure = ReadFailure(root["listFailure"]),
            ListDelayMs = (int?) root["listDelayMs"] ?? 0,
        };
        foreach (var token in root["devices"] as JArray ?? new JArray())
        {
            var d = (JObject) token;
            var device = new VirtualDevice
            {
                Id = Required(d, "id"),
                Name = (string?) d["name"] ?? Required(d, "id"),
                Technology = Name((string?) d["technology"] ?? "twain", ProtocolNames.Technologies, "technology"),
                CapabilitiesFailure = ReadFailure(d["capabilitiesFailure"]),
            };
            if (d["capabilities"] is JObject caps) device.Caps = MessageCodec.ReadCaps(caps);
            if (d["scan"] is JObject scan) device.Scan = ReadBehavior(scan);
            scenario.Devices.Add(device);
        }
        return scenario;
    }

    /// <summary>Scanners available when no scenario file is given, e.g. in the example app.</summary>
    public static VirtualScenario BuiltIn()
    {
        var scenario = new VirtualScenario();
        scenario.Devices.Add(new VirtualDevice
        {
            Id = "virtual-duplex",
            Name = "Virtual duplex scanner",
            Technology = ScannerTechnology.Twain,
            Caps = FullCaps(),
        });
        scenario.Devices.Add(new VirtualDevice
        {
            Id = "virtual-empty-feeder",
            Name = "Virtual scanner with an empty feeder",
            Technology = ScannerTechnology.Wia,
            Caps = FullCaps(),
            Scan = new VirtualScanBehavior { Sheets = 0 },
        });
        scenario.Devices.Add(new VirtualDevice
        {
            Id = "virtual-paper-jam",
            Name = "Virtual scanner that jams on the third page",
            Technology = ScannerTechnology.Twain,
            Caps = FullCaps(),
            Scan = new VirtualScanBehavior
            {
                Sheets = 5,
                FailAfterPages = 2,
                Failure = new VirtualFailure(ScanErrorCategory.PaperJam, "Simulated paper jam."),
            },
        });
        return scenario;
    }

    private static ScannerCapabilities FullCaps()
    {
        SourceCapabilities Source(double heightMm) => new SourceCapabilities
        {
            Resolutions = new[] { 100, 150, 200, 300, 600 },
            ColorModes = new[] { ColorMode.Color, ColorMode.Grayscale, ColorMode.BlackAndWhite },
            MaxScanArea = new PageSize(215.9, heightMm),
        };
        return new ScannerCapabilities
        {
            Manufacturer = "paper_io",
            Model = "Virtual scanner",
            SerialNumber = "VIRTUAL-0001",
            PaperSources = new[] { PaperSource.Flatbed, PaperSource.Feeder, PaperSource.Duplex },
            Flatbed = Source(297),
            Feeder = Source(355.6),
        };
    }

    private static VirtualScanBehavior ReadBehavior(JObject o)
    {
        var b = new VirtualScanBehavior
        {
            Sheets = (int?) o["sheets"] ?? 3,
            DriverUiPages = (int?) o["driverUiPages"],
            PageDelayMs = (int?) o["pageDelayMs"] ?? 0,
            FailAfterPages = (int?) o["failAfterPages"],
            Failure = ReadFailure(o["failure"]),
            CrashAfterPages = (int?) o["crashAfterPages"],
            HangAfterPages = (int?) o["hangAfterPages"],
            IgnoreCancel = (bool?) o["ignoreCancel"] ?? false,
            ActualResolution = (int?) o["actualResolution"],
        };
        var mode = (string?) o["actualColorMode"];
        if (mode != null) b.ActualColorMode = Name(mode, ProtocolNames.ColorModes, "actualColorMode");
        if (b.Failure != null && b.FailAfterPages == null) b.FailAfterPages = 0;
        return b;
    }

    private static VirtualFailure? ReadFailure(JToken? token)
    {
        if (!(token is JObject o)) return null;
        return new VirtualFailure(
            Name(Required(o, "category"), ProtocolNames.Categories, "category"),
            (string?) o["message"] ?? "Simulated failure.");
    }

    private static string Required(JObject o, string name) =>
        (string?) o[name] ?? throw new FormatException($"Virtual scenario: missing '{name}'.");

    private static T Name<T>(string text, ProtocolEnumNames<T> map, string field) where T : struct =>
        map.TryParse(text, out var value)
            ? value
            : throw new FormatException($"Virtual scenario: unknown {field} '{text}'.");
}
