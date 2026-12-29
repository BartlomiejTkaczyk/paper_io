using System;
using System.Globalization;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace PaperIo.Host.Protocol;

/// <summary>
/// Reads a message as a JSON object and gives typed access to its fields, with uniform error
/// messages. The same as json_fields.dart on the side of the client.
/// </summary>
internal static class JsonFields
{
    /// <summary>The object that is the whole of <paramref name="json"/>.</summary>
    public static JObject Parse(string json)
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

    public static T Enum<T>(JObject o, string name, ProtocolEnumNames<T> map) where T : struct =>
        OptionalEnum(o, name, map) ?? throw Missing(name);

    public static T? OptionalEnum<T>(JObject o, string name, ProtocolEnumNames<T> map) where T : struct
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
