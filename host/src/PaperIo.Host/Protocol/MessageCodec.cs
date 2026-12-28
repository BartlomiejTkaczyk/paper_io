using System;
using System.Linq;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using PaperIo.Host.Imaging;
using PaperIo.Host.Model;

namespace PaperIo.Host.Protocol;

/// <summary>A message is not valid JSON or does not match docs/protocol.md.</summary>
internal sealed class InvalidMessageException : Exception
{
    public InvalidMessageException(string message, int? requestId = null) : base(message)
    {
        RequestId = requestId;
    }

    /// <summary>Id of the offending request, when it could be read.</summary>
    public int? RequestId { get; }
}

/// <summary>
/// The helper's half of the messages of docs/protocol.md: it reads requests and writes responses
/// and events. The client's half is message_codec.dart. The tests play the client with
/// ClientSideCodec.cs.
/// </summary>
internal static class MessageCodec
{
    // ---- requests ----

    public static Request ParseRequest(string json)
    {
        var o = JsonFields.Parse(json);
        int? id = null;
        try
        {
            id = JsonFields.Int(o, "id");
            string method = JsonFields.String(o, "method");
            var p = JsonFields.OptionalObject(o, "params") ?? new JObject();
            return new Request(id.Value, ReadParams(method, p));
        }
        catch (InvalidMessageException e) when (e.RequestId == null && id != null)
        {
            throw new InvalidMessageException(e.Message, id);
        }
    }

    private static RequestParams ReadParams(string method, JObject p)
    {
        switch (method)
        {
            case Methods.Hello:
                return new HelloParams
                {
                    ProtocolVersion = JsonFields.Int(p, "protocolVersion"),
                    LogFile = JsonFields.OptionalString(p, "logFile"),
                    IdleTimeoutSeconds = JsonFields.OptionalInt(p, "idleTimeoutSeconds"),
                    ParentProcessId = JsonFields.OptionalInt(p, "parentProcessId"),
                };
            case Methods.Ping:
                return new PingParams();
            case Methods.ListDevices:
                return new ListDevicesParams();
            case Methods.GetCapabilities:
                return new GetCapabilitiesParams { DeviceId = JsonFields.String(p, "deviceId") };
            case Methods.StartScan:
            {
                var s = new StartScanParams
                {
                    DeviceId = JsonFields.String(p, "deviceId"),
                    UseDriverUi = JsonFields.OptionalBool(p, "useDriverUi") ?? false,
                    ParentWindow = JsonFields.OptionalLong(p, "parentWindow"),
                    Output = ReadOutput(JsonFields.Object(p, "output")),
                };
                var settings = JsonFields.OptionalObject(p, "settings");
                if (settings != null) s.Settings = ReadSettings(settings);
                else if (!s.UseDriverUi) throw new InvalidMessageException("Missing field 'settings'.");
                return s;
            }
            case Methods.CancelScan:
                return new CancelScanParams { ScanId = JsonFields.Int(p, "scanId") };
            case Methods.Shutdown:
                return new ShutdownParams();
            default:
                throw new InvalidMessageException($"Unknown method '{method}'.");
        }
    }

    private static ScanSettings ReadSettings(JObject o) => new ScanSettings
    {
        PaperSource = JsonFields.Enum(o, "paperSource", ProtocolNames.PaperSources),
        Resolution = JsonFields.Int(o, "resolution"),
        ColorMode = JsonFields.Enum(o, "colorMode", ProtocolNames.ColorModes),
        PageSize = ReadSize(JsonFields.Object(o, "pageSize")),
        Brightness = JsonFields.OptionalInt(o, "brightness") ?? 0,
        Contrast = JsonFields.OptionalInt(o, "contrast") ?? 0,
        UnsupportedResolution = JsonFields.OptionalEnum(o, "unsupportedResolution", ProtocolNames.ResolutionPolicies)
                                ?? UnsupportedResolutionPolicy.Reject,
        OversizedPage = JsonFields.OptionalEnum(o, "oversizedPage", ProtocolNames.PagePolicies)
                        ?? OversizedPagePolicy.Reject,
    };

    private static OutputSettings ReadOutput(JObject o) => new OutputSettings
    {
        Directory = JsonFields.String(o, "directory"),
        FileNamePrefix = JsonFields.OptionalString(o, "fileNamePrefix") ?? OutputSettings.DefaultFileNamePrefix,
        Format = JsonFields.Enum(o, "format", ProtocolNames.Formats),
        JpegQuality = JsonFields.OptionalInt(o, "jpegQuality") ?? OutputSettings.DefaultJpegQuality,
    };

    private static PageSize ReadSize(JObject o) =>
        new PageSize(JsonFields.Double(o, "widthMm"), JsonFields.Double(o, "heightMm"));

    // ---- responses ----

    public static string Serialize(Response response)
    {
        var o = new JObject { ["id"] = response.Id };
        if (response.Error != null)
        {
            o["error"] = new JObject
            {
                ["category"] = response.Error.Category,
                ["message"] = response.Error.Message,
            };
        }
        else
        {
            o["result"] = WriteResult(response.Result ?? new EmptyResult());
        }
        return ToText(o);
    }

