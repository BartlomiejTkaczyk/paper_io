using System;
using System.Globalization;
using NAPS2.Scan.Exceptions;
using NAPS2.Wia;

namespace PaperIo.Host.Engines.Naps2;

/// <summary>
/// Classifies NAPS2.Sdk failures into the shared categories. The tables are in docs/twain.md and
/// docs/wia.md. Nothing is guessed: what the library does not name ends up as Unknown.
/// </summary>
internal static class ErrorMapper
{
    /// <summary>NAPS2.Sdk reports unclassified TWAIN condition codes as "TWAIN error: &lt;code&gt;".</summary>
    private const string TwainErrorPrefix = "TWAIN error: ";

    public static ScanFailureException Map(Exception error, Technology technology)
    {
        if (error is AggregateException aggregate && aggregate.InnerExceptions.Count == 1)
            return Map(aggregate.InnerExceptions[0], technology);
        if (error is ScanFailureException already) return already;

        switch (error)
        {
            case DeviceFeederEmptyException _:
                return Failure(ErrorCategory.NoPaper, "The feeder is empty.", error);
            case DevicePaperJamException _:
                return Failure(ErrorCategory.PaperJam, "Paper is jammed in the scanner.", error);
            case DeviceNotFoundException _:
                return Failure(ErrorCategory.DeviceUnavailable, "The scanner was not found.", error);
            case DeviceOfflineException _:
                return Failure(ErrorCategory.DeviceUnavailable, "The scanner is offline or disconnected.", error);
            case DeviceBusyException _:
                return Failure(ErrorCategory.DeviceBusy, "The scanner is in use by another program.", error);
            case DeviceCoverOpenException _:
                return Failure(ErrorCategory.CoverOpen, "The scanner cover is open.", error);
            case DeviceWarmingUpException _:
                return Failure(ErrorCategory.WarmingUp, "The scanner is warming up.", error);
            case DeviceCommunicationException _:
                return Failure(ErrorCategory.Communication, "The connection to the scanner was lost.", error);
            case NoFeederSupportException _:
                return Failure(ErrorCategory.UnsupportedSetting, "The scanner has no document feeder.", error);
            case NoDuplexSupportException _:
                return Failure(ErrorCategory.UnsupportedSetting, "The scanner cannot scan both sides.", error);
            case AlreadyHandledDriverException _:
                return Failure(ErrorCategory.Unknown,
                    "The driver reported an error and showed its own message to the user.", error);
            case DeviceException device:
                return MapDeviceMessage(device);
            case ScanDriverUnknownException unknown:
                return MapUnknown(unknown);
            case OutOfMemoryException _:
                return Failure(ErrorCategory.OutOfResources, "Out of memory while scanning.", error);
        }

        // A broken connection to the worker process that the library did not translate itself.
        if (error.GetType().FullName == "Grpc.Core.RpcException")
            return Failure(ErrorCategory.DriverFailure, "The driver process stopped responding: " + error.Message, error);
        if (error is InvalidOperationException && error.Message.IndexOf("worker", StringComparison.OrdinalIgnoreCase) >= 0)
            return Failure(ErrorCategory.DriverFailure, "The driver process could not be started: " + error.Message, error);

        return Failure(ErrorCategory.Unknown, technology + " error: " + error.GetType().Name + ": " + error.Message, error);
    }

    private static ScanFailureException MapDeviceMessage(DeviceException error)
    {
        string message = error.Message ?? "";
        if (message.StartsWith(TwainErrorPrefix, StringComparison.Ordinal))
        {
            string code = message.Substring(TwainErrorPrefix.Length).Trim();
            if (code == "NoMedia")
                return Failure(ErrorCategory.NoPaper, "The feeder is empty (TWAIN NoMedia).", error);
            if (code == "Interlock")
                return Failure(ErrorCategory.CoverOpen, "The scanner cover is open (TWAIN Interlock).", error);
            if (code == "MaxConnections")
                return Failure(ErrorCategory.DeviceBusy,
                    "The scanner is in use by another program (TWAIN MaxConnections).", error);
            if (code == "LowMemory")
                return Failure(ErrorCategory.OutOfResources,
                    "The scanner driver ran out of memory (TWAIN LowMemory).", error);
            return Failure(ErrorCategory.Unknown, "TWAIN error " + code + ".", error);
        }
        return Failure(ErrorCategory.Unknown, "Scanner error: " + message, error);
    }

    private static ScanFailureException MapUnknown(ScanDriverUnknownException error)
    {
        var inner = error.InnerException;
        if (inner == null)
        {
            // Without a cause this is how NAPS2.Sdk reports that its worker process went away.
            return Failure(ErrorCategory.DriverFailure,
                "The process running the scanner driver ended unexpectedly.", error);
        }
        if (inner is WiaException wia)
        {
            return Failure(ErrorCategory.Unknown, string.Format(CultureInfo.InvariantCulture,
                "WIA error 0x{0:X8}: {1}", wia.ErrorCode, wia.Message), error);
        }
        return Failure(ErrorCategory.Unknown, "Driver error: " + inner.GetType().Name + ": " + inner.Message, error);
    }

    private static ScanFailureException Failure(ErrorCategory category, string message, Exception cause) =>
        new ScanFailureException(category, message, cause);
}
