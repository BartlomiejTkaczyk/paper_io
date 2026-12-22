using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines;
using PaperIo.Host.Logging;
using PaperIo.Host.Scanning;
using Xunit;

namespace PaperIo.Host.Tests;

public sealed class SupervisedEngineTests
{
    private static readonly HostOptions OneSecondScans = HostOptions.Parse(new[] { "--scan-timeout-seconds=1" });

    [Fact]
    public async Task Progress_that_does_not_grow_is_not_activity()
    {
        var engine = new ProgressEngine(step: 0);
        using var supervised = Supervise(engine);
        var error = await Assert.ThrowsAsync<ScanFailureException>(() =>
            supervised.ScanAsync(new EngineScanRequest { DeviceId = "d" }, new NullSink(), default));
        Assert.Equal(ErrorCategory.DriverFailure, error.Category);
    }

    [Fact]
    public async Task Growing_progress_keeps_a_long_page_alive()
    {
        var engine = new ProgressEngine(step: 0.01);
        using var supervised = Supervise(engine);
        await supervised.ScanAsync(new EngineScanRequest { DeviceId = "d" }, new NullSink(), default);
    }

    [Theory]
    [InlineData("twain:x86:Driver", 50)]
    [InlineData("wia:{6BDD1FC6-810F-11D0-BEC7-08002BE2092F}\\0000", 30)]
    public void Only_a_twain_id_gets_extra_time_to_be_looked_up(string deviceId, int seconds)
    {
        using var supervised = new SupervisedEngine(new ProgressEngine(0), NullLog.Instance, new HostOptions());
        Assert.Equal(TimeSpan.FromSeconds(seconds), supervised.CapsLimit(deviceId));
    }

    private static SupervisedEngine Supervise(IScanEngine engine) =>
        new SupervisedEngine(engine, NullLog.Instance, OneSecondScans, () => 0, TimeSpan.FromMilliseconds(500));

    /// <summary>Reports progress every 50 ms for a while, moving it by <c>step</c> each time.</summary>
    private sealed class ProgressEngine : IScanEngine
    {
        private readonly double _step;
        private readonly System.Diagnostics.Stopwatch _clock = new();

        public ProgressEngine(double step) => _step = step;

        private static readonly TimeSpan RunTime = TimeSpan.FromSeconds(2.5);

        public Task<IReadOnlyList<DeviceInfo>> ListDevicesAsync(CancellationToken cancel) =>
            throw new NotSupportedException();

        public Task<DeviceCaps> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) =>
            throw new NotSupportedException();

        public async Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
        {
            _clock.Start();
            double fraction = 0.5 - _step * 25;
            while (_clock.Elapsed < RunTime)
            {
                sink.Progress(0, fraction);
                fraction += _step;
                await Task.Delay(50, cancel).ConfigureAwait(false);
            }
        }

        public void Dispose()
        {
        }
    }

    private sealed class NullSink : IScanSink
    {
        public void Progress(int pageIndex, double fraction)
        {
        }

        public void Page(ScannedPage page)
        {
        }
    }
}
