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
    private static readonly IReadOnlyList<RawDevice> NoDevices = new RawDevice[0];

    private readonly ILog _log;
    private readonly ScanningContext _context;
    private readonly bool _twain64Available;
    private readonly bool _preferTwain64;
    private readonly TwainDriverCatalog _twainDrivers;

    public Naps2Engine(ILog log, bool preferTwain64 = false)
    {
        _log = log;
        _preferTwain64 = preferTwain64;
        _twainDrivers = new TwainDriverCatalog(preferTwain64);
        _context = new ScanningContext(new GdiImageContext()) { Logger = new Naps2Logger(log) };
        _twain64Available = Naps2Workers.SetUp(_context, log);
    }

    public async Task<IReadOnlyList<DeviceInfo>> ListDevicesAsync(CancellationToken cancel)
    {
        var twain32Task = ListTwain32Async();
        var twain64Task = ListTwain64Async();
        var wiaTask = ListAsync("WIA", new ScanOptions { Driver = Driver.Wia });
        var twain32 = await twain32Task.ConfigureAwait(false);
        var twain64 = await twain64Task.ConfigureAwait(false);
        var wia = await wiaTask.ConfigureAwait(false);

        // What is resolved later must match what is listed now, also when one listing failed.
        _twainDrivers.Update(twain32, twain64);
        var error = DeviceListing.ErrorIfAllFailed(twain32, twain64, wia);
        if (error != null) throw ErrorMapper.Map(error, Technology.Twain);

        return DeviceListBuilder.Build(twain32.Devices, twain64?.Devices ?? NoDevices, wia.Devices,
            _preferTwain64).Devices;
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
        // the page is stored keeps finished pages from piling up in it. With WIA that also holds
        // the driver back. With TWAIN it does not: the worker process keeps scanning, and what it
        // sends waits in the library's pipe reader, in this process, as raw image data.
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
        if (!_twainDrivers.Listed || !_twainDrivers.TryResolve(name, out _))
            await RefreshTwainDriversAsync().ConfigureAwait(false);
        if (_twainDrivers.TryResolve(name, out bool is64Bit))
            return new Naps2Device(Driver.Twain, name, is64Bit);

        // The driver may be one that a failed listing would have shown: report that failure
        // rather than a driver that does not exist.
        if (_twainDrivers.Error != null) throw ErrorMapper.Map(_twainDrivers.Error, Technology.Twain);
        throw new ScanFailureException(ErrorCategory.DeviceUnavailable, $"There is no TWAIN driver named '{name}'.");
    }

    private async Task RefreshTwainDriversAsync()
    {
        var twain32Task = ListTwain32Async();
        var twain64Task = ListTwain64Async();
        _twainDrivers.Update(await twain32Task.ConfigureAwait(false), await twain64Task.ConfigureAwait(false));
    }

    private Task<DeviceListing> ListTwain32Async() => ListAsync("TWAIN (32-bit drivers)", TwainOptions(false));

    /// <summary>Null when the 64-bit worker is missing: the list was not asked for, which is not a success.</summary>
    private async Task<DeviceListing?> ListTwain64Async() =>
        _twain64Available
            ? await ListAsync("TWAIN (64-bit drivers)", TwainOptions(true)).ConfigureAwait(false)
            : null;

    private async Task<DeviceListing> ListAsync(string label, ScanOptions options)
    {
        try
        {
            var devices = await new ScanController(_context).GetDeviceList(options).ConfigureAwait(false);
            _log.Info($"{label}: {devices.Count} device(s).");
            return DeviceListing.Of(devices.Select(d => new RawDevice(d.ID, d.Name)).ToList());
        }
        catch (Exception e)
        {
            _log.Error($"{label}: listing failed.", e);
            return DeviceListing.Failed(e);
        }
    }

    private static ScanOptions TwainOptions(bool twain64Bit)
    {
        var options = new ScanOptions { Driver = Driver.Twain };
        options.TwainOptions.Dsm = twain64Bit ? TwainDsm.NewX64 : TwainDsm.New;
        return options;
    }
}
