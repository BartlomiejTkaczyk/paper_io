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

    [Fact]
    public async Task New_pages_keep_a_long_scan_alive_without_progress_events()
    {
        using var supervised = Supervise(new PageHeartbeatEngine(pages: 5, delayMs: 350));
        await supervised.ScanAsync(new EngineScanRequest { DeviceId = "d" }, new NullSink(), default);
    }

    [Fact]
    public async Task Driver_window_scans_do_not_time_out_while_waiting_for_the_user()
    {
        using var supervised = Supervise(new SilentWaitEngine(TimeSpan.FromMilliseconds(1500)));
        await supervised.ScanAsync(new EngineScanRequest { DeviceId = "d", UseDriverUi = true }, new NullSink(), default);
    }

    [Fact]
    public async Task A_failing_memory_probe_warns_once_and_lets_the_scan_finish()
    {
        var log = new CountingWarnLog();
        using var supervised = new SupervisedEngine(
            new SilentWaitEngine(TimeSpan.FromMilliseconds(650)),
            log,
            HostOptions.Parse(new[] { "--scan-timeout-seconds=5" }),
            () => throw new InvalidOperationException("snapshot denied"),
            TimeSpan.FromMilliseconds(200));

        await supervised.ScanAsync(new EngineScanRequest { DeviceId = "d" }, new NullSink(), default);
        Assert.Equal(1, log.Warnings);
    }

    [Fact]
    public async Task Timeout_on_an_uncooperative_driver_reports_driver_failure_and_abandons_the_engine()
    {
        var release = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var options = HostOptions.Parse(new[] { "--scan-timeout-seconds=1", "--caps-timeout-seconds=1" });
        try
        {
            using var scanEngine = new SupervisedEngine(new UncooperativeEngine(release.Task), NullLog.Instance,
                options, () => 0, TimeSpan.FromMilliseconds(100));
            var scanErr = await Assert.ThrowsAsync<ScanFailureException>(() =>
                scanEngine.ScanAsync(new EngineScanRequest { DeviceId = "wia:a" }, new NullSink(), default));
            Assert.Equal(ErrorCategory.DriverFailure, scanErr.Category);
            Assert.True(scanEngine.Abandoned);

            using var capsEngine = new SupervisedEngine(new UncooperativeEngine(release.Task), NullLog.Instance,
                options, () => 0, TimeSpan.FromMilliseconds(100));
            var capsErr = await Assert.ThrowsAsync<ScanFailureException>(() =>
                capsEngine.GetCapabilitiesAsync("wia:a", default));
            Assert.Equal(ErrorCategory.DriverFailure, capsErr.Category);
            Assert.True(capsEngine.Abandoned);
        }
        finally
        {
            release.TrySetResult(true);
        }
    }

    private static SupervisedEngine Supervise(IScanEngine engine) =>
        new SupervisedEngine(engine, NullLog.Instance, OneSecondScans, () => 0, TimeSpan.FromMilliseconds(500));

    private sealed class PageHeartbeatEngine : IScanEngine
    {
        private readonly int _pages;
        private readonly int _delayMs;

        public PageHeartbeatEngine(int pages, int delayMs)
        {
            _pages = pages;
            _delayMs = delayMs;
        }

        public Task<IReadOnlyList<DeviceInfo>> ListDevicesAsync(CancellationToken cancel) => throw new NotSupportedException();
        public Task<DeviceCaps> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) => throw new NotSupportedException();

        public async Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
        {
            for (int i = 0; i < _pages; i++)
            {
                await Task.Delay(_delayMs, cancel).ConfigureAwait(false);
                using var bitmap = new System.Drawing.Bitmap(8, 8);
                using var page = new ScannedPage(bitmap);
                sink.Page(page);
            }
        }

        public void Dispose() { }
    }

    private sealed class SilentWaitEngine : IScanEngine
    {
        private readonly TimeSpan _wait;
        public SilentWaitEngine(TimeSpan wait) => _wait = wait;
        public Task<IReadOnlyList<DeviceInfo>> ListDevicesAsync(CancellationToken cancel) => throw new NotSupportedException();
        public Task<DeviceCaps> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) => throw new NotSupportedException();
        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel) => Task.Delay(_wait, cancel);
        public void Dispose() { }
    }

    private sealed class UncooperativeEngine : IScanEngine
    {
        private readonly Task _release;
        public UncooperativeEngine(Task release) => _release = release;
        public Task<IReadOnlyList<DeviceInfo>> ListDevicesAsync(CancellationToken cancel) => throw new NotSupportedException();
        public async Task<DeviceCaps> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false)
        {
            await _release.ConfigureAwait(false);
            return new DeviceCaps();
        }
        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel) => _release;
        public void Dispose() { }
    }

    private sealed class CountingWarnLog : ILog
    {
        public int Warnings;
        public void Debug(string message) { }
        public void Info(string message) { }
        public void Warn(string message) => Interlocked.Increment(ref Warnings);
        public void Error(string message, Exception? exception = null) { }
    }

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
