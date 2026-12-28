using System.Collections.Generic;
using PaperIo.Host.Imaging;
using PaperIo.Host.Model;

namespace PaperIo.Host.Protocol;

/// <summary>Two-way mapping between an enum and its name on the wire.</summary>
internal sealed class ProtocolEnumNames<T> where T : struct
{
    private readonly Dictionary<T, string> _names = new Dictionary<T, string>();
    private readonly Dictionary<string, T> _values = new Dictionary<string, T>();

    public ProtocolEnumNames<T> Add(T value, string name)
    {
        _names.Add(value, name);
        _values.Add(name, value);
        return this;
    }

    public string Name(T value) => _names[value];

    public bool TryParse(string? name, out T value)
    {
        value = default;
        return name != null && _values.TryGetValue(name, out value);
    }

    public IEnumerable<string> AllNames => _values.Keys;
}

/// <summary>Every enum value that appears in a message, with its wire name.</summary>
internal static class ProtocolNames
{
    public static readonly ProtocolEnumNames<ScannerTechnology> Technologies = new ProtocolEnumNames<ScannerTechnology>()
        .Add(ScannerTechnology.Twain, "twain")
        .Add(ScannerTechnology.Wia, "wia");

    public static readonly ProtocolEnumNames<PaperSource> PaperSources = new ProtocolEnumNames<PaperSource>()
        .Add(PaperSource.Flatbed, "flatbed")
        .Add(PaperSource.Feeder, "feeder")
        .Add(PaperSource.Duplex, "duplex");

    public static readonly ProtocolEnumNames<ColorMode> ColorModes = new ProtocolEnumNames<ColorMode>()
        .Add(ColorMode.Color, "color")
        .Add(ColorMode.Grayscale, "grayscale")
        .Add(ColorMode.BlackAndWhite, "blackAndWhite");

    public static readonly ProtocolEnumNames<UnsupportedResolutionPolicy> ResolutionPolicies =
        new ProtocolEnumNames<UnsupportedResolutionPolicy>()
            .Add(UnsupportedResolutionPolicy.Reject, "reject")
            .Add(UnsupportedResolutionPolicy.Nearest, "nearest");

    public static readonly ProtocolEnumNames<OversizedPagePolicy> PagePolicies = new ProtocolEnumNames<OversizedPagePolicy>()
        .Add(OversizedPagePolicy.Reject, "reject")
        .Add(OversizedPagePolicy.Clip, "clip");

    public static readonly ProtocolEnumNames<ImageFormatKind> Formats = new ProtocolEnumNames<ImageFormatKind>()
        .Add(ImageFormatKind.Png, "png")
        .Add(ImageFormatKind.Jpeg, "jpeg")
        .Add(ImageFormatKind.Tiff, "tiff")
        .Add(ImageFormatKind.Bmp, "bmp");

    public static readonly ProtocolEnumNames<ScanErrorCategory> Categories = new ProtocolEnumNames<ScanErrorCategory>()
        .Add(ScanErrorCategory.NoPaper, "noPaper")
        .Add(ScanErrorCategory.PaperJam, "paperJam")
        .Add(ScanErrorCategory.DeviceUnavailable, "deviceUnavailable")
        .Add(ScanErrorCategory.DeviceBusy, "deviceBusy")
        .Add(ScanErrorCategory.CoverOpen, "coverOpen")
        .Add(ScanErrorCategory.WarmingUp, "warmingUp")
        .Add(ScanErrorCategory.Communication, "communication")
        .Add(ScanErrorCategory.UnsupportedSetting, "unsupportedSetting")
        .Add(ScanErrorCategory.DriverFailure, "driverFailure")
        .Add(ScanErrorCategory.OutOfResources, "outOfResources")
        .Add(ScanErrorCategory.Cancelled, "cancelled")
        .Add(ScanErrorCategory.Unknown, "unknown");
}

internal static class Methods
{
    public const string Hello = "hello";
    public const string Ping = "ping";
    public const string ListDevices = "listDevices";
    public const string GetCapabilities = "getCapabilities";
    public const string StartScan = "startScan";
    public const string CancelScan = "cancelScan";
    public const string Shutdown = "shutdown";
}

internal static class EventNames
{
    public const string Page = "page";
    public const string Finished = "finished";
    public const string Error = "error";
}

/// <summary>Error categories that exist only at the protocol level, besides <see cref="ScanErrorCategory"/>.</summary>
internal static class ProtocolErrors
{
    /// <summary>The request is malformed, out of range or not allowed in the current state.</summary>
    public const string InvalidRequest = "invalidRequest";

    /// <summary>Client and helper speak different protocol versions.</summary>
    public const string VersionMismatch = "versionMismatch";
}
