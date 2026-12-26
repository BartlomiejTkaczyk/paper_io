part of 'host_connection.dart';

/// A scan the helper program accepted.
final class HostScan {
  HostScan._(this._id, this._directory, this._onEnd, this._requestCancel);

  final int _id;

  /// Where the helper program was asked to write the pages.
  final String _directory;

  final void Function() _onEnd;
  final Future<void> Function(int scanId) _requestCancel;
  final StreamController<ScannedPage> _pages = StreamController();
  int _receivedPages = 0;
  bool _hasEnded = false;

  /// The pages in scan order.
  ///
  /// The stream closes when the scan ends. If the scan was broken off, it
  /// reports a [ScanException] first; the pages before it stay valid.
  ///
  /// Can be listened to once. Pages that arrive before that, or while the
  /// listener is paused, are kept and reported later.
  Stream<ScannedPage> get pages => _pages.stream;

  /// Asks the helper program to stop the scan, which then ends with
  /// [ScanErrorCategory.cancelled]. Does nothing once the scan has ended.
  Future<void> cancel() async {
    if (_hasEnded) return;
    try {
      await _requestCancel(_id);
    } on ScanException {
      // The helper program is gone, which [pages] reports.
    }
  }

  void _handleEvent(EventMessage event) {
    switch (event) {
      case PageEvent():
        // Whoever takes the page deletes its file, and only the files in
        // the folder of the scan are there to be deleted.
        if (!isFileDirectlyInFolder(event.path, _directory)) {
          throw FormatException(
            'a page outside the folder of its scan, ${event.path}',
          );
        }
        if (event.index != _receivedPages) {
          throw FormatException(
            'page ${event.index} where page $_receivedPages was expected',
          );
        }
        _receivedPages++;
        _pages.add(
          ScannedPage(
            index: event.index,
            width: event.width,
            height: event.height,
            dpiX: event.dpiX,
            dpiY: event.dpiY,
            colorMode: event.colorMode,
            format: event.format,
            path: event.path,
          ),
        );
      case FinishedEvent():
        _checkPageCount(event.pageCount);
        _end(null);
      case ErrorEvent():
        _checkPageCount(event.pageCount);
        _end(ScanException(event.category, event.message));
    }
  }

  void _checkPageCount(int pageCount) {
    if (pageCount != _receivedPages) {
      throw FormatException(
        'pageCount $pageCount after $_receivedPages page(s)',
      );
    }
  }

  void _end(ScanException? failure) {
    if (_hasEnded) return;
    _hasEnded = true;
    // Before the listener learns of the end, by the error or by the stream
    // closing: whoever waits for it may start the next scan at once.
    _onEnd();
    if (failure != null) _pages.addError(failure);
    _pages.close();
  }
}

/// Whether [path] names a file directly in [folder], whichever slashes and
/// letter case the two are written with.
///
/// The helper program names a page by joining the folder it was given and
/// a file name, so the two are compared as text. A path that reaches the
/// folder another way, through `..` or from the working directory, does not
/// count, and neither does one that ends in `.` or `..` and so names a
/// folder.
bool isFileDirectlyInFolder(String path, String folder) {
  final cut = path.lastIndexOf(RegExp(r'[\\/]'));
  if (cut < 0) return false;
  final name = path.substring(cut + 1);
  if (name.isEmpty || name == '.' || name == '..') return false;
  return _normalizeDirectoryPath(path.substring(0, cut)) ==
      _normalizeDirectoryPath(folder);
}

/// [folder] without the separator it may end with, as the root of a drive
/// does.
String _normalizeDirectoryPath(String folder) => folder
    .replaceAll('/', r'\')
    .replaceFirst(RegExp(r'\\+$'), '')
    .toLowerCase();
