using System;
using System.Collections.Generic;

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
        public List<DeviceInfo> Devices { get; } = new List<DeviceInfo>();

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
            result.Devices.Add(new DeviceInfo(WiaPrefix + device.Id, device.Name, Technology.Wia));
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
            result.Devices.Add(new DeviceInfo(TwainPrefix + driver.Id, driver.Name, Technology.Twain));
        }
    }
}
