using System;
using System.Collections.Generic;
using System.Collections.Immutable;
using System.Drawing;
using PixelFormat = System.Drawing.Imaging.PixelFormat;
using System.Threading;
using System.Threading.Tasks;
using Grpc.Core;
using NAPS2.Scan;
using PaperIo.Host.Engines;
using PaperIo.Host.Engines.Naps2;
using PaperIo.Host.Logging;
using PaperIo.Host.Scanning;
using Xunit;

namespace PaperIo.Host.Tests;

public sealed class Naps2EngineTests
{
    private const string Id = "twain:A";
    private readonly Backend _sdk = new();

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Changing_the_driver_invalidates_cached_capabilities(bool explicitListing)
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        var before = await engine.GetCapabilitiesAsync(Id, default);
        Assert.Equal(300, Assert.Single(before.Feeder!.Resolutions!));
        Assert.Same(before, await engine.GetCapabilitiesAsync(Id, default, allowCached: true));
        Assert.Equal(1, _sdk.Queries);

        _sdk.Fail32 = true;
        if (explicitListing) await engine.ListDevicesAsync(default);
        else await engine.GetCapabilitiesAsync("twain:B", default);
        var after = await engine.GetCapabilitiesAsync(Id, default, allowCached: true);
        Assert.Equal(600, Assert.Single(after.Feeder!.Resolutions!));
        Assert.Equal(explicitListing ? 2 : 3, _sdk.Queries);
    }

    [Fact]
    public async Task A_twain_refresh_keeps_what_was_read_for_wia_scanners()
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        var wia = await engine.GetCapabilitiesAsync("wia:A", default);
        await engine.ListDevicesAsync(default);
        Assert.Same(wia, await engine.GetCapabilitiesAsync("wia:A", default, allowCached: true));
        Assert.Equal(1, _sdk.Queries);

        await engine.GetCapabilitiesAsync(Id, default);
        await engine.ListDevicesAsync(default);
        await engine.GetCapabilitiesAsync(Id, default, allowCached: true);
        Assert.Equal(3, _sdk.Queries);
    }

    [Fact]
    public async Task Failed_refresh_does_not_restore_stale_capabilities()
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        await engine.GetCapabilitiesAsync(Id, default);
        _sdk.FailCaps = true;
        await Assert.ThrowsAsync<ScanFailureException>(() => engine.GetCapabilitiesAsync(Id, default));
        await Assert.ThrowsAsync<ScanFailureException>(() => engine.GetCapabilitiesAsync(Id, default, true));
    }

    [Fact]
    public async Task Missing_x86_does_not_hide_x64_or_attempt_x86()
    {
        _sdk.Workers = TwainWorkers.X64;
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        Assert.Equal(Id, Assert.Single(await engine.ListDevicesAsync(default)).Id);
        Assert.Equal(0, _sdk.Calls32);
        Assert.Equal(600, Assert.Single((await engine.GetCapabilitiesAsync(Id, default)).Feeder!.Resolutions!));
    }

    [Fact]
    public async Task No_twain_workers_still_allows_wia_and_never_opens_twain_locally()
    {
        _sdk.Workers = TwainWorkers.None;
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        Assert.Empty(await engine.ListDevicesAsync(default));
        Assert.NotNull(await engine.GetCapabilitiesAsync("wia:A", default));
        var error = await Assert.ThrowsAsync<ScanFailureException>(() => engine.GetCapabilitiesAsync(Id, default));
        Assert.Equal(ErrorCategory.DriverFailure, error.Category);
        Assert.Equal(0, _sdk.Calls32);
    }

    [Fact]
    public async Task Already_cancelled_operations_do_not_enter_the_sdk()
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        var token = new CancellationToken(true);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => engine.ListDevicesAsync(token));
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => engine.GetCapabilitiesAsync(Id, token));
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => engine.ScanAsync(Request(), new Sink(), token));
        Assert.Equal(0, _sdk.Listings);
        Assert.Equal(0, _sdk.Queries);
    }

    [Fact]
    public async Task Cancellation_during_discovery_does_not_publish_a_partial_catalog()
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        using var cancel = new CancellationTokenSource();
        _sdk.OnList = cancel.Cancel;
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => engine.ListDevicesAsync(cancel.Token));
        _sdk.OnList = null;
        _sdk.Fail32 = true;
        Assert.Equal(600, Assert.Single((await engine.GetCapabilitiesAsync(Id, default)).Feeder!.Resolutions!));
    }

    [Fact]
    public async Task A_source_that_does_not_answer_in_time_leaves_the_others_listed()
    {
        _sdk.Wait = (options, token) =>
            options.Driver == Driver.Wia ? Task.Delay(Timeout.Infinite, token) : Task.CompletedTask;
        using var engine = new Naps2Engine(NullLog.Instance, _sdk, listTimeout: TimeSpan.FromMilliseconds(100));
        Assert.Equal(Id, Assert.Single(await engine.ListDevicesAsync(default)).Id);
    }

    [Fact]
    public async Task A_twain_listing_cut_short_counts_as_failed()
    {
        // Like the worker adapter: a cancelled listing returns quietly, with what it had so far.
        _sdk.Wait = async (options, token) =>
        {
            if (options.Driver != Driver.Twain || options.TwainOptions.Dsm != TwainDsm.New) return;
            try { await Task.Delay(Timeout.Infinite, token); }
            catch (OperationCanceledException) { }
        };
        using var engine = new Naps2Engine(NullLog.Instance, _sdk, listTimeout: TimeSpan.FromMilliseconds(100));
        await engine.ListDevicesAsync(default);
        // The 32-bit list does not count, so A is served by its 64-bit driver.
        Assert.Equal(600, Assert.Single((await engine.GetCapabilitiesAsync(Id, default)).Feeder!.Resolutions!));
    }

    [Fact]
    public async Task When_no_source_answers_in_time_the_listing_is_a_driver_failure()
    {
        _sdk.Wait = (_, token) => Task.Delay(Timeout.Infinite, token);
        using var engine = new Naps2Engine(NullLog.Instance, _sdk, listTimeout: TimeSpan.FromMilliseconds(100));
        var error = await Assert.ThrowsAsync<ScanFailureException>(() => engine.ListDevicesAsync(default));
        Assert.Equal(ErrorCategory.DriverFailure, error.Category);
        Assert.Contains("did not list its scanners", error.Message);
    }

    [Fact]
    public async Task A_source_that_never_returns_leaves_the_others_listed_and_the_engine_abandoned()
    {
        // The first source blocks its caller and ignores cancellation, like a driver stuck in a
        // native call. The 32-bit list does not count then, so A comes from its 64-bit driver.
        var blocked = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        _sdk.Wait = (options, _) =>
        {
            if (IsTwain32(options)) blocked.Task.GetAwaiter().GetResult();
            return Task.CompletedTask;
        };
        var naps2 = new Naps2Engine(NullLog.Instance, _sdk, listTimeout: TimeSpan.FromMilliseconds(100));
        using var engine = new SupervisedEngine(naps2, NullLog.Instance,
            HostOptions.Parse(new[] { "--list-timeout-seconds=1" }), grace: TimeSpan.FromMilliseconds(100));
        try
        {
            var listing = engine.ListDevicesAsync(default);
            Assert.Same(listing, await Task.WhenAny(listing, Task.Delay(TimeSpan.FromSeconds(10))));
            Assert.Equal(Id, Assert.Single(await listing).Id);
            Assert.True(engine.Abandoned);
        }
        finally { blocked.TrySetResult(true); }
    }

    [Fact]
    public async Task A_source_that_answers_after_its_time_to_stop_does_not_cost_the_others_their_scanners()
    {
        // The 32-bit list ignores cancellation and comes 200 ms after the supervisor's limit of
        // 1 s to list and 400 ms to stop. By then the answer is what the other sources gave.
        _sdk.Wait = (options, _) => IsTwain32(options) ? Task.Delay(1600) : Task.CompletedTask;
        var naps2 = new Naps2Engine(NullLog.Instance, _sdk, listTimeout: TimeSpan.FromMilliseconds(100));
        using var engine = new SupervisedEngine(naps2, NullLog.Instance,
            HostOptions.Parse(new[] { "--list-timeout-seconds=1" }), grace: TimeSpan.FromMilliseconds(400));
        Assert.Equal(Id, Assert.Single(await engine.ListDevicesAsync(default)).Id);
        Assert.True(engine.Abandoned);
    }

    [Fact]
    public async Task Nothing_is_listed_so_far_once_a_listing_is_over()
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        Assert.Null(engine.ListedSoFar());
        await engine.ListDevicesAsync(default);
        Assert.Null(engine.ListedSoFar());
    }

    [Fact]
    public async Task A_driver_window_scan_does_not_wait_forever_for_the_listing_its_twain_id_needs()
    {
        var blocked = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        _sdk.Wait = (options, _) => IsTwain32(options) ? blocked.Task : Task.CompletedTask;
        bool scanned = false;
        _sdk.Scan = (_, _) =>
        {
            scanned = true;
            return Task.CompletedTask;
        };
        var naps2 = new Naps2Engine(NullLog.Instance, _sdk, listTimeout: TimeSpan.FromMilliseconds(100));
        using var engine = new SupervisedEngine(naps2, NullLog.Instance,
            HostOptions.Parse(new[] { "--list-timeout-seconds=1" }), grace: TimeSpan.FromMilliseconds(100));
        try
        {
            var scan = engine.ScanAsync(new EngineScanRequest { DeviceId = Id, UseDriverUi = true }, new Sink(), default);
            Assert.Same(scan, await Task.WhenAny(scan, Task.Delay(TimeSpan.FromSeconds(10))));
            var error = await Assert.ThrowsAsync<ScanFailureException>(() => scan);
            Assert.Equal(ErrorCategory.DriverFailure, error.Category);
            Assert.True(engine.Abandoned);
            Assert.False(scanned);
        }
        finally { blocked.TrySetResult(true); }
    }

    [Fact]
    public async Task A_cancellation_nobody_asked_for_is_a_driver_failure_not_a_cancelled_scan()
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        _sdk.Scan = (_, _) => throw new TaskCanceledException();
        var scanError = await Assert.ThrowsAsync<ScanFailureException>(
            () => engine.ScanAsync(Request(), new Sink(), default));
        Assert.Equal(ErrorCategory.DriverFailure, scanError.Category);

        _sdk.FailCaps = true;
        _sdk.FailCapsWith = new OperationCanceledException();
        var capsError = await Assert.ThrowsAsync<ScanFailureException>(() => engine.GetCapabilitiesAsync(Id, default));
        Assert.Equal(ErrorCategory.DriverFailure, capsError.Category);
    }

    [Theory]
    [InlineData(ColorMode.Grayscale, PixelFormat.Format8bppIndexed)]
    [InlineData(ColorMode.Color, PixelFormat.Format24bppRgb)]
    public async Task Pages_are_stored_in_order_and_released_before_the_next_render(ColorMode mode, PixelFormat format)
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        var sink = new Sink();
        _sdk.Scan = (page, _) =>
        {
            for (int i = 0; i < 200; i++)
            {
                page(Bitmap);
                Assert.Equal(i + 1, sink.Count);
                Assert.Equal(format, sink.Format);
                Assert.Throws<ArgumentException>(() => sink.Last!.Width);
            }
            return Task.CompletedTask;
        };
        var request = Request();
        request.ColorMode = mode;
        await engine.ScanAsync(request, sink, default);
    }

    [Fact]
    public async Task Write_failure_cancels_the_producer_and_preserves_the_original_exception()
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        var failure = new ScanFailureException(ErrorCategory.OutOfResources, "Disk full");
        var sink = new Sink { OnPage = () => throw failure };
        bool cancelled = false, renderedAgain = false;
        _sdk.Scan = (page, token) =>
        {
            page(Bitmap);
            cancelled = token.IsCancellationRequested;
            page(() => { renderedAgain = true; return Bitmap(); });
            throw new OperationCanceledException(token);
        };
        Assert.Same(failure, await Assert.ThrowsAsync<ScanFailureException>(
            () => engine.ScanAsync(Request(), sink, default)));
        Assert.True(cancelled);
        Assert.False(renderedAgain);
    }

    [Fact]
    public async Task Cancellation_during_storage_drops_subsequent_pages()
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        using var cancel = new CancellationTokenSource();
        var sink = new Sink { OnPage = cancel.Cancel };
        _sdk.Scan = (page, _) =>
        {
            page(Bitmap);
            page(Bitmap);
            return Task.CompletedTask;
        };
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => engine.ScanAsync(Request(), sink, cancel.Token));
        Assert.Equal(1, sink.Count);
    }

    [Fact]
    public async Task Over_budget_scan_is_stopped_and_classified_as_out_of_resources()
    {
        _sdk.Scan = (_, token) => Task.Delay(Timeout.Infinite, token);
        using var engine = new SupervisedEngine(new Naps2Engine(NullLog.Instance, _sdk), NullLog.Instance,
            new HostOptions(), () => long.MaxValue);
        var error = await Assert.ThrowsAsync<ScanFailureException>(() => engine.ScanAsync(Request(), new Sink(), default));
        Assert.Equal(ErrorCategory.OutOfResources, error.Category);
        Assert.False(engine.Abandoned);
    }

    [Fact]
    public async Task Uncooperative_listing_cannot_release_the_context_for_another_call()
    {
        var blocked = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var entered = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        _sdk.OnList = () => { entered.TrySetResult(true); blocked.Task.GetAwaiter().GetResult(); };
        using var engine = new SupervisedEngine(new Naps2Engine(NullLog.Instance, _sdk), NullLog.Instance,
            new HostOptions(), grace: TimeSpan.FromMilliseconds(50));
        using var cancel = new CancellationTokenSource();
        try
        {
            var task = engine.ListDevicesAsync(cancel.Token);
            Assert.Same(entered.Task, await Task.WhenAny(entered.Task, Task.Delay(5000)));
            cancel.Cancel();
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => task);
            Assert.True(engine.Abandoned);
            await Assert.ThrowsAsync<InvalidOperationException>(() => engine.ListDevicesAsync(default));
        }
        finally { blocked.TrySetResult(true); }
    }

    [Fact]
    public async Task Unknown_capabilities_are_not_cached()
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        _sdk.EmptyCaps = true;
        var unknown = await engine.GetCapabilitiesAsync("wia:A", default);
        Assert.Null(unknown.PaperSources);
        Assert.Equal(1, _sdk.Queries);

        _sdk.EmptyCaps = false;
        var fresh = await engine.GetCapabilitiesAsync("wia:A", default, allowCached: true);
        Assert.NotNull(fresh.PaperSources);
        Assert.Equal(2, _sdk.Queries);

        Assert.Same(fresh, await engine.GetCapabilitiesAsync("wia:A", default, allowCached: true));
        Assert.Equal(2, _sdk.Queries);
    }

    [Fact]
    public async Task Resolving_a_twain_id_skips_wia_and_distinguishes_worker_failure_from_missing_device()
    {
        using (var clean = new Naps2Engine(NullLog.Instance, _sdk))
        {
            var badPrefix = await Assert.ThrowsAsync<ScanFailureException>(
                () => clean.GetCapabilitiesAsync("escl:scanner", default));
            Assert.Equal(ErrorCategory.DeviceUnavailable, badPrefix.Category);
            Assert.Equal(0, _sdk.Listings);

            var missing = await Assert.ThrowsAsync<ScanFailureException>(
                () => clean.GetCapabilitiesAsync("twain:NoSuch", default));
            Assert.Equal(ErrorCategory.DeviceUnavailable, missing.Category);
            Assert.Equal(0, _sdk.WiaListings);
        }

        _sdk.Fail32 = true;
        _sdk.Fail32With = new RpcException(new Status(StatusCode.Unavailable, "x86 worker gone"));
        using var broken32 = new Naps2Engine(NullLog.Instance, _sdk);
        var workerErr = await Assert.ThrowsAsync<ScanFailureException>(
            () => broken32.GetCapabilitiesAsync("twain:Only32", default));
        Assert.Equal(ErrorCategory.DriverFailure, workerErr.Category);
        Assert.Equal(0, _sdk.WiaListings);
    }

    [Fact]
    public async Task Driver_window_scan_converts_grey_bitmaps_and_clamps_negative_progress_index()
    {
        using var engine = new Naps2Engine(NullLog.Instance, _sdk);
        var sink = new Sink();
        _sdk.ScanWithProgress = (page, progress, _) =>
        {
            progress(-2, 0.4);
            page(Bitmap); // 24-bit all-black (grey) pixels -> converted to 8-bit greyscale
            page(() =>
            {
                var coloured = Bitmap();
                coloured.SetPixel(1, 1, Color.FromArgb(10, 20, 30));
                return coloured;
            });
            return Task.CompletedTask;
        };

        await engine.ScanAsync(new EngineScanRequest { DeviceId = "wia:A", UseDriverUi = true }, sink, default);
        Assert.Equal(0, sink.LastProgressIndex);
        Assert.Equal(new[] { PixelFormat.Format8bppIndexed, PixelFormat.Format24bppRgb }, sink.Formats);
    }

    private static EngineScanRequest Request() => new() { DeviceId = Id, Resolution = 300 };

    private static bool IsTwain32(ScanOptions options) =>
        options.Driver == Driver.Twain && options.TwainOptions.Dsm == TwainDsm.New;

    private static Bitmap Bitmap()
    {
        var bitmap = new Bitmap(24, 24, PixelFormat.Format24bppRgb);
        bitmap.SetResolution(300, 300);
        return bitmap;
    }

    private sealed class Sink : IScanSink
    {
        public Bitmap? Last;
        public PixelFormat Format;
        public List<PixelFormat> Formats { get; } = new();
        public int LastProgressIndex = -1;
        public int Count;
        public Action? OnPage;
        public void Progress(int pageIndex, double fraction) => LastProgressIndex = pageIndex;
        public void Page(ScannedPage page)
        {
            Last = page.Image;
            Format = Last.PixelFormat;
            Formats.Add(Format);
            Count++;
            OnPage?.Invoke();
        }
    }

    private sealed class Backend : INaps2Backend
    {
        public TwainWorkers Workers { get; set; } = TwainWorkers.X86 | TwainWorkers.X64;
        public bool Fail32, FailCaps, EmptyCaps;
        public Exception? Fail32With, FailCapsWith;
        public int Queries, Listings, Calls32, WiaListings;
        public Action? OnList;
        public Func<ScanOptions, CancellationToken, Task>? Wait;
        public Func<Action<Func<Bitmap>>, CancellationToken, Task>? Scan;
        public Func<Action<Func<Bitmap>>, Action<int, double>, CancellationToken, Task>? ScanWithProgress;

        public async Task<IReadOnlyList<RawDevice>> ListAsync(ScanOptions options, CancellationToken cancel)
        {
            Interlocked.Increment(ref Listings);
            if (options.Driver == Driver.Wia) Interlocked.Increment(ref WiaListings);
            OnList?.Invoke();
            if (Wait != null) await Wait(options, cancel);
            var devices = new List<RawDevice>();
            if (options.Driver == Driver.Twain)
            {
                if (options.TwainOptions.Dsm == TwainDsm.New)
                {
                    Calls32++;
                    if (Fail32) throw Fail32With ?? new InvalidOperationException("x86 failed");
                }
                devices.Add(new RawDevice("A", "A"));
                if (Fail32) devices.Add(new RawDevice("B", "B"));
            }
            return devices;
        }

        public Task<ScanCaps?> GetCapsAsync(ScanOptions options, CancellationToken cancel)
        {
            Queries++;
            if (FailCaps) throw FailCapsWith ?? new InvalidOperationException("query failed");
            if (EmptyCaps) return Task.FromResult<ScanCaps?>(new ScanCaps());
            int dpi = options.TwainOptions.Dsm == TwainDsm.NewX64 ? 600 : 300;
            return Task.FromResult<ScanCaps?>(new ScanCaps
            {
                PaperSourceCaps = new PaperSourceCaps { SupportsFeeder = true },
                FeederCaps = new PerSourceCaps { DpiCaps = new DpiCaps { Values = ImmutableList.Create(dpi) } }
            });
        }

        public Task ScanAsync(ScanOptions options, Action<Func<Bitmap>> page, Action<int, double> progress,
            CancellationToken cancel) =>
            ScanWithProgress != null ? ScanWithProgress(page, progress, cancel) : Scan!(page, cancel);

        public void Dispose() { }
    }
}
