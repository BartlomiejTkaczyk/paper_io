using System;
using System.Globalization;
using Grpc.Core;
using NAPS2.Scan.Exceptions;
using NAPS2.Wia;
using PaperIo.Host.Model;

namespace PaperIo.Host.Engines.Naps2;

/// <summary>
/// Classifies NAPS2.Sdk failures into the shared categories. The tables are in docs/twain.md and
/// docs/wia.md. Nothing is guessed: what the library does not name ends up as Unknown.
/// </summary>
internal static class ErrorMapper
{
    /// <summary>NAPS2.Sdk reports unclassified TWAIN condition codes as "TWAIN error: &lt;code&gt;".</summary>
    private const string TwainErrorPrefix = "TWAIN error: ";

    public static ScanException Map(Exception error, ScannerTechnology technology)
    {
        if (error is AggregateException aggregate && aggregate.InnerExceptions.Count == 1)
            return Map(aggregate.InnerExceptions[0], technology);
        if (error is ScanException already) return already;

        switch (error)
        {
            case DeviceFeederEmptyException _:
                return Failure(ScanErrorCategory.NoPaper, "The feeder is empty.", error);
            case DevicePaperJamException _:
                return Failure(ScanErrorCategory.PaperJam, "Paper is jammed in the scanner.", error);
            case DeviceNotFoundException _:
                return Failure(ScanErrorCategory.DeviceUnavailable, "The scanner was not found.", error);
            case DeviceOfflineException _:
                return Failure(ScanErrorCategory.DeviceUnavailable, "The scanner is offline or disconnected.", error);
            case DeviceBusyException _:
                return Failure(ScanErrorCategory.DeviceBusy, "The scanner is in use by another program.", error);
            case DeviceCoverOpenException _:
                return Failure(ScanErrorCategory.CoverOpen, "The scanner cover is open.", error);
            case DeviceWarmingUpException _:
                return Failure(ScanErrorCategory.WarmingUp, "The scanner is warming up.", error);
            case DeviceCommunicationException _:
                return Failure(ScanErrorCategory.Communication, "The connection to the scanner was lost.", error);
            case NoFeederSupportException _:
                return Failure(ScanErrorCategory.UnsupportedSetting, "The scanner has no document feeder.", error);
            case NoDuplexSupportException _:
                return Failure(ScanErrorCategory.UnsupportedSetting, "The scanner cannot scan both sides.", error);
            case AlreadyHandledDriverException _:
                return Failure(ScanErrorCategory.Unknown,
                    "The driver reported an error and showed its own message to the user.", error);
            case DeviceException device:
                return MapDeviceMessage(device);
            case ScanDriverUnknownException unknown:
                return MapUnknown(unknown);
            case OutOfMemoryException _:
                return Failure(ScanErrorCategory.OutOfResources, "Out of memory while scanning.", error);
            case OperationCanceledException _:
                // A cancellation this host asked for is reported before an error gets here. One
                // that nobody asked for means the library or a worker gave the call up.
                return Failure(ScanErrorCategory.DriverFailure,
                    "The driver call was cancelled, but not by this program.", error);
        }

        if (error is RpcException rpc)
        {
            // A cancellation this host asked for is reported before an error gets here. A call
            // that was cancelled anyway was ended by the worker side, which is not the user's cancel.
            var category = rpc.StatusCode switch
            {
                StatusCode.Unavailable or StatusCode.DeadlineExceeded or StatusCode.Cancelled =>
                    ScanErrorCategory.DriverFailure,
                StatusCode.ResourceExhausted => ScanErrorCategory.OutOfResources,
                StatusCode.DataLoss => ScanErrorCategory.Communication,
                _ => ScanErrorCategory.Unknown,
            };
            return Failure(category, $"Worker RPC {rpc.StatusCode}: {rpc.Status.Detail}", rpc);
        }
        if (error is InvalidOperationException &&
            error.Message.StartsWith("Could not start a worker process", StringComparison.Ordinal))
            return Failure(ScanErrorCategory.DriverFailure, error.Message, error);

        return Failure(ScanErrorCategory.Unknown, technology + " error: " + error.GetType().Name + ": " + error.Message, error);
    }

    private static ScanException MapDeviceMessage(DeviceException error)
    {
        string message = error.Message ?? "";
        if (message.StartsWith(TwainErrorPrefix, StringComparison.Ordinal))
        {
            string code = message.Substring(TwainErrorPrefix.Length).Trim();
            if (code == "NoMedia")
                return Failure(ScanErrorCategory.NoPaper, "The feeder is empty (TWAIN NoMedia).", error);
            if (code == "Interlock")
                return Failure(ScanErrorCategory.CoverOpen, "The scanner cover is open (TWAIN Interlock).", error);
            if (code == "MaxConnections")
                return Failure(ScanErrorCategory.DeviceBusy,
                    "The scanner is in use by another program (TWAIN MaxConnections).", error);
            if (code == "LowMemory")
                return Failure(ScanErrorCategory.OutOfResources,
                    "The scanner driver ran out of memory (TWAIN LowMemory).", error);
            return Failure(ScanErrorCategory.Unknown, "TWAIN error " + code + ".", error);
        }
        return Failure(ScanErrorCategory.Unknown, "Scanner error: " + message, error);
    }

    private static ScanException MapUnknown(ScanDriverUnknownException error)
    {
        var inner = error.InnerException;
        if (inner == null)
        {
            // The Windows worker adapter converts Unavailable into this particular SDK message.
            if (error.Message == "The worker process crashed. Check the Windows event viewer." ||
                error.Message == "The worker process crashed.")
                return Failure(ScanErrorCategory.DriverFailure, error.Message, error);
            return Failure(ScanErrorCategory.Unknown, "Driver error: " + error.Message, error);
        }
        // The library wraps whatever a driver call threw, running out of memory included.
        if (inner is OutOfMemoryException)
            return Failure(ScanErrorCategory.OutOfResources, "Out of memory in the scanner driver.", error);
        if (inner is WiaException wia)
        {
            return Failure(ScanErrorCategory.Unknown, string.Format(CultureInfo.InvariantCulture,
                "WIA error 0x{0:X8}: {1}", wia.ErrorCode, wia.Message), error);
        }
        return Failure(ScanErrorCategory.Unknown, "Driver error: " + inner.GetType().Name + ": " + inner.Message, error);
    }

    private static ScanException Failure(ScanErrorCategory category, string message, Exception cause) =>
        new ScanException(category, message, cause);
}
