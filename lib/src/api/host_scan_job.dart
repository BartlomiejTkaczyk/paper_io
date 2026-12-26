part of 'paper_io.dart';

/// A scan of the helper program, as the application sees it.
final class _HostScanJob implements ScanJob {
  _HostScanJob(this._scan);

  final HostScan _scan;

  @override
  Stream<ScannedPage> get pages => _scan.pages;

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
