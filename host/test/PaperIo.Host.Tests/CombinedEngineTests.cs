using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines;
using PaperIo.Host.Engines.Virtual;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;
using Xunit;

namespace PaperIo.Host.Tests;

public sealed class CombinedEngineTests
{
    private readonly RealEngine _real = new RealEngine();

    private CombinedEngine Combine(VirtualScenario? scenario = null) =>
        new CombinedEngine(_real, new VirtualEngine(scenario ?? VirtualScenario.BuiltIn(), NullLog.Instance),
            NullLog.Instance);

    [Fact]
    public async Task Lists_the_real_scanners_and_then_the_virtual_ones()
    {
        using var engine = Combine();

        var devices = await engine.ListDevicesAsync(CancellationToken.None);

        Assert.Equal(new[] { "twain:Real", "virtual-duplex", "virtual-empty-feeder", "virtual-paper-jam" },
            devices.Select(d => d.Id));
    }

    [Fact]
    public async Task Asks_each_engine_about_its_own_scanners()
    {
        using var engine = Combine();

        var made = await engine.GetCapabilitiesAsync("virtual-duplex", CancellationToken.None);
        Assert.Equal("Virtual scanner", made.Model);
        await engine.FindDeviceAsync("virtual-duplex", CancellationToken.None);
        var sink = new CountingSink();
        await engine.ScanAsync(new EngineScanRequest
        {
            DeviceId = "virtual-duplex", Method = ScanMethod.Flatbed, Resolution = 100,
        }, sink, CancellationToken.None);
        Assert.Equal(1, sink.Pages);
        Assert.Empty(_real.Calls);

        var real = await engine.GetCapabilitiesAsync("twain:Real", CancellationToken.None);
        Assert.Equal("Real", real.Model);
        await engine.FindDeviceAsync("twain:Real", CancellationToken.None);
        await engine.ScanAsync(new EngineScanRequest { DeviceId = "twain:Real" }, sink, CancellationToken.None);
        Assert.Equal(new[] { "caps twain:Real", "lookup twain:Real", "scan twain:Real" }, _real.Calls);
    }

    [Fact]
    public async Task Drivers_that_fail_do_not_hide_the_virtual_scanners()
    {
        _real.ListFailure = new ScanException(ScanErrorCategory.DriverFailure, "No source answered.");
        using var engine = Combine();

        var devices = await engine.ListDevicesAsync(CancellationToken.None);

        Assert.Equal(3, devices.Count);
        Assert.All(devices, d => Assert.StartsWith("virtual-", d.Id));
    }

    [Fact]
    public async Task A_scenario_can_still_make_the_listing_fail()
    {
        using var engine = Combine(VirtualScenario.Parse(
            @"{ ""listFailure"": { ""category"": ""deviceBusy"", ""message"": ""busy"" }, ""devices"": [] }"));

        var failure = await Assert.ThrowsAsync<ScanException>(
            () => engine.ListDevicesAsync(CancellationToken.None));

        Assert.Equal(ScanErrorCategory.DeviceBusy, failure.Category);
    }

    [Fact]
    public void A_listing_that_did_not_end_still_gives_the_virtual_scanners()
    {
        using var engine = Combine();

        Assert.Equal(3, engine.ListedSoFar()!.Count);
        _real.Finished = new[] { new ScannerDevice("wia:Real", "Real", ScannerTechnology.Wia) };
        Assert.Equal("wia:Real", engine.ListedSoFar()!.First().Id);
        Assert.Equal(4, engine.ListedSoFar()!.Count);
    }

    /// <summary>Stands in for the drivers of the computer, with one scanner.</summary>
    private sealed class RealEngine : IScanEngine, IScanSources
    {
        public ScanException? ListFailure;
        public IReadOnlyList<ScannerDevice>? Finished;
        public List<string> Calls { get; } = new();

        public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) => ListFailure != null
            ? throw ListFailure
            : Task.FromResult<IReadOnlyList<ScannerDevice>>(new[] { new ScannerDevice("twain:Real", "Real", ScannerTechnology.Twain) });

        public Task<ScannerInfo> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false)
        {
            Calls.Add("caps " + deviceId);
            return Task.FromResult(new ScannerInfo { Model = "Real" });
        }

        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
        {
            Calls.Add("scan " + request.DeviceId);
            return Task.CompletedTask;
        }

        public Task FindDeviceAsync(string deviceId, CancellationToken cancel)
        {
            Calls.Add("lookup " + deviceId);
            return Task.CompletedTask;
        }

        public IReadOnlyList<ScannerDevice>? ListedSoFar() => Finished;

        public void Dispose() { }
    }

    private sealed class CountingSink : IScanSink
    {
        public int Pages;
        public void Progress(int pageIndex, double fraction) { }
        public void Page(RawPage page) => Pages++;
    }
}
