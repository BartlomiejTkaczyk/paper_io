using System;
using System.Collections.Generic;
using PaperIo.Host.Model;

namespace PaperIo.Host.Engines.Naps2;

/// <summary>A TWAIN driver or WIA device as NAPS2.Sdk lists it.</summary>
internal sealed class RawDevice
{
    public RawDevice(string id, string name)
    {
        Id = id;
        Name = name;
    }

    public string Id { get; }
    public string Name { get; }
}

/// <summary>
/// The outcome of asking NAPS2.Sdk for one of its lists. A list that was not asked for at all is
/// a null reference, never an instance: it is neither a success nor a failure.
/// </summary>
internal sealed class DeviceListing
{
    private static readonly IReadOnlyList<RawDevice> None = new RawDevice[0];

    private DeviceListing(IReadOnlyList<RawDevice> devices, Exception? error)
    {
        Devices = devices;
        Error = error;
    }

    /// <summary>Empty when the listing failed.</summary>
    public IReadOnlyList<RawDevice> Devices { get; }

    public Exception? Error { get; }

    public static DeviceListing Of(IReadOnlyList<RawDevice> devices) => new DeviceListing(devices, null);

    public static DeviceListing Failed(Exception error) => new DeviceListing(None, error);

    /// <summary>
    /// The first failure when every list that was asked for failed, otherwise null. One list
    /// failing must not hide the scanners of the others.
    /// </summary>
    public static Exception? ErrorIfAllFailed(params DeviceListing?[] listings)
    {
        Exception? first = null;
        foreach (var listing in listings)
        {
            if (listing == null) continue;
            if (listing.Error == null) return null;
            first ??= listing.Error;
        }
        return first;
    }
}

/// <summary>
/// Which driver serves a TWAIN id. Always follows the latest listing of each architecture, so it
/// agrees with the device list the application saw last: an architecture whose listing failed
/// serves nothing until it is listed again.
/// </summary>
internal sealed class TwainDriverCatalog
{
    private readonly bool _preferTwain64;
    private Dictionary<string, bool>? _is64Bit;

    public TwainDriverCatalog(bool preferTwain64)
    {
        _preferTwain64 = preferTwain64;
    }

    /// <summary>Why the latest listing is incomplete, or null when every architecture answered.</summary>
    public Exception? Error { get; private set; }

    public IReadOnlyList<ScannerDevice> Update(DeviceListing? twain32, DeviceListing? twain64, DeviceListing? wia = null)
    {
        var merged = DeviceListBuilder.Build(twain32?.Devices ?? Array.Empty<RawDevice>(),
            twain64?.Devices ?? Array.Empty<RawDevice>(), wia?.Devices ?? Array.Empty<RawDevice>(), _preferTwain64);
        _is64Bit = merged.TwainIs64Bit;
        Error = twain32?.Error ?? twain64?.Error;
        return merged.Devices;
    }

    public bool TryResolve(string name, out bool is64Bit)
    {
        is64Bit = false;
        return _is64Bit != null && _is64Bit.TryGetValue(name, out is64Bit);
    }
}

/// <summary>
/// Merges the three lists NAPS2.Sdk gives into the one list the application sees.
/// See docs/twain.md, "Lista urządzeń".
/// </summary>
internal static class DeviceListBuilder
{
    public const string TwainPrefix = "twain:";
    public const string WiaPrefix = "wia:";

    /// <summary>Entries Windows adds to the TWAIN list for scanners that are really WIA devices.</summary>
    private const string WiaBridgePrefix = "WIA-";

    public sealed class Result
    {
        public List<ScannerDevice> Devices { get; } = new List<ScannerDevice>();

        /// <summary>TWAIN driver name to "is it the 64-bit driver".</summary>
        public Dictionary<string, bool> TwainIs64Bit { get; } = new Dictionary<string, bool>(StringComparer.Ordinal);
    }

    public static Result Build(IEnumerable<RawDevice> twain32, IEnumerable<RawDevice> twain64,
        IEnumerable<RawDevice> wia, bool preferTwain64 = false)
    {
        var result = new Result();
        // The 32-bit driver wins when both exist; both run in a worker process, and the 32-bit
        // worker is the path NAPS2.Sdk itself exercises most. The order of the list stays the same
        // either way: 32-bit drivers first.
        var chosen64 = new HashSet<string>(StringComparer.Ordinal);
        if (preferTwain64)
            foreach (var driver in twain64) chosen64.Add(driver.Id);
        AddTwain(result, twain32, false, chosen64);
        AddTwain(result, twain64, true, chosen64);
        foreach (var device in wia)
            result.Devices.Add(new ScannerDevice(WiaPrefix + device.Id, device.Name, ScannerTechnology.Wia));
        return result;
    }

    private static void AddTwain(Result result, IEnumerable<RawDevice> drivers, bool is64Bit,
        HashSet<string> chosen64)
    {
        foreach (var driver in drivers)
        {
            if (driver.Id.StartsWith(WiaBridgePrefix, StringComparison.Ordinal)) continue;
            if (result.TwainIs64Bit.ContainsKey(driver.Id)) continue;
            result.TwainIs64Bit.Add(driver.Id, is64Bit || chosen64.Contains(driver.Id));
            result.Devices.Add(new ScannerDevice(TwainPrefix + driver.Id, driver.Name, ScannerTechnology.Twain));
        }
    }
}
