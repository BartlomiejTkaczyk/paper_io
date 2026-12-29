using System;
using System.Linq;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using PaperIo.Host.Imaging;
using PaperIo.Host.Model;
using PaperIo.Host.Protocol;

namespace PaperIo.Host.Tests;

/// <summary>
/// The client's half of the messages of docs/protocol.md: it writes requests and reads responses
/// and events, as request_writer.dart and message_reader.dart do. The helper does neither, so this
/// is not part of it.
///
/// The tests play the client with it, and read the examples in protocol_fixtures/ and write them
/// back.
/// </summary>
internal static class ClientSideCodec
{
    // ---- requests ----

    public static string Serialize(Request request)
    {
        var o = new JObject
        {
            ["id"] = request.Id,
            ["method"] = request.Params.Method,
            ["params"] = WriteParams(request.Params),
        };
        return ToText(o);
    }

    private static JObject WriteParams(RequestParams p)
    {
        switch (p)
        {
            case HelloParams h:
            {
                var o = new JObject { ["protocolVersion"] = h.ProtocolVersion };
                if (h.LogFile != null) o["logFile"] = h.LogFile;
                if (h.IdleTimeoutSeconds != null) o["idleTimeoutSeconds"] = h.IdleTimeoutSeconds;
                if (h.ParentProcessId != null) o["parentProcessId"] = h.ParentProcessId;
                return o;
            }
            case GetCapabilitiesParams c:
                return new JObject { ["deviceId"] = c.DeviceId };
            case StartScanParams s:
            {
                var o = new JObject { ["deviceId"] = s.DeviceId, ["useDriverUi"] = s.UseDriverUi };
                if (s.ParentWindow != null) o["parentWindow"] = s.ParentWindow;
                if (s.Settings != null) o["settings"] = WriteSettings(s.Settings);
                o["output"] = WriteOutput(s.Output);
                return o;
            }
            case CancelScanParams c:
                return new JObject { ["scanId"] = c.ScanId };
            default:
                return new JObject();
        }
    }

    private static JObject WriteSettings(ScanSettings s) => new JObject
    {
        ["paperSource"] = ProtocolNames.ScanMethods.Name(s.Method),
        ["resolution"] = s.Resolution,
        ["colorMode"] = ProtocolNames.ColorModes.Name(s.ColorMode),
        ["pageSize"] = WriteSize(s.PageSize),
        ["brightness"] = s.Brightness,
        ["contrast"] = s.Contrast,
        ["unsupportedResolution"] = ProtocolNames.ResolutionPolicies.Name(s.UnsupportedResolution),
        ["oversizedPage"] = ProtocolNames.PagePolicies.Name(s.OversizedPage),
    };

    private static JObject WriteOutput(OutputSettings s)
    {
        // Like the Dart client, which leaves the file name prefix at its default.
        var o = new JObject
        {
            ["format"] = ProtocolNames.Formats.Name(s.Format),
            ["directory"] = s.Directory,
        };
        // Like the Dart client, which has a quality only for JPEG.
        if (s.Format == ImageFormatKind.Jpeg) o["jpegQuality"] = s.JpegQuality;
        return o;
    }

    private static JObject WriteSize(PageSize s) => new JObject
    {
        ["widthMm"] = Math.Round(s.WidthMm, 2),
        ["heightMm"] = Math.Round(s.HeightMm, 2),
    };

    // ---- responses ----

    /// <summary>A response does not name its method, so the caller says which request it answers.</summary>
    public static Response ParseResponse(string json, string method)
    {
        var o = JsonFields.Parse(json);
        int? id = JsonFields.OptionalInt(o, "id");
        var error = JsonFields.OptionalObject(o, "error");
        if (error != null)
        {
            return Response.Fail(id,
                new ErrorInfo(JsonFields.String(error, "category"), JsonFields.String(error, "message")));
        }
        if (id == null) throw new InvalidMessageException("Missing field 'id'.");
        return Response.Ok(id.Value, ReadResult(method, JsonFields.Object(o, "result")));
    }

    private static ResultBody ReadResult(string method, JObject o)
    {
        switch (method)
        {
            case Methods.Hello:
                return new HelloResult
                {
                    ProtocolVersion = JsonFields.Int(o, "protocolVersion"),
                    HostVersion = JsonFields.String(o, "hostVersion"),
                };
            case Methods.ListDevices:
                return new ListDevicesResult
                {
                    Devices = JsonFields.Array(o, "devices").Select(t =>
                    {
                        var d = AsObject(t, "devices");
                        return new ScannerDevice(JsonFields.String(d, "id"), JsonFields.String(d, "name"),
                            JsonFields.Enum(d, "technology", ProtocolNames.Technologies));
                    }).ToList(),
                };
            case Methods.GetCapabilities:
                return new CapabilitiesResult { Caps = MessageCodec.ReadCaps(o) };
            case Methods.StartScan:
                return new StartScanResult { ScanId = JsonFields.Int(o, "scanId") };
            default:
                return new EmptyResult();
        }
    }

    // ---- events ----

    public static EventMessage ParseEvent(string json)
    {
        var o = JsonFields.Parse(json);
        string name = JsonFields.String(o, "event");
        int scanId = JsonFields.Int(o, "scanId");
        switch (name)
        {
            case EventNames.Page:
                return new PageEvent
                {
                    ScanId = scanId,
                    Index = JsonFields.Int(o, "index"),
                    Width = JsonFields.Int(o, "width"),
                    Height = JsonFields.Int(o, "height"),
                    DpiX = JsonFields.Double(o, "dpiX"),
                    DpiY = JsonFields.Double(o, "dpiY"),
                    ColorMode = JsonFields.Enum(o, "colorMode", ProtocolNames.ColorModes),
                    Format = JsonFields.Enum(o, "format", ProtocolNames.Formats),
                    Path = JsonFields.String(o, "path"),
                };
            case EventNames.Finished:
                return new FinishedEvent { ScanId = scanId, PageCount = JsonFields.Int(o, "pageCount") };
            case EventNames.Error:
                return new ErrorEvent
                {
                    ScanId = scanId,
                    Category = JsonFields.Enum(o, "category", ProtocolNames.Categories),
                    Message = JsonFields.String(o, "message"),
                    PageCount = JsonFields.Int(o, "pageCount"),
                };
            default:
                throw new InvalidMessageException($"Unknown event '{name}'.");
        }
    }

    /// <summary>Tells an event from a response without fully parsing it.</summary>
    public static bool IsEvent(string json) => JsonFields.Parse(json).ContainsKey("event");

    // ---- helpers ----

    private static string ToText(JObject o) => o.ToString(Formatting.None);

    private static JObject AsObject(JToken token, string field) =>
        token as JObject ?? throw new InvalidMessageException($"Field '{field}' must contain objects.");
}
