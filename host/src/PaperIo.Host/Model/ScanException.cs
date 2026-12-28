using System;

namespace PaperIo.Host.Model;

/// <summary>Error categories shared by every technology. See docs/architecture.md.</summary>
public enum ScanErrorCategory
{
    NoPaper,
    PaperJam,
    DeviceUnavailable,
    DeviceBusy,
    CoverOpen,
    WarmingUp,
    Communication,
    UnsupportedSetting,
    DriverFailure,
    OutOfResources,
    Cancelled,
    Unknown,
}

/// <summary>A scanner operation failed for a reason the application can act on.</summary>
internal sealed class ScanException : Exception
{
    public ScanException(ScanErrorCategory category, string message, Exception? inner = null)
        : base(message, inner)
    {
        Category = category;
    }

    public ScanErrorCategory Category { get; }
}