    private static JObject WriteResult(ResultBody result)
    {
        switch (result)
        {
            case HelloResult h:
                return new JObject { ["protocolVersion"] = h.ProtocolVersion, ["hostVersion"] = h.HostVersion };
            case ListDevicesResult l:
                return new JObject
                {
                    ["devices"] = new JArray(l.Devices.Select(d => (object) new JObject
                    {
                        ["id"] = d.Id,
                        ["name"] = d.Name,
                        ["technology"] = ProtocolNames.Technologies.Name(d.Technology),
                    })),
                };
            case CapabilitiesResult c:
                return WriteCaps(c.Caps);
            case StartScanResult s:
                return new JObject { ["scanId"] = s.ScanId };
            default:
                return new JObject();
        }
    }

    private static JObject WriteCaps(ScannerCapabilities c) => new JObject
    {
        ["manufacturer"] = c.Manufacturer,
        ["model"] = c.Model,
        ["serialNumber"] = c.SerialNumber,
        ["paperSources"] = c.PaperSources == null
            ? null
            : new JArray(c.PaperSources.Select(s => (object) ProtocolNames.PaperSources.Name(s))),
        ["flatbed"] = WriteSourceCaps(c.Flatbed),
        ["feeder"] = WriteSourceCaps(c.Feeder),
        ["duplex"] = WriteSourceCaps(c.Duplex),
    };

    private static JToken? WriteSourceCaps(SourceCapabilities? c)
    {
        if (c == null) return null;
        return new JObject
        {
            ["resolutions"] = c.Resolutions == null ? null : new JArray(c.Resolutions.Cast<object>()),
            ["colorModes"] = c.ColorModes == null
                ? null
                : new JArray(c.ColorModes.Select(m => (object) ProtocolNames.ColorModes.Name(m))),
            ["maxScanArea"] = c.MaxScanArea == null ? null : WriteSize(c.MaxScanArea),
        };
    }

    private static JObject WriteSize(PageSize s) => new JObject
    {
        ["widthMm"] = Round(s.WidthMm),
        ["heightMm"] = Round(s.HeightMm),
    };

    /// <summary>
    /// The capabilities of a device as a response carries them. The helper reads them from the
    /// scenario of its virtual scanners.
    /// </summary>
    internal static ScannerCapabilities ReadCaps(JObject o) => new ScannerCapabilities
    {
        Manufacturer = JsonFields.OptionalString(o, "manufacturer"),
        Model = JsonFields.OptionalString(o, "model"),
        SerialNumber = JsonFields.OptionalString(o, "serialNumber"),
        PaperSources = JsonFields.OptionalArray(o, "paperSources")
            ?.Select(t => ParseName(t, "paperSources", ProtocolNames.PaperSources)).ToList(),
        Flatbed = ReadSourceCaps(JsonFields.OptionalObject(o, "flatbed")),
        Feeder = ReadSourceCaps(JsonFields.OptionalObject(o, "feeder")),
        Duplex = ReadSourceCaps(JsonFields.OptionalObject(o, "duplex")),
    };

    private static SourceCapabilities? ReadSourceCaps(JObject? o)
    {
        if (o == null) return null;
        var area = JsonFields.OptionalObject(o, "maxScanArea");
        return new SourceCapabilities
        {
            Resolutions = JsonFields.OptionalArray(o, "resolutions")?.Select(t => AsInt(t, "resolutions")).ToList(),
            ColorModes = JsonFields.OptionalArray(o, "colorModes")
                ?.Select(t => ParseName(t, "colorModes", ProtocolNames.ColorModes)).ToList(),
            MaxScanArea = area == null ? null : ReadSize(area),
        };
    }

    // ---- events ----

    public static string Serialize(EventMessage e)
    {
        var o = new JObject { ["event"] = e.Name, ["scanId"] = e.ScanId };
        switch (e)
        {
            case PageEvent p:
                o["index"] = p.Index;
                o["width"] = p.Width;
                o["height"] = p.Height;
                o["dpiX"] = Round(p.DpiX);
                o["dpiY"] = Round(p.DpiY);
                o["colorMode"] = ProtocolNames.ColorModes.Name(p.ColorMode);
                o["format"] = ProtocolNames.Formats.Name(p.Format);
                o["path"] = p.Path;
                break;
            case FinishedEvent f:
                o["pageCount"] = f.PageCount;
                break;
            case ErrorEvent err:
                o["category"] = ProtocolNames.Categories.Name(err.Category);
                o["message"] = err.Message;
                o["pageCount"] = err.PageCount;
                break;
        }
        return ToText(o);
    }

    // ---- helpers ----

    private static string ToText(JObject o) => o.ToString(Formatting.None);

    private static double Round(double value) => Math.Round(value, 2);

    private static int AsInt(JToken token, string field)
    {
        if (token.Type == JTokenType.Integer) return (int) token;
        throw new InvalidMessageException($"Field '{field}' must contain integers.");
    }

    private static T ParseName<T>(JToken token, string field, ProtocolEnumNames<T> map) where T : struct
    {
        if (token.Type == JTokenType.String && map.TryParse((string?) token, out var value)) return value;
        throw new InvalidMessageException(
            $"Field '{field}' has an unknown value '{token.ToString(Formatting.None)}'.");
    }
}
