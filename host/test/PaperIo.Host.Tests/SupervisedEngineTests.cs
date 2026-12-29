using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;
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
        var error = await Assert.ThrowsAsync<ScanException>(() =>
            supervised.ScanAsync(new EngineScanRequest { DeviceId = "d" }, new NullSink(), default));
        Assert.Equal(ScanErrorCategory.DriverFailure, error.Category);
    }

    [Fact]
    public async Task Growing_progress_keeps_a_long_page_alive()
    {
        var engine = new ProgressEngine(step: 0.01);
        using var supervised = Supervise(engine);
        await supervised.ScanAsync(new EngineScanRequest { DeviceId = "d" }, new NullSink(), default);
    }

    [Fact]
    public async Task Reading_capabilities_looks_the_scanner_up_within_the_listing_limit()
    {
        var release = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var engine = new LookupEngine { Lookup = release.Task };
        try
        {
            // The reading limit is far away: only the limit of the lookup can end this.
            using var supervised = new SupervisedEngine(engine, NullLog.Instance,
                HostOptions.Parse(new[] { "--list-timeout-seconds=1", "--caps-timeout-seconds=60" }), () => 0,
                TimeSpan.FromMilliseconds(100));
            var caps = supervised.GetCapabilitiesAsync("twain:a", default);
            Assert.Same(caps, await Task.WhenAny(caps, Task.Delay(TimeSpan.FromSeconds(10))));
            var error = await Assert.ThrowsAsync<ScanException>(() => caps);
            Assert.Equal(ScanErrorCategory.DriverFailure, error.Category);
            Assert.True(supervised.Abandoned);
            Assert.Equal(new[] { "lookup twain:a" }, engine.Calls);
        }
        finally
        {
            release.TrySetResult(true);
        }
    }

    [Fact]
    public async Task Once_the_scanner_is_found_reading_its_capabilities_has_the_reading_limit_alone()
    {
        // One second to read, with three more for a listing that is not needed: over after 1 s, not 4 s.
        var engine = new LookupEngine { CapsTime = Timeout.InfiniteTimeSpan };
        using var supervised = new SupervisedEngine(engine, NullLog.Instance,
            HostOptions.Parse(new[] { "--list-timeout-seconds=3", "--caps-timeout-seconds=1" }), () => 0,
            TimeSpan.FromMilliseconds(100));
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var error = await Assert.ThrowsAsync<ScanException>(() =>
            supervised.GetCapabilitiesAsync("twain:a", default));
        Assert.Equal(ScanErrorCategory.DriverFailure, error.Category);
        Assert.InRange(clock.Elapsed, TimeSpan.FromMilliseconds(900), TimeSpan.FromMilliseconds(2500));
        Assert.False(supervised.Abandoned);
        Assert.Equal(new[] { "lookup twain:a", "caps" }, engine.Calls);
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
        var end = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        try
        {
            using var supervised = new SupervisedEngine(
                new SilentWaitEngine(end.Task),
                log,
                HostOptions.Parse(new[] { "--scan-timeout-seconds=60" }),
                () => throw new InvalidOperationException("snapshot denied"),
                TimeSpan.FromMilliseconds(200));
            var scan = supervised.ScanAsync(new EngineScanRequest { DeviceId = "d" }, new NullSink(), default);

            // The scan lasts until the probe has failed, so a slow computer cannot end it first.
            Assert.Same(log.FirstWarning,
                await Task.WhenAny(log.FirstWarning, Task.Delay(TimeSpan.FromSeconds(30))));
            // Time for two more looks at the scan, in which the warning must not come again.
            await Task.Delay(TimeSpan.FromMilliseconds(600));
            end.SetResult(true);
            await scan;

            Assert.Equal(1, log.Warnings);
        }
        finally
        {
            end.TrySetResult(true);
        }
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
            var scanErr = await Assert.ThrowsAsync<ScanException>(() =>
                scanEngine.ScanAsync(new EngineScanRequest { DeviceId = "wia:a" }, new NullSink(), default));
            Assert.Equal(ScanErrorCategory.DriverFailure, scanErr.Category);
            Assert.True(scanEngine.Abandoned);

            using var capsEngine = new SupervisedEngine(new UncooperativeEngine(release.Task), NullLog.Instance,
                options, () => 0, TimeSpan.FromMilliseconds(100));
            var capsErr = await Assert.ThrowsAsync<ScanException>(() =>
                capsEngine.GetCapabilitiesAsync("wia:a", default));
            Assert.Equal(ScanErrorCategory.DriverFailure, capsErr.Category);
            Assert.True(capsEngine.Abandoned);
        }
        finally
        {
            release.TrySetResult(true);
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task A_page_that_cannot_be_stored_ends_the_scan_with_its_error_whether_the_driver_stops_or_not(
        bool driverStops)
    {
        var release = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var failure = new ScanException(ScanErrorCategory.OutOfResources, "Disk full");
        try
        {
            using var supervised = new SupervisedEngine(new KeepsScanningEngine(driverStops, release.Task),
                NullLog.Instance, new HostOptions(), () => 0, TimeSpan.FromMilliseconds(100));
            // With the driver window no time limit would end this scan.
            var request = new EngineScanRequest { DeviceId = "d", UseDriverUi = true };
            var scan = supervised.ScanAsync(request, new FailingSink(failure), default);
            Assert.Same(scan, await Task.WhenAny(scan, Task.Delay(TimeSpan.FromSeconds(10))));
            Assert.Same(failure, await Assert.ThrowsAsync<ScanException>(() => scan));
            Assert.Equal(!driverStops, supervised.Abandoned);
        }
        finally
        {
            release.TrySetResult(true);
        }
    }

    [Fact]
    public async Task A_driver_window_scan_looks_the_scanner_up_within_the_listing_limit()
    {
        var release = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var engine = new LookupEngine { Lookup = release.Task };
        try
        {
            using var supervised = new SupervisedEngine(engine, NullLog.Instance,
                HostOptions.Parse(new[] { "--list-timeout-seconds=1" }), () => 0, TimeSpan.FromMilliseconds(100));
            var scan = supervised.ScanAsync(new EngineScanRequest { DeviceId = "twain:a", UseDriverUi = true },
                new NullSink(), default);
            Assert.Same(scan, await Task.WhenAny(scan, Task.Delay(TimeSpan.FromSeconds(10))));
            var error = await Assert.ThrowsAsync<ScanException>(() => scan);
            Assert.Equal(ScanErrorCategory.DriverFailure, error.Category);
            Assert.True(supervised.Abandoned);
            Assert.Equal(0, engine.Scans);
        }
        finally
        {
            release.TrySetResult(true);
        }
    }

    [Fact]
    public async Task Once_the_scanner_is_found_a_driver_window_scan_has_no_time_limit()
    {
        var engine = new LookupEngine { ScanTime = TimeSpan.FromMilliseconds(1500) };
        using var supervised = new SupervisedEngine(engine, NullLog.Instance,
            HostOptions.Parse(new[] { "--list-timeout-seconds=1", "--scan-timeout-seconds=1" }), () => 0,
            TimeSpan.FromMilliseconds(100));
        await supervised.ScanAsync(new EngineScanRequest { DeviceId = "twain:a", UseDriverUi = true },
            new NullSink(), default);
        Assert.Equal(new[] { "lookup twain:a", "scan" }, engine.Calls);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task A_listing_that_does_not_stop_answers_with_the_sources_that_finished(bool anyFinished)
    {
        var release = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var finished = new[] { new ScannerDevice("wia:a", "A", ScannerTechnology.Wia) };
        var engine = new LookupEngine { Listing = release.Task, Finished = anyFinished ? finished : null };
        try
        {
            using var supervised = new SupervisedEngine(engine, NullLog.Instance,
                HostOptions.Parse(new[] { "--list-timeout-seconds=1" }), () => 0, TimeSpan.FromMilliseconds(100));
            if (anyFinished)
            {
                Assert.Same(finished, await supervised.ListDevicesAsync(default));
            }
            else
            {
                var error = await Assert.ThrowsAsync<ScanException>(() => supervised.ListDevicesAsync(default));
                Assert.Equal(ScanErrorCategory.DriverFailure, error.Category);
            }
            // Either way the helper has to exit: the engine still runs the listing.
            Assert.True(supervised.Abandoned);
        }
        finally
        {
            release.TrySetResult(true);
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task The_listing_limit_already_holds_the_time_to_stop_which_is_not_waited_for_again(bool lookup)
    {
        // One second to list and one and a half to stop: given up on after 2.5 s, not after 4 s.
        var release = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var engine = new LookupEngine { Listing = release.Task, Lookup = release.Task };
        try
        {
            using var supervised = new SupervisedEngine(engine, NullLog.Instance,
                HostOptions.Parse(new[] { "--list-timeout-seconds=1" }), () => 0, TimeSpan.FromMilliseconds(1500));
            var clock = System.Diagnostics.Stopwatch.StartNew();
            var error = await Assert.ThrowsAsync<ScanException>(() => lookup
                ? supervised.ScanAsync(new EngineScanRequest { DeviceId = "twain:a", UseDriverUi = true },
                    new NullSink(), default)
                : supervised.ListDevicesAsync(default));
            Assert.Equal(ScanErrorCategory.DriverFailure, error.Category);
            Assert.InRange(clock.Elapsed, TimeSpan.FromMilliseconds(2400), TimeSpan.FromMilliseconds(3600));
            Assert.True(supervised.Abandoned);
        }
        finally
        {
            release.TrySetResult(true);
        }
    }

    [Fact]
    public async Task An_engine_that_limits_no_listing_itself_is_stopped_at_the_limit_and_not_given_up_on()
    {
        // Nothing asked this engine to stop before the limit, so it still gets its time to stop.
        using var supervised = new SupervisedEngine(new SlowListEngine(), NullLog.Instance,
            HostOptions.Parse(new[] { "--list-timeout-seconds=1" }), () => 0, TimeSpan.FromMilliseconds(1500));
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var error = await Assert.ThrowsAsync<ScanException>(() => supervised.ListDevicesAsync(default));
        Assert.Equal(ScanErrorCategory.DriverFailure, error.Category);
        Assert.InRange(clock.Elapsed, TimeSpan.FromMilliseconds(900), TimeSpan.FromMilliseconds(2000));
        Assert.False(supervised.Abandoned);
    }

    private static SupervisedEngine Supervise(IScanEngine engine) =>
        new SupervisedEngine(engine, NullLog.Instance, OneSecondScans, () => 0, TimeSpan.FromMilliseconds(500));

    /// <summary>Like the virtual engine with a long delay: lists for ever, but stops when asked to.</summary>
    private sealed class SlowListEngine : IScanEngine
    {
        public async Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel)
        {
            await Task.Delay(Timeout.Infinite, cancel).ConfigureAwait(false);
            return Array.Empty<ScannerDevice>();
        }

        public Task<ScannerInfo> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) => throw new NotSupportedException();
        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel) => throw new NotSupportedException();
        public void Dispose() { }
    }

    private sealed class PageHeartbeatEngine : IScanEngine
    {
        private readonly int _pages;
        private readonly int _delayMs;

        public PageHeartbeatEngine(int pages, int delayMs)
        {
            _pages = pages;
            _delayMs = delayMs;
        }

        public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) => throw new NotSupportedException();
        public Task<ScannerInfo> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) => throw new NotSupportedException();

        public async Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
        {
            for (int i = 0; i < _pages; i++)
            {
                await Task.Delay(_delayMs, cancel).ConfigureAwait(false);
                using var bitmap = new System.Drawing.Bitmap(8, 8);
                using var page = new RawPage(bitmap);
                sink.Page(page);
            }
        }

        public void Dispose() { }
    }

    private sealed class SilentWaitEngine : IScanEngine
    {
        private readonly Func<CancellationToken, Task> _wait;
        public SilentWaitEngine(TimeSpan wait) => _wait = cancel => Task.Delay(wait, cancel);

        /// <summary>A scan that lasts until <paramref name="end"/> does.</summary>
        public SilentWaitEngine(Task end) => _wait = _ => end;
        public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) => throw new NotSupportedException();
        public Task<ScannerInfo> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) => throw new NotSupportedException();
        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel) => _wait(cancel);
        public void Dispose() { }
    }

    private sealed class UncooperativeEngine : IScanEngine
    {
        private readonly Task _release;
        public UncooperativeEngine(Task release) => _release = release;
        public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) => throw new NotSupportedException();
        public async Task<ScannerInfo> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false)
        {
            await _release.ConfigureAwait(false);
            return new ScannerInfo();
        }
        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel) => _release;
        public void Dispose() { }
    }

    /// <summary>Hands on one page and, when storing it fails, goes on as if nothing happened.</summary>
    private sealed class KeepsScanningEngine : IScanEngine
    {
        private readonly bool _stopsWhenCancelled;
        private readonly Task _release;

        public KeepsScanningEngine(bool stopsWhenCancelled, Task release)
        {
            _stopsWhenCancelled = stopsWhenCancelled;
            _release = release;
        }

        public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) => throw new NotSupportedException();
        public Task<ScannerInfo> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) => throw new NotSupportedException();

        public async Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
        {
            try
            {
                using var bitmap = new System.Drawing.Bitmap(8, 8);
                using var page = new RawPage(bitmap);
                sink.Page(page);
            }
            catch (ScanException)
            {
                // Like a driver busy with the next sheet: the error does not reach it.
            }
            if (_stopsWhenCancelled) await Task.Delay(Timeout.Infinite, cancel).ConfigureAwait(false);
            await _release.ConfigureAwait(false);
        }

        public void Dispose() { }
    }

    /// <summary>An engine with sources: a scanner may have to be looked up, and a listing may be partial.</summary>
    private sealed class LookupEngine : IScanEngine, IScanSources
    {
        public Task Lookup = Task.CompletedTask;
        public Task? Listing;
        public IReadOnlyList<ScannerDevice>? Finished;
        public TimeSpan ScanTime;
        public TimeSpan CapsTime;
        public int Scans;
        public List<string> Calls { get; } = new();

        public async Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel)
        {
            await Listing!.ConfigureAwait(false);
            return Array.Empty<ScannerDevice>();
        }

        public async Task<ScannerInfo> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false)
        {
            Calls.Add("caps");
            await Task.Delay(CapsTime, cancel).ConfigureAwait(false);
            return new ScannerInfo();
        }

        public Task FindDeviceAsync(string deviceId, CancellationToken cancel)
        {
            Calls.Add("lookup " + deviceId);
            return Lookup;
        }

        public IReadOnlyList<ScannerDevice>? ListedSoFar() => Finished;

        public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
        {
            Scans++;
            Calls.Add("scan");
            return Task.Delay(ScanTime, cancel);
        }

        public void Dispose() { }
    }

    private sealed class FailingSink : IScanSink
    {
        private readonly Exception _failure;
        public FailingSink(Exception failure) => _failure = failure;
        public void Progress(int pageIndex, double fraction) { }
        public void Page(RawPage page) => throw _failure;
    }

    private sealed class CountingWarnLog : ILog
    {
        private readonly TaskCompletionSource<bool> _first =
            new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);

        public int Warnings;

        /// <summary>Ends with the first warning.</summary>
        public Task FirstWarning => _first.Task;

        public void Debug(string message) { }
        public void Info(string message) { }

        public void Warn(string message)
        {
            Interlocked.Increment(ref Warnings);
            _first.TrySetResult(true);
        }

        public void Error(string message, Exception? exception = null) { }
    }

    /// <summary>Reports progress every 50 ms for a while, moving it by <c>step</c> each time.</summary>
    private sealed class ProgressEngine : IScanEngine
    {
        private readonly double _step;
        private readonly System.Diagnostics.Stopwatch _clock = new();

        public ProgressEngine(double step) => _step = step;

        private static readonly TimeSpan RunTime = TimeSpan.FromSeconds(2.5);

        public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) =>
            throw new NotSupportedException();

        public Task<ScannerInfo> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) =>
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

        public void Page(RawPage page)
        {
        }
    }
}
