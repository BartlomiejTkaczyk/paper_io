using System.Linq;
using PaperIo.Host.Engines;
using PaperIo.Host.Imaging;
using PaperIo.Host.Protocol;
using PaperIo.Host.Scanning;
using Xunit;

namespace PaperIo.Host.Tests;

public sealed class MessageSerializerTests
{
    [Fact]
    public void Optional_scan_fields_take_their_documented_defaults()
    {
        var request = MessageSerializer.ParseRequest(@"{ ""id"": 1, ""method"": ""startScan"", ""params"": {
            ""deviceId"": ""d"",
            ""settings"": { ""paperSource"": ""feeder"", ""resolution"": 300, ""colorMode"": ""color"",
                            ""pageSize"": { ""widthMm"": 210, ""heightMm"": 297 } },
            ""output"": { ""format"": ""png"", ""directory"": ""C:\\scans"" } } }");
        var p = Assert.IsType<StartScanParams>(request.Params);
        Assert.False(p.UseDriverUi);
        Assert.Null(p.ParentWindow);
        Assert.Equal(0, p.Settings!.Brightness);
        Assert.Equal(0, p.Settings.Contrast);
        Assert.Equal(UnsupportedResolutionPolicy.Reject, p.Settings.UnsupportedResolution);
        Assert.Equal(OversizedPagePolicy.Reject, p.Settings.OversizedPage);
        Assert.Equal(210, p.Settings.PageSize.WidthMm);
        Assert.Equal(OutputSettings.DefaultJpegQuality, p.Output.JpegQuality);
        Assert.Equal(OutputSettings.DefaultFileNamePrefix, p.Output.FileNamePrefix);
    }

    [Fact]
    public void Missing_params_means_no_parameters()
    {
        Assert.IsType<PingParams>(MessageSerializer.ParseRequest(@"{ ""id"": 3, ""method"": ""ping"" }").Params);
    }

    [Fact]
    public void Unknown_fields_are_ignored()
    {
        var request = MessageSerializer.ParseRequest(
            @"{ ""id"": 3, ""method"": ""cancelScan"", ""params"": { ""scanId"": 7, ""future"": [1] }, ""extra"": true }");
        Assert.Equal(7, Assert.IsType<CancelScanParams>(request.Params).ScanId);
    }

    [Fact]
    public void A_null_field_counts_as_absent()
    {
        var request = MessageSerializer.ParseRequest(
            @"{ ""id"": 1, ""method"": ""hello"", ""params"": { ""protocolVersion"": 1, ""logFile"": null } }");
        Assert.Null(Assert.IsType<HelloParams>(request.Params).LogFile);
    }

    [Theory]
    [InlineData(@"not json", null)]
    [InlineData(@"[1, 2]", null)]
    [InlineData(@"{ ""id"": 5, ""method"": ""ping"" } trailing", null)]
    [InlineData(@"{ ""id"": 5, ""method"": ""ping"" } { ""id"": 6 }", null)]
    [InlineData(@"{ ""method"": ""ping"" }", null)]
    [InlineData(@"{ ""id"": ""1"", ""method"": ""ping"" }", null)]
    [InlineData(@"{ ""id"": 2147483648, ""method"": ""ping"" }", null)]
    [InlineData(@"{ ""id"": 5 }", 5)]
    [InlineData(@"{ ""id"": 5, ""method"": ""selfDestruct"" }", 5)]
    [InlineData(@"{ ""id"": 5, ""method"": ""getCapabilities"", ""params"": {} }", 5)]
    [InlineData(@"{ ""id"": 5, ""method"": ""getCapabilities"", ""params"": { ""deviceId"": 12 } }", 5)]
    [InlineData(@"{ ""id"": 5, ""method"": ""cancelScan"", ""params"": { ""scanId"": 1.5 } }", 5)]
    [InlineData(@"{ ""id"": 5, ""method"": ""cancelScan"", ""params"": { ""scanId"": 99999999999 } }", 5)]
    [InlineData(@"{ ""id"": 5, ""method"": ""cancelScan"", ""params"": [] }", 5)]
    public void Invalid_requests_are_refused_with_the_request_id_when_it_is_readable(string json, int? id)
    {
        var error = Assert.Throws<InvalidMessageException>(() => MessageSerializer.ParseRequest(json));
        Assert.Equal(id, error.RequestId);
    }

    [Theory]
    [InlineData(@"""paperSource"": ""tray""")]
    [InlineData(@"""colorMode"": ""sepia""")]
    [InlineData(@"""resolution"": ""300""")]
    [InlineData(@"""pageSize"": { ""widthMm"": 210 }")]
    [InlineData(@"""pageSize"": { ""widthMm"": ""wide"", ""heightMm"": 297 }")]
    [InlineData(@"""pageSize"": { ""widthMm"": NaN, ""heightMm"": 297 }")]
    [InlineData(@"""pageSize"": { ""widthMm"": 210, ""heightMm"": Infinity }")]
    [InlineData(@"""unsupportedResolution"": ""maybe""")]
    public void Invalid_scan_settings_are_refused(string replacement)
    {
        string name = replacement.Substring(1, replacement.IndexOf('"', 1) - 1);
        var fields = new[]
        {
            @"""paperSource"": ""feeder""", @"""resolution"": 300", @"""colorMode"": ""color""",
            @"""pageSize"": { ""widthMm"": 210, ""heightMm"": 297 }",
        }.Where(f => !f.StartsWith("\"" + name + "\"")).Concat(new[] { replacement });
        string json = @"{ ""id"": 1, ""method"": ""startScan"", ""params"": { ""deviceId"": ""d"", ""settings"": { " +
                      string.Join(", ", fields) + @" }, ""output"": { ""format"": ""png"", ""directory"": ""C:\\scans"" } } }";
        Assert.Throws<InvalidMessageException>(() => MessageSerializer.ParseRequest(json));
    }

    [Fact]
    public void Settings_are_required_unless_the_driver_window_is_used()
    {
        const string output = @"""output"": { ""format"": ""png"", ""directory"": ""C:\\scans"" }";
        Assert.Throws<InvalidMessageException>(() => MessageSerializer.ParseRequest(
            @"{ ""id"": 1, ""method"": ""startScan"", ""params"": { ""deviceId"": ""d"", " + output + " } }"));
        var withUi = MessageSerializer.ParseRequest(
            @"{ ""id"": 1, ""method"": ""startScan"", ""params"": { ""deviceId"": ""d"", ""useDriverUi"": true, " + output + " } }");
        Assert.Null(((StartScanParams) withUi.Params).Settings);
    }

    [Fact]
    public void An_error_response_may_have_no_id()
    {
        string json = MessageSerializer.Serialize(
            Response.Fail(null, new ErrorInfo(ProtocolErrors.InvalidRequest, "bad")));
        var parsed = MessageSerializer.ParseResponse(json, Methods.Ping);
        Assert.Null(parsed.Id);
        Assert.Equal("bad", parsed.Error!.Message);
    }

    [Fact]
    public void Every_error_category_has_a_wire_name_and_none_collides_with_protocol_errors()
    {
        var names = System.Enum.GetValues(typeof(ErrorCategory)).Cast<ErrorCategory>()
            .Select(Names.Categories.Name).ToList();
        Assert.Equal(names.Count, names.Distinct().Count());
        Assert.DoesNotContain(ProtocolErrors.InvalidRequest, names);
        Assert.DoesNotContain(ProtocolErrors.VersionMismatch, names);
    }

    [Fact]
    public void Events_and_responses_are_told_apart()
    {
        Assert.True(MessageSerializer.IsEvent(MessageSerializer.Serialize(new FinishedEvent { ScanId = 1 })));
        Assert.False(MessageSerializer.IsEvent(MessageSerializer.Serialize(Response.Ok(1, new EmptyResult()))));
    }

    [Fact]
    public void Date_like_strings_stay_strings()
    {
        const string iso = "2026-12-22T03:00:00Z";
        var req = MessageSerializer.ParseRequest(
            @"{ ""id"": 1, ""method"": ""getCapabilities"", ""params"": { ""deviceId"": """ + iso + @""" } }");
        Assert.Equal(iso, Assert.IsType<GetCapabilitiesParams>(req.Params).DeviceId);

        var resp = MessageSerializer.ParseResponse(
            @"{ ""id"": 1, ""result"": { ""manufacturer"": null, ""model"": null, ""serialNumber"": """ + iso + @""",
                ""paperSources"": null, ""flatbed"": null, ""feeder"": null, ""duplex"": null } }",
            Methods.GetCapabilities);
        Assert.Equal(iso, Assert.IsType<CapabilitiesResult>(resp.Result).Caps.SerialNumber);
    }

    [Fact]
    public void Parent_window_accepts_64_bit_handles()
    {
        const long hwnd = 0x1_8000_0001L;
        var req = MessageSerializer.ParseRequest(@"{ ""id"": 2, ""method"": ""startScan"", ""params"": {
            ""deviceId"": ""d"", ""useDriverUi"": true, ""parentWindow"": " + hwnd + @",
            ""output"": { ""format"": ""png"", ""directory"": ""C:\\scans"" } } }");
        var start = Assert.IsType<StartScanParams>(req.Params);
        Assert.Equal(hwnd, start.ParentWindow);

        var roundTrip = MessageSerializer.ParseRequest(MessageSerializer.Serialize(req));
        Assert.Equal(hwnd, Assert.IsType<StartScanParams>(roundTrip.Params).ParentWindow);
    }

    [Fact]
    public void Invalid_responses_and_events_are_refused()
    {
        Assert.Throws<InvalidMessageException>(() =>
            MessageSerializer.ParseResponse(@"{ ""result"": {} }", Methods.Ping));
        Assert.Throws<InvalidMessageException>(() =>
            MessageSerializer.ParseEvent(@"{ ""event"": ""boom"", ""scanId"": 1 }"));
    }
}
