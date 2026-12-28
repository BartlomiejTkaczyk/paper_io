using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.Linq;
using System.Runtime.ExceptionServices;
using System.Threading;
using System.Threading.Tasks;
using NAPS2.Scan;
using PaperIo.Host.Imaging;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;

namespace PaperIo.Host.Engines.Naps2;

/// <summary>All operations, including implicit TWAIN refreshes, run under the host's engine gate.</summary>
internal sealed class Naps2Engine : IScanEngine, IScanSources
{
    private static readonly TimeSpan CacheLifetime = TimeSpan.FromMinutes(5);
    private readonly Dictionary<string, (ScannerCapabilities Caps, Stopwatch Age)> _caps = new();
    private readonly ILog _log;
    private readonly INaps2Backend _backend;
    private readonly TwainDriverCatalog _twainDrivers;
    private readonly TimeSpan _listTimeout;
    private readonly bool _preferTwain64;

    // The sources of the listing that is running. Read by the supervisor when one does not stop.
    private volatile Task<DeviceListing?>[]? _listing;

    /// <param name="listTimeout">How long each source (TWAIN x86, TWAIN x64, WIA) may take to list.</param>
    public Naps2Engine(ILog log, bool preferTwain64 = false, TimeSpan? listTimeout = null)
        : this(log, new Naps2Backend(log), preferTwain64, listTimeout) { }

    internal Naps2Engine(ILog log, INaps2Backend backend, bool preferTwain64 = false, TimeSpan? listTimeout = null)
    {
        _log = log;
        _backend = backend;
        _preferTwain64 = preferTwain64;
        _twainDrivers = new TwainDriverCatalog(preferTwain64);
        _listTimeout = listTimeout ?? HostOptions.DefaultListTimeout;
    }

