using System.Collections.Generic;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;
using PaperIo.Host.Scanning;

namespace PaperIo.Host.Protocol;

/// <summary>Two-way mapping between an enum and its name on the wire.</summary>
internal sealed class NameMap<T> where T : struct
{
    private readonly Dictionary<T, string> _names = new Dictionary<T, string>();
    private readonly Dictionary<string, T> _values = new Dictionary<string, T>();

    public NameMap<T> Add(T value, string name)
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
internal static class Names
{
    public static readonly NameMap<Technology> Technologies = new NameMap<Technology>()
        .Add(Technology.Twain, "twain")
        .Add(Technology.Wia, "wia");

    public static readonly NameMap<PaperSource> PaperSources = new NameMap<PaperSource>()
        .Add(PaperSource.Flatbed, "flatbed")
        .Add(PaperSource.Feeder, "feeder")
        .Add(PaperSource.Duplex, "duplex");

    public static readonly NameMap<ColorMode> ColorModes = new NameMap<ColorMode>()
        .Add(ColorMode.Color, "color")
        .Add(ColorMode.Grayscale, "grayscale")
        .Add(ColorMode.BlackAndWhite, "blackAndWhite");

    public static readonly NameMap<UnsupportedResolutionPolicy> ResolutionPolicies =
        new NameMap<UnsupportedResolutionPolicy>()
            .Add(UnsupportedResolutionPolicy.Reject, "reject")
            .Add(UnsupportedResolutionPolicy.Nearest, "nearest");

    public static readonly NameMap<OversizedPagePolicy> PagePolicies = new NameMap<OversizedPagePolicy>()
        .Add(OversizedPagePolicy.Reject, "reject")
        .Add(OversizedPagePolicy.Clip, "clip");

    public static readonly NameMap<Delivery> Deliveries = new NameMap<Delivery>()
        .Add(Delivery.File, "file")
        .Add(Delivery.Memory, "memory");

    public static readonly NameMap<ImageFormatKind> Formats = new NameMap<ImageFormatKind>()
        .Add(ImageFormatKind.Png, "png")
        .Add(ImageFormatKind.Jpeg, "jpeg")
        .Add(ImageFormatKind.Tiff, "tiff")
        .Add(ImageFormatKind.Bmp, "bmp");

    public static readonly NameMap<ErrorCategory> Categories = new NameMap<ErrorCategory>()
        .Add(ErrorCategory.NoPaper, "noPaper")
        .Add(ErrorCategory.PaperJam, "paperJam")
        .Add(ErrorCategory.DeviceUnavailable, "deviceUnavailable")
        .Add(ErrorCategory.DeviceBusy, "deviceBusy")
        .Add(ErrorCategory.CoverOpen, "coverOpen")
        .Add(ErrorCategory.WarmingUp, "warmingUp")
        .Add(ErrorCategory.Communication, "communication")
        .Add(ErrorCategory.UnsupportedSetting, "unsupportedSetting")
        .Add(ErrorCategory.DriverFailure, "driverFailure")
        .Add(ErrorCategory.OutOfResources, "outOfResources")
        .Add(ErrorCategory.Cancelled, "cancelled")
        .Add(ErrorCategory.Unknown, "unknown");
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
    public const string Progress = "progress";
    public const string Finished = "finished";
    public const string Error = "error";
}

/// <summary>Error categories that exist only at the protocol level, besides <see cref="ErrorCategory"/>.</summary>
internal static class ProtocolErrors
{
    /// <summary>The request is malformed, out of range or not allowed in the current state.</summary>
    public const string InvalidRequest = "invalidRequest";

    /// <summary>Client and helper speak different protocol versions.</summary>
    public const string VersionMismatch = "versionMismatch";
}
