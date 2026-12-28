using System.Linq;
using PaperIo.Host.Engines.Virtual;
using PaperIo.Host.Model;
using Xunit;

namespace PaperIo.Host.Tests;

public sealed class VirtualScenarioTests
{
    [Fact]
    public void A_scenario_file_describes_devices_and_their_behaviour()
    {
        var scenario = VirtualScenario.Parse(@"{
            ""listFailure"": null,
            ""devices"": [
                { ""id"": ""a"", ""technology"": ""wia"",
                  ""capabilities"": { ""paperSources"": [""feeder""], ""feeder"": { ""resolutions"": [300] } },
                  ""scan"": { ""sheets"": 7, ""pageDelayMs"": 5, ""hangAfterPages"": 3, ""ignoreCancel"": true,
                              ""failure"": { ""category"": ""coverOpen"" } } },
                { ""id"": ""b"", ""name"": ""Named"", ""capabilitiesFailure"": { ""category"": ""deviceBusy"", ""message"": ""busy"" } }
            ] }");

        var a = scenario.Devices[0];
        Assert.Equal("a", a.Name);
        Assert.Equal(ScannerTechnology.Wia, a.Technology);
        Assert.Equal(new[] { PaperSource.Feeder }, a.Caps.PaperSources);
        Assert.Equal(new[] { 300 }, a.Caps.Feeder!.Resolutions);
        Assert.Null(a.Caps.Feeder.ColorModes);
        Assert.Equal(7, a.Scan.Sheets);
        Assert.Equal(3, a.Scan.HangAfterPages);
        Assert.True(a.Scan.IgnoreCancel);
        Assert.Equal(ScanErrorCategory.CoverOpen, a.Scan.Failure!.Category);
        Assert.Equal(0, a.Scan.FailAfterPages); // a failure with no position happens before the first page

        var b = scenario.Devices[1];
        Assert.Equal("Named", b.Name);
        Assert.Equal(ScannerTechnology.Twain, b.Technology);
        Assert.Null(b.Caps.PaperSources);
        Assert.Equal("busy", b.CapabilitiesFailure!.Message);
    }

    [Fact]
    public void The_built_in_scanners_cover_success_empty_feeder_and_failure()
    {
        var scenario = VirtualScenario.BuiltIn();
        Assert.Equal(3, scenario.Devices.Count);
        Assert.Equal(scenario.Devices.Count, scenario.Devices.Select(d => d.Id).Distinct().Count());
        Assert.Contains(scenario.Devices, d => d.Scan.Sheets == 0);
        Assert.Contains(scenario.Devices, d => d.Scan.Failure != null);
        Assert.All(scenario.Devices, d => Assert.NotNull(d.Caps.PaperSources));
    }
}