    public Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel) =>
        DiscoverAsync(true, cancel);

    public Task FindDeviceAsync(string deviceId, CancellationToken cancel) => ResolveAsync(deviceId, cancel);

    public IReadOnlyList<ScannerDevice>? ListedSoFar()
    {
        var sources = _listing;
        if (sources == null) return null;
        // A source that has not finished counts as failed, like one that ran out of time.
        var listings = sources.Select(source => source.Status == TaskStatus.RanToCompletion
            ? source.Result
            : DeviceListing.Failed(new ScanException(ScanErrorCategory.DriverFailure,
                "The source did not stop listing its scanners."))).ToArray();
        if (DeviceListing.ErrorIfAllFailed(listings) != null) return null;
        // The catalog stays as it is: the listing it would follow is still running.
        return DeviceListBuilder.Build(Devices(listings[0]), Devices(listings[1]), Devices(listings[2]),
            _preferTwain64).Devices;
    }

    private static IReadOnlyList<RawDevice> Devices(DeviceListing? listing) =>
        listing?.Devices ?? Array.Empty<RawDevice>();

    private async Task<IReadOnlyList<ScannerDevice>> DiscoverAsync(bool includeWia, CancellationToken cancel)
    {
        cancel.ThrowIfCancellationRequested();
        var workers = _backend.Workers;
        // Each source starts on a thread of its own: one that blocks must not keep the others
        // from starting, or there would be nothing to answer with when it never returns.
        var sources = new[]
        {
            Task.Run(() => ListAsync("TWAIN x86", workers.HasFlag(TwainWorkers.X86), Driver.Twain, TwainDsm.New, cancel)),
            Task.Run(() => ListAsync("TWAIN x64", workers.HasFlag(TwainWorkers.X64), Driver.Twain, TwainDsm.NewX64, cancel)),
            Task.Run(() => ListAsync("WIA", includeWia, Driver.Wia, default, cancel)),
        };
        _listing = sources;

        DeviceListing?[] results;
        try
        {
            // Always join all SDK calls before releasing the engine gate, even on cancellation.
            results = await Task.WhenAll(sources).ConfigureAwait(false);
        }
        finally
        {
            _listing = null;
        }
        cancel.ThrowIfCancellationRequested();
        var devices = _twainDrivers.Update(results[0], results[1], results[2]);
        // A TWAIN id may now point to a different architecture, even after a partial listing.
        // A WIA id always names the same device, so what was read for it stays valid.
        foreach (var id in _caps.Keys.Where(IsTwainId).ToList()) _caps.Remove(id);
        var error = DeviceListing.ErrorIfAllFailed(results);
        if (error != null)
            throw ErrorMapper.Map(error, workers == TwainWorkers.None ? ScannerTechnology.Wia : ScannerTechnology.Twain);
        return devices;
    }

    private async Task<DeviceListing?> ListAsync(string label, bool enabled, Driver driver, TwainDsm dsm,
        CancellationToken cancel)
    {
        if (!enabled) return null;
        // Each source has its own limit: one that does not answer leaves the others' devices.
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        limit.CancelAfter(_listTimeout);
        try
        {
            cancel.ThrowIfCancellationRequested();
            var options = new ScanOptions { Driver = driver };
            options.TwainOptions.Dsm = dsm;
            var devices = await _backend.ListAsync(options, limit.Token).ConfigureAwait(false);
            cancel.ThrowIfCancellationRequested();
            // The worker adapter ends a cancelled listing quietly, with what it had so far.
            if (limit.IsCancellationRequested) return TimedOut(label);
            _log.Info($"{label}: {devices.Count} device(s).");
            return DeviceListing.Of(devices);
        }
        catch (Exception e)
        {
            cancel.ThrowIfCancellationRequested();
            if (limit.IsCancellationRequested) return TimedOut(label);
            _log.Error($"{label}: listing failed.", e);
            return DeviceListing.Failed(e);
        }
    }

    /// <summary>A listing cut short is a failed one, so its drivers are not taken to be absent.</summary>
    private DeviceListing TimedOut(string label)
    {
        var error = new ScanException(ScanErrorCategory.DriverFailure, string.Format(
            CultureInfo.InvariantCulture, "{0} did not list its scanners within {1} s.", label,
            _listTimeout.TotalSeconds));
        _log.Error(error.Message);
        return DeviceListing.Failed(error);
    }

    public async Task<ScannerCapabilities> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false)
    {
        var device = await ResolveAsync(deviceId, cancel).ConfigureAwait(false);
        if (allowCached && _caps.TryGetValue(deviceId, out var cached) && cached.Age.Elapsed < CacheLifetime)
            return cached.Caps;

        // A failed explicit refresh must not resurrect the previous capabilities.
        _caps.Remove(deviceId);
        try
        {
            var caps = await _backend.GetCapsAsync(OptionsMapper.ForDevice(device), cancel).ConfigureAwait(false);
            cancel.ThrowIfCancellationRequested();
            var result = CapsMapper.Map(caps ?? new ScanCaps());
            if (result.PaperSources != null) _caps[deviceId] = (result, Stopwatch.StartNew());
            return result;
        }
        catch (Exception e)
        {
            // A cancellation nobody asked for is a failure of the driver, like any other error.
            cancel.ThrowIfCancellationRequested();
            throw ErrorMapper.Map(e, device.Technology);
        }
    }

    public async Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
    {
        var device = await ResolveAsync(request.DeviceId, cancel).ConfigureAwait(false);
        var options = OptionsMapper.ForScan(request, device);
        using var abort = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        bool keepColor = !request.UseDriverUi && request.ColorMode == ColorMode.Color;
        ExceptionDispatchInfo? failure = null;

        void Page(Func<Bitmap> render)
        {
            if (abort.IsCancellationRequested || failure != null) return;
            try
            {
                using var page = RenderPage(render(), keepColor);
                if (!abort.IsCancellationRequested) sink.Page(page);
            }
            catch (Exception e)
            {
                // Preserve the storage error even if the SDK subsequently throws on cancellation.
                failure = ExceptionDispatchInfo.Capture(e);
                abort.Cancel();
            }
        }

        void Progress(int index, double fraction)
        {
            try { sink.Progress(Math.Max(0, index), fraction); }
            catch (Exception e) { _log.Debug("Progress could not be reported: " + e.Message); }
        }

        try
        {
            await _backend.ScanAsync(options, Page, Progress, abort.Token).ConfigureAwait(false);
        }
        catch (Exception e)
        {
            failure?.Throw();
            cancel.ThrowIfCancellationRequested();
            // What is left was not asked for, a cancellation included: only the client's cancel
            // may end a scan as cancelled.
            throw ErrorMapper.Map(e, device.Technology);
        }
        failure?.Throw();
        cancel.ThrowIfCancellationRequested();
    }

    // Takes ownership of the bitmap. Only the bitmap returned to RawPage survives this call.
    private static RawPage RenderPage(Bitmap rendered, bool keepColor)
    {
        Bitmap? owned = rendered;
        try
        {
            if (!keepColor && GrayscaleConverter.TryToGray8(rendered) is { } gray)
            {
                owned = gray;
                rendered.Dispose();
            }
            var page = new RawPage(owned);
            owned = null;
            return page;
        }
        finally { owned?.Dispose(); }
    }

    private async Task<Naps2Device> ResolveAsync(string deviceId, CancellationToken cancel)
    {
        cancel.ThrowIfCancellationRequested();
        if (deviceId.StartsWith(DeviceListBuilder.WiaPrefix, StringComparison.Ordinal))
            return new Naps2Device(Driver.Wia, deviceId.Substring(DeviceListBuilder.WiaPrefix.Length), false);
        if (!deviceId.StartsWith(DeviceListBuilder.TwainPrefix, StringComparison.Ordinal))
            throw new ScanException(ScanErrorCategory.DeviceUnavailable, $"Unknown scanner id '{deviceId}'.");
        if (_backend.Workers == TwainWorkers.None)
            throw new ScanException(ScanErrorCategory.DriverFailure, "No TWAIN worker is available.");

        string name = deviceId.Substring(DeviceListBuilder.TwainPrefix.Length);
        if (!_twainDrivers.TryResolve(name, out bool is64Bit))
        {
            await DiscoverAsync(false, cancel).ConfigureAwait(false);
            if (!_twainDrivers.TryResolve(name, out is64Bit))
            {
                if (_twainDrivers.Error != null) throw ErrorMapper.Map(_twainDrivers.Error, ScannerTechnology.Twain);
                throw new ScanException(ScanErrorCategory.DeviceUnavailable, $"There is no TWAIN driver named '{name}'.");
            }
        }
        return new Naps2Device(Driver.Twain, name, is64Bit);
    }

    private static bool IsTwainId(string deviceId) =>
        deviceId.StartsWith(DeviceListBuilder.TwainPrefix, StringComparison.Ordinal);

    public void Dispose() => _backend.Dispose();
}
