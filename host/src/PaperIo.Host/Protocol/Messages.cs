using System;
using System.Collections.Generic;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;
using PaperIo.Host.Scanning;

namespace PaperIo.Host.Protocol;

// ---- requests ----

internal abstract class RequestParams
{
    public abstract string Method { get; }
}

internal sealed class HelloParams : RequestParams
{
    public override string Method => Methods.Hello;
    public int ProtocolVersion { get; set; }
    public string? LogFile { get; set; }
    public string? TempDir { get; set; }
    public int? IdleTimeoutSeconds { get; set; }
    public int? ParentProcessId { get; set; }
}

internal sealed class PingParams : RequestParams
{
    public override string Method => Methods.Ping;
}

internal sealed class ListDevicesParams : RequestParams
{
    public override string Method => Methods.ListDevices;
}

internal sealed class GetCapabilitiesParams : RequestParams
{
    public override string Method => Methods.GetCapabilities;
    public string DeviceId { get; set; } = "";
}

internal sealed class StartScanParams : RequestParams
{
    public override string Method => Methods.StartScan;
    public string DeviceId { get; set; } = "";
    public bool UseDriverUi { get; set; }
    public long? ParentWindow { get; set; }

    /// <summary>Required unless <see cref="UseDriverUi"/> is set.</summary>
    public ScanSettings? Settings { get; set; }

    public OutputSettings Output { get; set; } = new OutputSettings();
}

internal sealed class CancelScanParams : RequestParams
{
    public override string Method => Methods.CancelScan;
    public int ScanId { get; set; }
}

internal sealed class ShutdownParams : RequestParams
{
    public override string Method => Methods.Shutdown;
}

internal sealed class Request
{
    public Request(int id, RequestParams parameters)
    {
        Id = id;
        Params = parameters;
    }

    public int Id { get; }
    public RequestParams Params { get; }
}

// ---- responses ----

internal abstract class ResultBody
{
}

internal sealed class EmptyResult : ResultBody
{
}

internal sealed class HelloResult : ResultBody
{
    public int ProtocolVersion { get; set; }
    public string HostVersion { get; set; } = "";
}

internal sealed class ListDevicesResult : ResultBody
{
    public IReadOnlyList<DeviceInfo> Devices { get; set; } = Array.Empty<DeviceInfo>();
}

internal sealed class CapabilitiesResult : ResultBody
{
    public DeviceCaps Caps { get; set; } = new DeviceCaps();
}

internal sealed class StartScanResult : ResultBody
{
    public int ScanId { get; set; }
}

internal sealed class ErrorInfo
{
    public ErrorInfo(string category, string message)
    {
        Category = category;
        Message = message;
    }

    /// <summary>A name from <see cref="Names.Categories"/> or <see cref="ProtocolErrors"/>.</summary>
    public string Category { get; }

    public string Message { get; }
}

internal sealed class Response
{
    private Response(int? id, ResultBody? result, ErrorInfo? error)
    {
        Id = id;
        Result = result;
        Error = error;
    }

    /// <summary>Null only when the request id could not be read.</summary>
    public int? Id { get; }

    public ResultBody? Result { get; }
    public ErrorInfo? Error { get; }

    public static Response Ok(int id, ResultBody result) => new Response(id, result, null);

    public static Response Fail(int? id, ErrorInfo error) => new Response(id, null, error);
}

// ---- events ----

internal abstract class EventMessage
{
    public abstract string Name { get; }
    public int ScanId { get; set; }
}

internal sealed class PageEvent : EventMessage
{
    public override string Name => EventNames.Page;

    /// <summary>Zero-based position in scan order.</summary>
    public int Index { get; set; }

    public int Width { get; set; }
    public int Height { get; set; }
    public double DpiX { get; set; }
    public double DpiY { get; set; }
    public ColorMode ColorMode { get; set; }
    public ImageFormatKind Format { get; set; }

    /// <summary>Set for file delivery.</summary>
    public string? Path { get; set; }

    /// <summary>Set for memory delivery: size of the binary frame that follows.</summary>
    public long? ByteLength { get; set; }
}

internal sealed class ProgressEvent : EventMessage
{
    public override string Name => EventNames.Progress;
    public int PageIndex { get; set; }
    public double Fraction { get; set; }
}

internal sealed class FinishedEvent : EventMessage
{
    public override string Name => EventNames.Finished;
    public int PageCount { get; set; }
}

internal sealed class ErrorEvent : EventMessage
{
    public override string Name => EventNames.Error;
    public ErrorCategory Category { get; set; }
    public string Message { get; set; } = "";

    /// <summary>Pages delivered before the error. They stay valid.</summary>
    public int PageCount { get; set; }
}
