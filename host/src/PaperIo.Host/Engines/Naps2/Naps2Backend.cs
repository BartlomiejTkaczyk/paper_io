using System;
using System.Collections.Generic;
using System.Drawing;
using System.Threading;
using System.Threading.Tasks;
using NAPS2.Images.Gdi;
using NAPS2.Scan;
using PaperIo.Host.Logging;
using PaperIo.Host.Model;

namespace PaperIo.Host.Engines.Naps2;

/// <summary>
/// SDK boundary. Pages arrive synchronously in order. Render the image during the callback only.
/// </summary>
internal interface INaps2Backend : IDisposable
{
    TwainWorkers Workers { get; }
    Task<IReadOnlyList<RawDevice>> ListAsync(ScanOptions options, CancellationToken cancel);
    Task<ScanCaps?> GetCapsAsync(ScanOptions options, CancellationToken cancel);
    Task ScanAsync(ScanOptions options, Action<Func<Bitmap>> page, Action<int, double> progress,
        CancellationToken cancel);
}

internal sealed class Naps2Backend : INaps2Backend
{
    private readonly ScanningContext _context;

    public Naps2Backend(ILog log)
    {
        _context = new ScanningContext(new GdiImageContext()) { Logger = new Naps2Logger(log) };
        Workers = Naps2Workers.SetUp(_context, log);
    }

    public TwainWorkers Workers { get; }

    public async Task<IReadOnlyList<RawDevice>> ListAsync(ScanOptions options, CancellationToken cancel)
    {
        var devices = new List<RawDevice>();
        await foreach (var d in new ScanController(_context).GetDevices(options, cancel).ConfigureAwait(false))
            devices.Add(new RawDevice(d.ID, d.Name));
        return devices;
    }

    public async Task<ScanCaps?> GetCapsAsync(ScanOptions options, CancellationToken cancel) =>
        await new ScanController(_context).GetCaps(options, cancel).ConfigureAwait(false);

    public async Task ScanAsync(ScanOptions options, Action<Func<Bitmap>> page, Action<int, double> progress,
        CancellationToken cancel)
    {
        var controller = new ScanController(_context);
        int delivered = 0, enumerated = 0;
        void OnProgress(object sender, PageProgressEventArgs e) => progress(e.PageNumber - 1, e.Progress);
        void OnPage(object sender, PageEndEventArgs e)
        {
            // NAPS2 1.6.1 exposes the same ProcessedImage through PageEnd and the enumerable.
            // Process and dispose it here, on the producer. No wait between two SDK callbacks.
            using (var image = e.Image)
            {
                page(() => image.RenderToBitmap());
                delivered++;
            }
        }

        controller.PageProgress += OnProgress;
        controller.PageEnd += OnPage;
        try
        {
            // Drain the notifications to observe completion and driver errors. Never render twice.
            await foreach (var _ in controller.Scan(options, cancel).ConfigureAwait(false)) enumerated++;
            if (delivered != enumerated)
                throw new ScanException(ScanErrorCategory.DriverFailure, "The SDK reported inconsistent page counts.");
        }
        finally
        {
            controller.PageProgress -= OnProgress;
            controller.PageEnd -= OnPage;
        }
    }

    public void Dispose() => _context.Dispose();
}
