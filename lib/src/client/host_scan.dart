import 'dart:async';

import '../model/scan_exception.dart';
import '../protocol/messages.dart';

/// A scan the helper program accepted.
///
/// The connection that asked for the scan makes it, gives it the events of the
/// scan with [handleEvent], and ends it with [end] if the helper program
/// goes away first.
final class HostScan {
  HostScan(this.id, this._directory, this._onEnd, this._requestCancel);

  /// What the helper program calls this scan.
  final int id;

  /// Where the helper program was asked to write the pages.
  final String _directory;

  /// Called once, when the scan has ended.
  final void Function() _onEnd;

  /// Asks the helper program to stop the scan with the given id.
  final Future<void> Function(int scanId) _requestCancel;

  final StreamController<PageEvent> _pages = StreamController();
  int _receivedPages = 0;
  bool _hasEnded = false;

  /// The pages in scan order, each as the helper program reported it. The
  /// file of each lies directly in the folder of the scan.
  ///
  /// The stream closes when the scan ends. If the scan was broken off, it
  /// reports a [ScanException] first; the pages before it stay valid.
  ///
  /// Can be listened to once. Pages that arrive before that, or while the
  /// listener is paused, are kept and reported later.
  Stream<PageEvent> get pages => _pages.stream;

  /// Asks the helper program to stop the scan, which then ends with
  /// [ScanErrorCategory.cancelled]. Does nothing once the scan has ended.
  Future<void> cancel() async {
    if (_hasEnded) return;
    try {
      await _requestCancel(id);
    } on ScanException {
      // The helper program is gone, which [pages] reports.
    }
  }

  /// Takes in an event of this scan.
  ///
  /// Throws a [FormatException] for an event that breaks the protocol: a
  /// page outside the folder of the scan or out of its order, or a page
  /// count that differs from the pages that came.
  void handleEvent(EventMessage event) {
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
        _pages.add(event);
      case FinishedEvent():
        _checkPageCount(event.pageCount);
        end(null);
      case ErrorEvent():
        _checkPageCount(event.pageCount);
        end(ScanException(event.category, event.message));
    }
  }

  void _checkPageCount(int pageCount) {
    if (pageCount != _receivedPages) {
      throw FormatException(
        'pageCount $pageCount after $_receivedPages page(s)',
      );
    }
  }

  /// Ends the scan, with [failure] if it was broken off. Does nothing once
  /// the scan has ended.
  ///
  /// The last event of a scan ends it. The connection calls this for a scan
  /// whose helper program is gone.
  void end(ScanException? failure) {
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
