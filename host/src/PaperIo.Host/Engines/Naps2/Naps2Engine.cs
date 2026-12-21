using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.ExceptionServices;
using System.Threading;
using System.Threading.Tasks;
using NAPS2.Images.Gdi;
using NAPS2.Scan;
using PaperIo.Host.Imaging;
using PaperIo.Host.Logging;

namespace PaperIo.Host.Engines.Naps2;

/// <summary>
/// The scan engine built on NAPS2.Sdk. The only place that uses the library; what it does for
/// each technology is described in docs/twain.md and docs/wia.md.
/// </summary>
internal sealed class Naps2Engine : IScanEngine
{
    private readonly ILog _log;
    private readonly ScanningContext _context;
    private readonly bool _twain64Available;
    private readonly bool _preferTwain64;

    /// <summary>TWAIN driver name to "is it the 64-bit driver", from the last listing.</summary>
    private Dictionary<string, bool>? _twainDrivers;

    public Naps2Engine(ILog log, bool preferTwain64 = false)
    {
        _log = log;
        _preferTwain64 = preferTwain64;
        _context = new ScanningContext(new GdiImageContext()) { Logger = new Naps2Logger(log) };
        _twain64Available = Naps2Workers.SetUp(_context, log);
    }

    public async Task<IReadOnlyList<DeviceInfo>> ListDevicesAsync(CancellationToken cancel)
    {
        var twain32 = ListAsync("TWAIN (32-bit drivers)", TwainOptions(false));
        var twain64 = _twain64Available
            ? ListAsync("TWAIN (64-bit drivers)", TwainOptions(true))
            : Task.FromResult(Listing.Empty);
        var wia = ListAsync("WIA", new ScanOptions { Driver = Driver.Wia });
        var all = await Task.WhenAll(twain32, twain64, wia).ConfigureAwait(false);

        // One technology failing must not hide the scanners of the other.
        if (all.All(l => l.Error != null)) throw ErrorMapper.Map(all[0].Error!, Technology.Twain);

        var merged = DeviceListBuilder.Build(all[0].Devices, all[1].Devices, all[2].Devices, _preferTwain64);
        if (all[0].Error == null && all[1].Error == null) _twainDrivers = merged.TwainIs64Bit;
        return merged.Devices;
    }

    public async Task<DeviceCaps> GetCapabilitiesAsync(string deviceId, CancellationToken cancel)
    {
        var device = await ResolveAsync(deviceId).ConfigureAwait(false);
        try
        {
            var caps = await new ScanController(_context)
                .GetCaps(OptionsMapper.ForDevice(device), cancel).ConfigureAwait(false);
            return CapsMapper.Map(caps ?? new ScanCaps());
        }
        catch (Exception e) when (!(e is OperationCanceledException))
        {
            throw ErrorMapper.Map(e, device.Technology);
        }
    }

    public async Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
    {
        var device = await ResolveAsync(request.DeviceId).ConfigureAwait(false);
        var options = OptionsMapper.ForScan(request, device);
        var controller = new ScanController(_context);

        // The library hands pages over through an unbounded queue. Holding its page callback until
        // the page is stored keeps the driver from running ahead, so only one page is in memory.
        using var abort = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        using var stored = new SemaphoreSlim(0);
        controller.PageProgress += (_, e) => Report(sink, e.PageNumber - 1, e.Progress);
        controller.PageEnd += (_, _) =>
        {
            try
            {
                stored.Wait(abort.Token);
            }
            catch (OperationCanceledException)
            {
            }
        };

        bool keepColor = !request.UseDriverUi && request.ColorMode == ColorMode.Color;
        Exception? sinkError = null;
        try
        {
            await foreach (var image in controller.Scan(options, abort.Token).ConfigureAwait(false))
            {
                using (image)
                {
                    if (sinkError == null)
                    {
                        try
                        {
                            using var rendered = image.RenderToBitmap();
                            // The library keeps greyscale scans in 24-bit bitmaps. When colour was
                            // asked for, the page stays 24-bit whatever is on it.
                            using var gray = keepColor ? null : GrayscaleConverter.TryToGray8(rendered);
                            using var page = new ScannedPage(gray ?? rendered);
                            sink.Page(page);
                        }
                        catch (Exception e)
                        {
                            // Storing the page failed: stop the scanner, then report that failure.
                            sinkError = e;
                            abort.Cancel();
                        }
                    }
                }
                stored.Release();
            }
        }
        catch (Exception e) when (sinkError == null)
        {
            if (e is OperationCanceledException || cancel.IsCancellationRequested)
                throw new OperationCanceledException(cancel);
            throw ErrorMapper.Map(e, device.Technology);
        }
        catch (Exception e)
        {
            _log.Debug("Scan ended with an error after a page could not be stored: " + e.Message);
        }

        if (sinkError != null) ExceptionDispatchInfo.Capture(sinkError).Throw();
        // On cancellation the library just stops producing pages.
        cancel.ThrowIfCancellationRequested();
    }

