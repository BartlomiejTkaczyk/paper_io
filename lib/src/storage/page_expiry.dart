import 'package:meta/meta.dart';

/// Tells which pages of a session have waited for the application for
/// longer than the page lifetime.
///
/// The age of a page counts from the end of its scan, not from the moment
/// its file was written: an application that takes the pages together gets
/// them only then. A file does not say which scan it is of, so it is taken
/// to be of the first scan that ended after the file was written. A file
/// written after the last such end is as old as its writing.
///
/// The ends are kept in memory and the files are left alone.
final class PageExpiry {
  PageExpiry(this.pageLifetime);

  /// How long a page waits for the application.
  final Duration pageLifetime;

  /// When the scans ended, the earliest first.
  final List<DateTime> _scanEnds = [];

  @visibleForTesting
  int get recordedScanEnds => _scanEnds.length;

  /// A scan ended at [time]: the files written since the scan before it
  /// ended are its pages, and their lifetime starts at [time].
  void recordScanEnd(DateTime time) {
    _forgetAllButLatestBefore(time.subtract(pageLifetime));
    if (_scanEnds.isEmpty || time.isAfter(_scanEnds.last)) {
      _scanEnds.add(time);
    }
  }

  /// Whether, at [now], a file last written at [written] is a page older
  /// than [pageLifetime].
  bool isExpired(DateTime written, {required DateTime now}) =>
      _scanEndFor(written).isBefore(now.subtract(pageLifetime));

  /// Forgets every scan end.
  void clear() => _scanEnds.clear();

  /// Of the ends before [limit], which have all expired, keeps only the
  /// latest. A file of an older scan that could not be deleted yet then
  /// counts from that end, which has expired too, and not from one of
  /// a later scan.
  void _forgetAllButLatestBefore(DateTime limit) {
    final firstUnexpired = _firstEndNotBefore(limit);
    if (firstUnexpired > 1) {
      _scanEnds.removeRange(0, firstUnexpired - 1);
    }
  }

  DateTime _scanEndFor(DateTime written) {
    final index = _firstEndNotBefore(written);
    return index < _scanEnds.length ? _scanEnds[index] : written;
  }

  int _firstEndNotBefore(DateTime time) {
    var low = 0;
    var high = _scanEnds.length;
    while (low < high) {
      final mid = (low + high) >>> 1;
      if (_scanEnds[mid].isBefore(time)) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}
