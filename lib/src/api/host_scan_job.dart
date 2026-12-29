import '../client/host_scan.dart';
import '../model/image_format.dart';
import '../model/scan_exception.dart';
import '../protocol/messages.dart';
import 'scan_job.dart';
import 'scanned_page.dart';

/// A scan of the helper program, as the application sees it.
final class HostScanJob implements ScanJob {
  /// [format] is the one the scan was asked to save its pages in.
  HostScanJob(this._scan, this._format);

  final HostScan _scan;
  final ImageFormat _format;

  @override
  late final Stream<ScannedPage> pages = _scan.pages.map(
    (event) => _toScannedPage(event, _format),
  );

  @override
  Future<ScanResult> collect() async {
    final collectedPages = <ScannedPage>[];
    try {
      await for (final page in pages) {
        collectedPages.add(page);
      }
    } on ScanException catch (error) {
      return ScanResult(pages: collectedPages, error: error);
    }
    return ScanResult(pages: collectedPages);
  }

  @override
  Future<void> cancel() => _scan.cancel();
}

/// The page that [event] reports, with its file in [format] for the
/// application to take.
ScannedPage _toScannedPage(PageEvent event, ImageFormat format) => ScannedPage(
  index: event.index,
  width: event.width,
  height: event.height,
  dpiX: event.dpiX,
  dpiY: event.dpiY,
  colorMode: event.colorMode,
  format: format,
  path: event.path,
);
