using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;
using PaperIo.Host.Scanning;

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
/// Converts between JSON text and message objects, in both directions for every message, so the
/// same code serves the helper, its tests and the shared protocol fixtures.
/// </summary>
internal static class MessageSerializer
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

    public static Request ParseRequest(string json)
    {
        var o = ParseObject(json);
        int? id = null;
        try
        {
            id = Fields.Int(o, "id");
            string method = Fields.String(o, "method");
            var p = Fields.OptionalObject(o, "params") ?? new JObject();
            return new Request(id.Value, ReadParams(method, p));
        }
        catch (InvalidMessageException e) when (e.RequestId == null && id != null)
        {
            throw new InvalidMessageException(e.Message, id);
        }
    }

    private static JObject WriteParams(RequestParams p)
    {
        switch (p)
        {
            case HelloParams h:
            {
                var o = new JObject { ["protocolVersion"] = h.ProtocolVersion };
                if (h.LogFile != null) o["logFile"] = h.LogFile;
                if (h.TempDir != null) o["tempDir"] = h.TempDir;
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

    private static RequestParams ReadParams(string method, JObject p)
    {
        switch (method)
        {
            case Methods.Hello:
                return new HelloParams
                {
                    ProtocolVersion = Fields.Int(p, "protocolVersion"),
                    LogFile = Fields.OptionalString(p, "logFile"),
                    TempDir = Fields.OptionalString(p, "tempDir"),
                    IdleTimeoutSeconds = Fields.OptionalInt(p, "idleTimeoutSeconds"),
                    ParentProcessId = Fields.OptionalInt(p, "parentProcessId"),
                };
            case Methods.Ping:
                return new PingParams();
            case Methods.ListDevices:
                return new ListDevicesParams();
            case Methods.GetCapabilities:
                return new GetCapabilitiesParams { DeviceId = Fields.String(p, "deviceId") };
            case Methods.StartScan:
            {
                var s = new StartScanParams
                {
                    DeviceId = Fields.String(p, "deviceId"),
                    UseDriverUi = Fields.OptionalBool(p, "useDriverUi") ?? false,
                    ParentWindow = Fields.OptionalLong(p, "parentWindow"),
                    Output = ReadOutput(Fields.Object(p, "output")),
                };
                var settings = Fields.OptionalObject(p, "settings");
                if (settings != null) s.Settings = ReadSettings(settings);
                else if (!s.UseDriverUi) throw new InvalidMessageException("Missing field 'settings'.");
                return s;
            }
            case Methods.CancelScan:
                return new CancelScanParams { ScanId = Fields.Int(p, "scanId") };
            case Methods.Shutdown:
                return new ShutdownParams();
            default:
                throw new InvalidMessageException($"Unknown method '{method}'.");
        }
    }

    private static JObject WriteSettings(ScanSettings s) => new JObject
    {
        ["paperSource"] = Names.PaperSources.Name(s.PaperSource),
        ["resolution"] = s.Resolution,
        ["colorMode"] = Names.ColorModes.Name(s.ColorMode),
        ["pageSize"] = WriteSize(s.PageSize),
        ["brightness"] = s.Brightness,
        ["contrast"] = s.Contrast,
        ["unsupportedResolution"] = Names.ResolutionPolicies.Name(s.UnsupportedResolution),
        ["oversizedPage"] = Names.PagePolicies.Name(s.OversizedPage),
    };

    private static ScanSettings ReadSettings(JObject o) => new ScanSettings
    {
        PaperSource = Fields.Enum(o, "paperSource", Names.PaperSources),
        Resolution = Fields.Int(o, "resolution"),
        ColorMode = Fields.Enum(o, "colorMode", Names.ColorModes),
        PageSize = ReadSize(Fields.Object(o, "pageSize")),
        Brightness = Fields.OptionalInt(o, "brightness") ?? 0,
        Contrast = Fields.OptionalInt(o, "contrast") ?? 0,
        UnsupportedResolution = Fields.OptionalEnum(o, "unsupportedResolution", Names.ResolutionPolicies)
                                ?? UnsupportedResolutionPolicy.Reject,
        OversizedPage = Fields.OptionalEnum(o, "oversizedPage", Names.PagePolicies)
                        ?? OversizedPagePolicy.Reject,
    };

    private static JObject WriteOutput(OutputSettings s)
    {
        var o = new JObject
        {
            ["delivery"] = Names.Deliveries.Name(s.Delivery),
            ["format"] = Names.Formats.Name(s.Format),
            ["jpegQuality"] = s.JpegQuality,
        };
        if (s.Directory != null) o["directory"] = s.Directory;
        if (s.Delivery == Delivery.File) o["fileNamePrefix"] = s.FileNamePrefix;
        return o;
    }

    private static OutputSettings ReadOutput(JObject o) => new OutputSettings
    {
        Delivery = Fields.Enum(o, "delivery", Names.Deliveries),
        Directory = Fields.OptionalString(o, "directory"),
        FileNamePrefix = Fields.OptionalString(o, "fileNamePrefix") ?? OutputSettings.DefaultFileNamePrefix,
        Format = Fields.Enum(o, "format", Names.Formats),
        JpegQuality = Fields.OptionalInt(o, "jpegQuality") ?? OutputSettings.DefaultJpegQuality,
    };

    private static JObject WriteSize(PageSizeMm s) => new JObject
    {
        ["widthMm"] = Round(s.WidthMm),
        ["heightMm"] = Round(s.HeightMm),
    };

    private static PageSizeMm ReadSize(JObject o) =>
        new PageSizeMm(Fields.Double(o, "widthMm"), Fields.Double(o, "heightMm"));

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

    /// <summary>A response does not name its method, so the caller says which request it answers.</summary>
    public static Response ParseResponse(string json, string method)
    {
        var o = ParseObject(json);
        int? id = Fields.OptionalInt(o, "id");
        var error = Fields.OptionalObject(o, "error");
        if (error != null)
        {
            return Response.Fail(id,
                new ErrorInfo(Fields.String(error, "category"), Fields.String(error, "message")));
        }
        if (id == null) throw new InvalidMessageException("Missing field 'id'.");
        return Response.Ok(id.Value, ReadResult(method, Fields.Object(o, "result")));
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
                        ["technology"] = Names.Technologies.Name(d.Technology),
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

    private static ResultBody ReadResult(string method, JObject o)
    {
        switch (method)
        {
            case Methods.Hello:
                return new HelloResult
                {
                    ProtocolVersion = Fields.Int(o, "protocolVersion"),
                    HostVersion = Fields.String(o, "hostVersion"),
                };
            case Methods.ListDevices:
                return new ListDevicesResult
                {
                    Devices = Fields.Array(o, "devices").Select(t =>
                    {
                        var d = AsObject(t, "devices");
                        return new DeviceInfo(Fields.String(d, "id"), Fields.String(d, "name"),
                            Fields.Enum(d, "technology", Names.Technologies));
                    }).ToList(),
                };
            case Methods.GetCapabilities:
                return new CapabilitiesResult { Caps = ReadCaps(o) };
            case Methods.StartScan:
                return new StartScanResult { ScanId = Fields.Int(o, "scanId") };
            default:
                return new EmptyResult();
        }
    }

    private static JObject WriteCaps(DeviceCaps c) => new JObject
    {
        ["manufacturer"] = c.Manufacturer,
        ["model"] = c.Model,
        ["serialNumber"] = c.SerialNumber,
        ["paperSources"] = c.PaperSources == null
            ? null
            : new JArray(c.PaperSources.Select(s => (object) Names.PaperSources.Name(s))),
        ["flatbed"] = WriteSourceCaps(c.Flatbed),
        ["feeder"] = WriteSourceCaps(c.Feeder),
        ["duplex"] = WriteSourceCaps(c.Duplex),
    };

    private static JToken? WriteSourceCaps(SourceCaps? c)
    {
        if (c == null) return null;
        return new JObject
        {
            ["resolutions"] = c.Resolutions == null ? null : new JArray(c.Resolutions.Cast<object>()),
            ["colorModes"] = c.ColorModes == null
                ? null
                : new JArray(c.ColorModes.Select(m => (object) Names.ColorModes.Name(m))),
            ["maxScanArea"] = c.MaxScanArea == null ? null : WriteSize(c.MaxScanArea),
        };
    }

    internal static DeviceCaps ReadCaps(JObject o) => new DeviceCaps
    {
        Manufacturer = Fields.OptionalString(o, "manufacturer"),
        Model = Fields.OptionalString(o, "model"),
        SerialNumber = Fields.OptionalString(o, "serialNumber"),
        PaperSources = Fields.OptionalArray(o, "paperSources")
            ?.Select(t => ParseName(t, "paperSources", Names.PaperSources)).ToList(),
        Flatbed = ReadSourceCaps(Fields.OptionalObject(o, "flatbed")),
        Feeder = ReadSourceCaps(Fields.OptionalObject(o, "feeder")),
        Duplex = ReadSourceCaps(Fields.OptionalObject(o, "duplex")),
    };

    private static SourceCaps? ReadSourceCaps(JObject? o)
    {
        if (o == null) return null;
        var area = Fields.OptionalObject(o, "maxScanArea");
        return new SourceCaps
        {
            Resolutions = Fields.OptionalArray(o, "resolutions")?.Select(t => AsInt(t, "resolutions")).ToList(),
            ColorModes = Fields.OptionalArray(o, "colorModes")
                ?.Select(t => ParseName(t, "colorModes", Names.ColorModes)).ToList(),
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
                o["colorMode"] = Names.ColorModes.Name(p.ColorMode);
                o["format"] = Names.Formats.Name(p.Format);
                if (p.Path != null) o["path"] = p.Path;
                if (p.ByteLength != null) o["byteLength"] = p.ByteLength;
                break;
            case ProgressEvent p:
                o["pageIndex"] = p.PageIndex;
                o["fraction"] = Math.Round(p.Fraction, 3);
                break;
            case FinishedEvent f:
                o["pageCount"] = f.PageCount;
                break;
            case ErrorEvent err:
                o["category"] = Names.Categories.Name(err.Category);
                o["message"] = err.Message;
                o["pageCount"] = err.PageCount;
                break;
        }
        return ToText(o);
    }

    public static EventMessage ParseEvent(string json)
    {
        var o = ParseObject(json);
        string name = Fields.String(o, "event");
        int scanId = Fields.Int(o, "scanId");
        switch (name)
        {
            case EventNames.Page:
                return new PageEvent
                {
                    ScanId = scanId,
                    Index = Fields.Int(o, "index"),
                    Width = Fields.Int(o, "width"),
                    Height = Fields.Int(o, "height"),
                    DpiX = Fields.Double(o, "dpiX"),
                    DpiY = Fields.Double(o, "dpiY"),
                    ColorMode = Fields.Enum(o, "colorMode", Names.ColorModes),
                    Format = Fields.Enum(o, "format", Names.Formats),
                    Path = Fields.OptionalString(o, "path"),
                    ByteLength = Fields.OptionalLong(o, "byteLength"),
                };
            case EventNames.Progress:
                return new ProgressEvent
                {
                    ScanId = scanId,
                    PageIndex = Fields.Int(o, "pageIndex"),
                    Fraction = Fields.Double(o, "fraction"),
                };
            case EventNames.Finished:
                return new FinishedEvent { ScanId = scanId, PageCount = Fields.Int(o, "pageCount") };
            case EventNames.Error:
                return new ErrorEvent
                {
                    ScanId = scanId,
                    Category = Fields.Enum(o, "category", Names.Categories),
                    Message = Fields.String(o, "message"),
                    PageCount = Fields.Int(o, "pageCount"),
                };
            default:
                throw new InvalidMessageException($"Unknown event '{name}'.");
        }
    }

    /// <summary>Tells an event from a response without fully parsing it.</summary>
    public static bool IsEvent(string json) => ParseObject(json).ContainsKey("event");

    // ---- helpers ----

    private static JObject ParseObject(string json)
    {
        try
        {
            using var reader = new JsonTextReader(new System.IO.StringReader(json))
            {
                DateParseHandling = DateParseHandling.None,
                FloatParseHandling = FloatParseHandling.Double,
            };
            var token = JToken.ReadFrom(reader);
            if (reader.Read()) throw new InvalidMessageException("Message has data after the JSON value.");
            if (token is JObject o) return o;
        }
        catch (JsonException e)
        {
            throw new InvalidMessageException("Message is not valid JSON: " + e.Message);
        }
        throw new InvalidMessageException("Message is not a JSON object.");
    }

    private static string ToText(JObject o) => o.ToString(Formatting.None);

    private static double Round(double value) => Math.Round(value, 2);

    private static JObject AsObject(JToken token, string field) =>
        token as JObject ?? throw new InvalidMessageException($"Field '{field}' must contain objects.");

    private static int AsInt(JToken token, string field)
    {
        if (token.Type == JTokenType.Integer) return (int) token;
        throw new InvalidMessageException($"Field '{field}' must contain integers.");
    }

    private static T ParseName<T>(JToken token, string field, NameMap<T> map) where T : struct
    {
        if (token.Type == JTokenType.String && map.TryParse((string?) token, out var value)) return value;
        throw new InvalidMessageException(
            $"Field '{field}' has an unknown value '{token.ToString(Formatting.None)}'.");
    }

    /// <summary>Typed access to JSON fields with uniform error messages.</summary>
    private static class Fields
    {
        public static int Int(JObject o, string name) =>
            OptionalInt(o, name) ?? throw Missing(name);

        public static int? OptionalInt(JObject o, string name)
        {
            long? v = OptionalLong(o, name);
            if (v == null) return null;
            if (v < int.MinValue || v > int.MaxValue) throw Wrong(name, "an integer in range");
            return (int) v.Value;
        }

        public static long? OptionalLong(JObject o, string name)
        {
            var t = Get(o, name);
            if (t == null) return null;
            if (t.Type != JTokenType.Integer) throw Wrong(name, "an integer");
            try
            {
                return (long) t;
            }
            catch (OverflowException)
            {
                throw Wrong(name, "an integer in range");
            }
        }

        public static double Double(JObject o, string name)
        {
            var t = Get(o, name) ?? throw Missing(name);
            if (t.Type != JTokenType.Integer && t.Type != JTokenType.Float) throw Wrong(name, "a number");
            double v = (double) t;
            if (double.IsNaN(v) || double.IsInfinity(v)) throw Wrong(name, "a finite number");
            return v;
        }

        public static string String(JObject o, string name) =>
            OptionalString(o, name) ?? throw Missing(name);

        public static string? OptionalString(JObject o, string name)
        {
            var t = Get(o, name);
            if (t == null) return null;
            if (t.Type != JTokenType.String) throw Wrong(name, "a string");
            return (string?) t;
        }

        public static bool? OptionalBool(JObject o, string name)
        {
            var t = Get(o, name);
            if (t == null) return null;
            if (t.Type != JTokenType.Boolean) throw Wrong(name, "true or false");
            return (bool) t;
        }

        public static JObject Object(JObject o, string name) =>
            OptionalObject(o, name) ?? throw Missing(name);

        public static JObject? OptionalObject(JObject o, string name)
        {
            var t = Get(o, name);
            if (t == null) return null;
            return t as JObject ?? throw Wrong(name, "an object");
        }

        public static JArray Array(JObject o, string name) =>
            OptionalArray(o, name) ?? throw Missing(name);

        public static JArray? OptionalArray(JObject o, string name)
        {
            var t = Get(o, name);
            if (t == null) return null;
            return t as JArray ?? throw Wrong(name, "an array");
        }

        public static T Enum<T>(JObject o, string name, NameMap<T> map) where T : struct =>
            OptionalEnum(o, name, map) ?? throw Missing(name);

        public static T? OptionalEnum<T>(JObject o, string name, NameMap<T> map) where T : struct
        {
            string? text = OptionalString(o, name);
            if (text == null) return null;
            if (map.TryParse(text, out var value)) return value;
            throw new InvalidMessageException(string.Format(CultureInfo.InvariantCulture,
                "Field '{0}' has an unknown value '{1}'. Allowed: {2}.", name, text,
                string.Join(", ", map.AllNames)));
        }

        /// <summary>A field that is absent and a field set to null mean the same.</summary>
        private static JToken? Get(JObject o, string name)
        {
            var t = o[name];
            return t == null || t.Type == JTokenType.Null ? null : t;
        }

        private static InvalidMessageException Missing(string name) =>
            new InvalidMessageException($"Missing field '{name}'.");

        private static InvalidMessageException Wrong(string name, string expected) =>
            new InvalidMessageException($"Field '{name}' must be {expected}.");
    }
}
