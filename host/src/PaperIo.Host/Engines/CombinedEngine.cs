using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Engines.Virtual;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;

namespace PaperIo.Host.Engines;

/// <summary>
/// The scanners of this computer and virtual ones in one list, so that an application can be
/// tried without a scanner and still shows a real one. A scanner of the scenario is asked of the
/// virtual engine, every other one of the real engine.
/// </summary>
internal sealed class CombinedEngine : IScanEngine, IScanSources
{
    private readonly IScanEngine _real;
    private readonly VirtualEngine _virtual;
    private readonly ILog _log;

    public CombinedEngine(IScanEngine real, VirtualEngine virtualEngine, ILog log)
    {
        _real = real;
        _virtual = virtualEngine;
        _log = log;
    }

    public async Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel)
    {
        // Asked first: a scenario may want the listing to fail.
        var made = await _virtual.ListDevicesAsync(cancel).ConfigureAwait(false);
        IReadOnlyList<ScannerDevice> real;
        try
        {
            real = await _real.ListDevicesAsync(cancel).ConfigureAwait(false);
        }
        catch (ScanException e)
        {
            // Drivers that cannot be asked must not hide the virtual scanners.
            _log.Warn("Listing only the virtual scanners; the real ones failed: " + e.Message);
            real = Array.Empty<ScannerDevice>();
        }
        return real.Concat(made).ToList();
    }

    public Task<ScannerInfo> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false) =>
        EngineOf(deviceId).GetCapabilitiesAsync(deviceId, cancel, allowCached);

    public Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel) =>
        EngineOf(request.DeviceId).ScanAsync(request, sink, cancel);

    public Task FindDeviceAsync(string deviceId, CancellationToken cancel) =>
        EngineOf(deviceId) is IScanSources sources ? sources.FindDeviceAsync(deviceId, cancel) : Task.CompletedTask;

    public IReadOnlyList<ScannerDevice>? ListedSoFar()
    {
        var real = (_real as IScanSources)?.ListedSoFar() ?? Array.Empty<ScannerDevice>();
        return real.Concat(_virtual.Devices()).ToList();
    }

    public void Dispose()
    {
        _real.Dispose();
        _virtual.Dispose();
    }

    private IScanEngine EngineOf(string deviceId) => _virtual.Has(deviceId) ? _virtual : _real;
}
