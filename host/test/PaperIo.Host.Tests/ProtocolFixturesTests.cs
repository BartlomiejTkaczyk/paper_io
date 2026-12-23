using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Newtonsoft.Json.Linq;
using PaperIo.Host.Protocol;
using Xunit;

namespace PaperIo.Host.Tests;

/// <summary>
/// Reads every example message in protocol_fixtures and writes it back. The Dart tests do the same
/// with the same files, so a protocol change made on one side only fails on the other.
/// </summary>
public sealed class ProtocolFixturesTests
{
    public static IEnumerable<object[]> Fixtures(string kind) =>
        Directory.GetFiles(Path.Combine(TestPaths.ProtocolFixtures, kind), "*.json")
            .Select(f => new object[] { Path.GetFileName(f) });

    [Theory]
    [MemberData(nameof(Fixtures), "requests")]
    public void Requests_round_trip(string file)
    {
        string json = Read("requests", file);
        var request = MessageSerializer.ParseRequest(json);
        Assert.Equal(MethodOf(file), request.Params.Method);
        AssertSameJson(json, MessageSerializer.Serialize(request));
    }

    [Theory]
    [MemberData(nameof(Fixtures), "responses")]
    public void Responses_round_trip(string file)
    {
        string json = Read("responses", file);
        var response = MessageSerializer.ParseResponse(json, MethodOf(file));
        AssertSameJson(json, MessageSerializer.Serialize(response));
    }

    [Theory]
    [MemberData(nameof(Fixtures), "events")]
    public void Events_round_trip(string file)
    {
        string json = Read("events", file);
        var message = MessageSerializer.ParseEvent(json);
        Assert.Equal(MethodOf(file), message.Name);
        AssertSameJson(json, MessageSerializer.Serialize(message));
    }

    [Fact]
    public void Every_method_and_event_has_an_example()
    {
        var methods = new[]
        {
            Methods.Hello, Methods.Ping, Methods.ListDevices, Methods.GetCapabilities, Methods.StartScan,
            Methods.CancelScan, Methods.Shutdown,
        };
        var events = new[] { EventNames.Page, EventNames.Finished, EventNames.Error };
        Assert.Empty(methods.Except(Names("requests")));
        Assert.Empty(methods.Except(Names("responses")));
        Assert.Empty(events.Except(Names("events")));
    }

    /// <summary>
    /// The Dart tests check the same examples against the client's own number, so the two cannot
    /// drift apart.
    /// </summary>
    [Fact]
    public void The_hello_examples_carry_the_version_the_helper_speaks()
    {
        var asked = HelloFiles("requests")
            .Select(f => ((HelloParams) MessageSerializer.ParseRequest(Read("requests", f)).Params).ProtocolVersion)
            .ToList();
        // The example of a refused hello has no result.
        var answered = HelloFiles("responses")
            .Select(f => MessageSerializer.ParseResponse(Read("responses", f), Methods.Hello).Result)
            .OfType<HelloResult>()
            .Select(r => r.ProtocolVersion)
            .ToList();

        Assert.NotEmpty(asked);
        Assert.All(asked, v => Assert.Equal(ProtocolVersion.Current, v));
        Assert.NotEmpty(answered);
        Assert.All(answered, v => Assert.Equal(ProtocolVersion.Current, v));
    }

    private static IEnumerable<string> HelloFiles(string kind) =>
        Fixtures(kind).Select(f => (string) f[0]).Where(f => MethodOf(f) == Methods.Hello);

    private static IEnumerable<string> Names(string kind) =>
        Fixtures(kind).Select(f => MethodOf((string) f[0])).Distinct();

    /// <summary>Files are named "&lt;method or event&gt;[.variant].json".</summary>
    private static string MethodOf(string file) => file.Substring(0, file.IndexOf('.'));

    private static string Read(string kind, string file) =>
        File.ReadAllText(Path.Combine(TestPaths.ProtocolFixtures, kind, file));

    private static void AssertSameJson(string expected, string actual)
    {
        var problem = Difference(JToken.Parse(expected), JToken.Parse(actual), "$");
        Assert.True(problem == null, problem + Environment.NewLine + "Written back as: " + actual);
    }

    /// <summary>Structural comparison in which 300 and 300.0 are the same number.</summary>
    private static string? Difference(JToken expected, JToken actual, string path)
    {
        bool IsNumber(JToken t) => t.Type == JTokenType.Integer || t.Type == JTokenType.Float;
        if (IsNumber(expected) && IsNumber(actual))
            return (double) expected == (double) actual ? null : $"{path}: expected {expected}, got {actual}";
        if (expected.Type != actual.Type) return $"{path}: expected {expected.Type}, got {actual.Type}";
        switch (expected)
        {
            case JObject e:
            {
                var a = (JObject) actual;
                var missing = e.Properties().Select(p => p.Name).Except(a.Properties().Select(p => p.Name)).ToList();
                var extra = a.Properties().Select(p => p.Name).Except(e.Properties().Select(p => p.Name)).ToList();
                if (missing.Count > 0) return $"{path}: missing {string.Join(", ", missing)}";
                if (extra.Count > 0) return $"{path}: unexpected {string.Join(", ", extra)}";
                return e.Properties().Select(p => Difference(p.Value, a[p.Name]!, path + "." + p.Name))
                    .FirstOrDefault(d => d != null);
            }
            case JArray e:
            {
                var a = (JArray) actual;
                if (e.Count != a.Count) return $"{path}: expected {e.Count} items, got {a.Count}";
                return e.Select((item, i) => Difference(item, a[i], $"{path}[{i}]")).FirstOrDefault(d => d != null);
            }
            default:
                return JToken.DeepEquals(expected, actual) ? null : $"{path}: expected {expected}, got {actual}";
        }
    }
}
