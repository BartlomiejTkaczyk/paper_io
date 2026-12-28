namespace PaperIo.Host.Model;

internal enum ScannerTechnology
{
    Twain,
    Wia,
}

/// <summary>A scanner as seen through one technology.</summary>
internal sealed class ScannerDevice
{
    public ScannerDevice(string id, string name, ScannerTechnology technology)
    {
        Id = id;
        Name = name;
        Technology = technology;
    }

    public string Id { get; }
    public string Name { get; }
    public ScannerTechnology Technology { get; }
}
