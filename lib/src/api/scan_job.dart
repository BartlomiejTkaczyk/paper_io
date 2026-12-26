import '../model/scan_exception.dart';
import 'scanned_page.dart';

/// One running scan.
///
/// The pages can be taken in one of two ways, chosen by what is called:
///
/// - **One at a time, while the scanner works:** listen to [pages].
/// - **All together, after the scan:** await [collect].
///
/// A scan from the feeder runs until the feeder is empty.
abstract interface class ScanJob {
  /// The pages in scan order, each as soon as it is ready.
  ///
  /// The stream closes when the scan ends. If the scan failed or was
  /// cancelled, it first reports a [ScanException]; the pages delivered
  /// before that stay valid.
  ///
  /// Can be listened to once. Before that, and while the listener is paused,
  /// the scan goes on; the pages wait on disk and are reported later.
  Stream<ScannedPage> get pages;

  /// Waits for the scan to end and returns all its pages together.
  ///
  /// Does not throw when the scan fails or is cancelled: the result then
  /// holds the error next to the pages scanned before it.
  ///
  /// Use it instead of [pages]; throws a [StateError] if [pages] already
  /// has a listener.
  Future<ScanResult> collect();

  /// Asks the scanner to stop. The scan then ends with
  /// [ScanErrorCategory.cancelled], which can take a few seconds. The pages
  /// delivered so far stay valid.
  ///
  /// Does nothing if the scan has already ended.
  Future<void> cancel();
}

/// What a scan left behind, as returned by [ScanJob.collect].
class ScanResult {
  ScanResult({required List<ScannedPage> pages, this.error})
    : pages = List.unmodifiable(pages);

  /// The pages in scan order. Not empty after a failed scan if some pages
  /// were scanned before the failure.
  final List<ScannedPage> pages;

  /// Why the scan stopped early; null if it ran to its end.
  final ScanException? error;

  bool get isComplete => error == null;

  @override
  String toString() => 'ScanResult(${pages.length} page(s), error: $error)';
}
