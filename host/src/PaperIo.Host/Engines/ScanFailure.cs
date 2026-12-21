using System;

namespace PaperIo.Host.Engines;

/// <summary>Error categories shared by every technology. See docs/architecture.md.</summary>
public enum ErrorCategory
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
internal sealed class ScanFailureException : Exception
{
    public ScanFailureException(ErrorCategory category, string message, Exception? inner = null)
        : base(message, inner)
    {
        Category = category;
    }

    public ErrorCategory Category { get; }
}