    public void Dispose() => _context.Dispose();

    private void Report(IScanSink sink, int pageIndex, double fraction)
    {
        try
        {
            sink.Progress(Math.Max(0, pageIndex), fraction);
        }
        catch (Exception e)
        {
            _log.Debug("Progress could not be reported: " + e.Message);
        }
    }

    private async Task<Naps2Device> ResolveAsync(string deviceId)
    {
        if (deviceId.StartsWith(DeviceListBuilder.WiaPrefix, StringComparison.Ordinal))
            return new Naps2Device(Driver.Wia, deviceId.Substring(DeviceListBuilder.WiaPrefix.Length), false);

        if (!deviceId.StartsWith(DeviceListBuilder.TwainPrefix, StringComparison.Ordinal))
            throw new ScanFailureException(ErrorCategory.DeviceUnavailable, $"Unknown scanner id '{deviceId}'.");

        // A TWAIN id is the driver name. Whether the 32- or the 64-bit driver serves it is known
        // only from a listing, and an id can outlive the helper that listed it.
        string name = deviceId.Substring(DeviceListBuilder.TwainPrefix.Length);
        if (_twainDrivers == null || !_twainDrivers.ContainsKey(name)) await RefreshTwainDriversAsync().ConfigureAwait(false);
        if (_twainDrivers != null && _twainDrivers.TryGetValue(name, out bool is64Bit))
            return new Naps2Device(Driver.Twain, name, is64Bit);
        throw new ScanFailureException(ErrorCategory.DeviceUnavailable, $"There is no TWAIN driver named '{name}'.");
    }

    private async Task RefreshTwainDriversAsync()
    {
        var twain32 = ListAsync("TWAIN (32-bit drivers)", TwainOptions(false));
        var twain64 = _twain64Available
            ? ListAsync("TWAIN (64-bit drivers)", TwainOptions(true))
            : Task.FromResult(Listing.Empty);
        var all = await Task.WhenAll(twain32, twain64).ConfigureAwait(false);
        if (all.All(l => l.Error != null)) throw ErrorMapper.Map(all[0].Error!, Technology.Twain);
        _twainDrivers = DeviceListBuilder.Build(all[0].Devices, all[1].Devices, Enumerable.Empty<RawDevice>(),
            _preferTwain64).TwainIs64Bit;
    }

    private async Task<Listing> ListAsync(string label, ScanOptions options)
    {
        try
        {
            var devices = await new ScanController(_context).GetDeviceList(options).ConfigureAwait(false);
            _log.Info($"{label}: {devices.Count} device(s).");
            return new Listing(devices.Select(d => new RawDevice(d.ID, d.Name)).ToList(), null);
        }
        catch (Exception e)
        {
            _log.Error($"{label}: listing failed.", e);
            return new Listing(new List<RawDevice>(), e);
        }
    }

    private static ScanOptions TwainOptions(bool twain64Bit)
    {
        var options = new ScanOptions { Driver = Driver.Twain };
        options.TwainOptions.Dsm = twain64Bit ? TwainDsm.NewX64 : TwainDsm.New;
        return options;
    }

    private sealed class Listing
    {
        public static readonly Listing Empty = new Listing(new List<RawDevice>(), null);

        public Listing(List<RawDevice> devices, Exception? error)
        {
            Devices = devices;
            Error = error;
        }

        public List<RawDevice> Devices { get; }
        public Exception? Error { get; }
    }
}
