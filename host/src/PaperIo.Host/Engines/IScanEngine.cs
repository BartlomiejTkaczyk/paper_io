using System;
using System.Collections.Generic;
using System.Drawing;
using System.Threading;
using System.Threading.Tasks;

namespace PaperIo.Host.Engines;

/// <summary>
/// The only way the rest of the helper talks to scanners. Failures are reported as
/// <see cref="ScanFailureException"/>; cancellation as <see cref="OperationCanceledException"/>.
/// Calls are never made concurrently.
/// </summary>
internal interface IScanEngine : IDisposable
{
    Task<IReadOnlyList<DeviceInfo>> ListDevicesAsync(CancellationToken cancel);

    /// <summary>Explicit queries refresh capabilities. Scan validation can reuse a recent result.</summary>
    Task<DeviceCaps> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false);

    /// <summary>
    /// Scans until the paper source is exhausted. Pages go to <paramref name="sink"/> one at a
    /// time, in scan order. Returning normally with zero pages is allowed.
    /// </summary>
    Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel);
}

/// <summary>Settings already checked against the device capabilities.</summary>
internal sealed class EngineScanRequest
{
    public string DeviceId { get; set; } = "";

    /// <summary>When set, the driver window decides the settings and the rest is ignored.</summary>
    public bool UseDriverUi { get; set; }

    /// <summary>Window handle the driver window should belong to, or zero.</summary>
    public IntPtr ParentWindow { get; set; }

    public PaperSource PaperSource { get; set; }
    public int Resolution { get; set; }
    public ColorMode ColorMode { get; set; }
    public PageSizeMm PageSize { get; set; } = new PageSizeMm(210, 297);
    public int Brightness { get; set; }
    public int Contrast { get; set; }
}

internal interface IScanSink
{
    /// <summary>
    /// Progress of the page being scanned, 0 to 1. <paramref name="pageIndex"/> is zero-based.
    /// It tells a slow page from a stuck scan and is not passed on to the client.
    /// </summary>
    void Progress(int pageIndex, double fraction);

    /// <summary>
    /// A scanned page. The engine waits for this call to return before scanning continues and
    /// disposes the page afterwards. An exception aborts the scan and is rethrown by ScanAsync.
    /// </summary>
    void Page(ScannedPage page);
}

/// <summary>A raw page as it came from the driver.</summary>
internal sealed class ScannedPage : IDisposable
{
    public ScannedPage(Bitmap image)
    {
        Image = image;
    }

    public Bitmap Image { get; }

    public void Dispose() => Image.Dispose();
}
