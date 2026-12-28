using System;
using System.Collections.Generic;
using System.Drawing;
using System.Threading;
using System.Threading.Tasks;
using PaperIo.Host.Model;

namespace PaperIo.Host.Engines;

/// <summary>
/// The only way the rest of the helper talks to scanners. Failures are reported as
/// <see cref="ScanException"/>; cancellation as <see cref="OperationCanceledException"/>.
/// Calls are never made concurrently.
/// </summary>
internal interface IScanEngine : IDisposable
{
    Task<IReadOnlyList<ScannerDevice>> ListDevicesAsync(CancellationToken cancel);

    /// <summary>Explicit queries refresh capabilities. Scan validation can reuse a recent result.</summary>
    Task<ScannerCapabilities> GetCapabilitiesAsync(string deviceId, CancellationToken cancel, bool allowCached = false);

    /// <summary>
    /// Scans until the paper source is exhausted. Pages go to <paramref name="sink"/> one at a
    /// time, in scan order. Returning normally with zero pages is allowed.
    /// </summary>
    Task ScanAsync(EngineScanRequest request, IScanSink sink, CancellationToken cancel);
}

/// <summary>
/// What an engine adds when its scanners come from several sources, such as TWAIN and WIA, and
/// one of them may not answer. An engine without such sources leaves it out.
/// </summary>
internal interface IScanSources
{
    /// <summary>
    /// Finds the driver behind <paramref name="deviceId"/> without opening it, which may take a
    /// listing. A scan does the same when it starts; asked first, it gets a time limit of its own.
    /// </summary>
    Task FindDeviceAsync(string deviceId, CancellationToken cancel);

    /// <summary>
    /// The scanners of the sources that answered in a listing still waiting for another source,
    /// or null when there is nothing to give. Safe to call from any thread.
    /// </summary>
    IReadOnlyList<ScannerDevice>? ListedSoFar();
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
    public PageSize PageSize { get; set; } = new PageSize(210, 297);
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
    void Page(RawPage page);
}

/// <summary>A raw page as it came from the driver.</summary>
internal sealed class RawPage : IDisposable
{
    public RawPage(Bitmap image)
    {
        Image = image;
    }

    public Bitmap Image { get; }

    public void Dispose() => Image.Dispose();
}
