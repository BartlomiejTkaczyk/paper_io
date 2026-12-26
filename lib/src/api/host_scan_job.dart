import '../client/host_connection.dart';
import '../model/scan_exception.dart';
import '../protocol/messages.dart';
import 'scan_job.dart';
import 'scanned_page.dart';

/// A scan of the helper program, as the application sees it.
final class HostScanJob implements ScanJob {
  HostScanJob(this._scan);

  final HostScan _scan;

  @override
  late final Stream<ScannedPage> pages = _scan.pages.map(_toScannedPage);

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

/// The page that [event] reports, with its file for the application to
/// take.
ScannedPage _toScannedPage(PageEvent event) => ScannedPage(
  index: event.index,
  width: event.width,
  height: event.height,
  dpiX: event.dpiX,
  dpiY: event.dpiY,
  colorMode: event.colorMode,
  format: event.format,
  path: event.path,
);
