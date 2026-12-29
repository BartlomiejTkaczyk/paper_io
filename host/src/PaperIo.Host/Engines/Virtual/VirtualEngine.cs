using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;

namespace PaperIo.Host.Engines.Virtual;

/// <summary>
/// A scanner that needs no driver: it returns drawn pages and follows a scripted scenario,
/// including failures. Used to test the helper, the protocol and the Dart side without hardware.
/// </summary>
internal sealed class VirtualEngine : IScanEngine
{
    private static readonly PageSize DriverUiPageSize = new PageSize(210, 297);
    private const int DriverUiResolution = 200;

    private readonly VirtualScenario _scenario;
    private readonly ILog _log;

    public VirtualEngine(VirtualScenario scenario, ILog log)
    {
        _scenario = scenario;
        _log = log;
        _log.Info($"Using the virtual scan engine with {scenario.Devices.Count} device(s).");
    }

    public async Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel)
    {
        cancel.ThrowIfCancellationRequested();
        if (_scenario.ListDelayMs > 0) await Task.Delay(_scenario.ListDelayMs, cancel).ConfigureAwait(false);
        if (_scenario.ListFailure != null) throw _scenario.ListFailure.ToException();
        return Devices();
    }

    /// <summary>The scanners of the scenario, as a listing that works gives them. Safe to call from any thread.</summary>
    public IReadOnlyList<ScannerDevice> Devices() =>
        _scenario.Devices.Select(d => new ScannerDevice(d.Id, d.Name, d.Technology)).ToList();

    /// <summary>Whether the scenario has a scanner with this id.</summary>
    public bool Has(string deviceId) => _scenario.Devices.Any(d => d.Id == deviceId);

    public Task<ScannerInfo> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false)
    {
        cancel.ThrowIfCancellationRequested();
        var device = Find(deviceId);
        if (device.CapabilitiesFailure != null) throw device.CapabilitiesFailure.ToException();
        return Task.FromResult(device.Caps);
    }

    public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel)
    {
        var device = Find(request.DeviceId);
        return Task.Run(() => Scan(device.Scan, request, sink, cancel));
    }

    public void Dispose()
    {
    }

    private void Scan(VirtualScanBehavior behavior, EngineScanRequest request, IScanSink sink,
        CancellationToken cancel)
    {
        int total;
        PageSize size;
        int resolution;
        ColorMode mode;
        if (request.UseDriverUi)
        {
            total = behavior.DriverUiPages ?? behavior.Sheets;
            size = DriverUiPageSize;
            resolution = DriverUiResolution;
            mode = ColorMode.Color;
        }
        else
        {
            total = request.Method == ScanMethod.Flatbed ? 1
                : request.Method == ScanMethod.Feeder ? behavior.Sheets
                : behavior.Sheets * 2;
            size = request.PageSize;
            resolution = request.Resolution;
            mode = request.ColorMode;
        }
        resolution = behavior.ActualResolution ?? resolution;
        mode = behavior.ActualColorMode ?? mode;

        for (int delivered = 0;; delivered++)
        {
            Script(behavior, delivered, cancel);
            if (delivered >= total) return;

            if (!behavior.IgnoreCancel) cancel.ThrowIfCancellationRequested();
            sink.Progress(delivered, 0);
            if (behavior.PageDelayMs > 0 && cancel.WaitHandle.WaitOne(behavior.PageDelayMs) && !behavior.IgnoreCancel)
                cancel.ThrowIfCancellationRequested();
            using (var page = VirtualPageFactory.Create(delivered + 1, size, resolution, mode))
            {
                sink.Progress(delivered, 1);
                sink.Page(page);
            }
        }
    }

    /// <summary>Runs whatever the scenario schedules after <paramref name="delivered"/> pages.</summary>
    private void Script(VirtualScanBehavior behavior, int delivered, CancellationToken cancel)
    {
        if (behavior.CrashAfterPages == delivered)
        {
            _log.Warn("Virtual scanner: simulating a crash of the helper.");
            Process.GetCurrentProcess().Kill();
            Thread.Sleep(Timeout.Infinite);
        }
        if (behavior.HangAfterPages == delivered)
        {
            _log.Warn("Virtual scanner: simulating a hanging driver.");
            if (behavior.IgnoreCancel) Thread.Sleep(Timeout.Infinite);
            cancel.WaitHandle.WaitOne();
            cancel.ThrowIfCancellationRequested();
        }
        if (behavior.FailAfterPages == delivered && behavior.Failure != null)
            throw behavior.Failure.ToException();
    }

    private VirtualDevice Find(string deviceId) =>
        _scenario.Devices.FirstOrDefault(d => d.Id == deviceId)
        ?? throw new ScanException(ScanErrorCategory.DeviceUnavailable,
            $"There is no virtual scanner '{deviceId}'.");
}
