using System;
using PaperIo.Host.Scanning;
using Xunit;

namespace PaperIo.Host.Tests;

public sealed class HostOptionsTests
{
    [Fact]
    public void The_limits_have_defaults()
    {
        var options = HostOptions.Parse(new string[0]);
        Assert.Equal(EngineKind.Naps2, options.Engine);
        Assert.Null(options.VirtualScenario);
        Assert.False(options.PreferTwain64);
        Assert.Equal(1536L << 20, options.ScanMemoryBytes);
        Assert.Equal(TimeSpan.FromSeconds(120), options.ScanTimeout);
        Assert.Equal(TimeSpan.FromSeconds(20), options.ListTimeout);
        Assert.Equal(TimeSpan.FromSeconds(30), options.CapsTimeout);
    }

    [Fact]
    public void Engine_scenario_and_twain_preference_can_be_selected()
    {
        var virtualOpts = HostOptions.Parse(new[]
        {
            "--engine=virtual", "--virtual-scenario=C:\\s.json", "--prefer-twain64",
        });
        Assert.Equal(EngineKind.Virtual, virtualOpts.Engine);
        Assert.Equal("C:\\s.json", virtualOpts.VirtualScenario);
        Assert.True(virtualOpts.PreferTwain64);

        Assert.Equal(EngineKind.Naps2, HostOptions.Parse(new[] { "--engine=naps2" }).Engine);
        Assert.Equal(EngineKind.Naps2AndVirtual, HostOptions.Parse(new[] { "--engine=naps2+virtual" }).Engine);
        var bad = Assert.Throws<ArgumentException>(() => HostOptions.Parse(new[] { "--engine=other" }));
        Assert.Contains("Unknown engine", bad.Message);
    }

    [Fact]
    public void Each_limit_can_be_changed()
    {
        var options = HostOptions.Parse(new[]
        {
            "--scan-memory-mib=512", "--scan-timeout-seconds=300",
            "--list-timeout-seconds=45", "--caps-timeout-seconds=90",
        });
        Assert.Equal(512L << 20, options.ScanMemoryBytes);
        Assert.Equal(TimeSpan.FromSeconds(300), options.ScanTimeout);
        Assert.Equal(TimeSpan.FromSeconds(45), options.ListTimeout);
        Assert.Equal(TimeSpan.FromSeconds(90), options.CapsTimeout);
    }

    [Theory]
    [InlineData("--scan-memory-mib=abc")]
    [InlineData("--scan-memory-mib=99999999999")]
    [InlineData("--scan-timeout-seconds=0")]
    [InlineData("--list-timeout-seconds=-5")]
    [InlineData("--caps-timeout-seconds=")]
    [InlineData("--caps-timeout-seconds=1.5")]
    public void A_bad_limit_is_named_as_such(string arg)
    {
        var error = Assert.Throws<ArgumentException>(() => HostOptions.Parse(new[] { arg }));
        Assert.Contains("needs a positive whole number", error.Message);
    }

    [Fact]
    public void An_unknown_argument_is_still_reported_as_unknown()
    {
        var error = Assert.Throws<ArgumentException>(() => HostOptions.Parse(new[] { "--scan-memory=5" }));
        Assert.Contains("Unknown argument", error.Message);
    }

    [Theory]
    [InlineData("NAPS2.Worker.exe", "paper_io_host", true)]
    [InlineData("paper_io_host.exe", "paper_io_host", true)]
    // A renamed helper still recognises the copy of itself that runs 64-bit drivers.
    [InlineData("capturo_scanner.exe", "capturo_scanner", true)]
    [InlineData("paper_io_host.exe", "capturo_scanner", false)]
    [InlineData("notepad.exe", "paper_io_host", false)]
    public void Memory_is_counted_for_the_workers_of_this_helper(string exeName, string hostName, bool counted)
    {
        Assert.Equal(counted, ScanMemory.IsWorker(exeName, hostName));
    }
}
