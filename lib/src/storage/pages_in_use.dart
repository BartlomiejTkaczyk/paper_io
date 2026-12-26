import 'dart:async';
import 'dart:io';

/// The image files that application code is working on right now, inside
/// `ScannedPage.withFile`. Cleanup of the scan folder must leave them alone.
///
/// Marking, asking and the deletion that follows the question are all
/// synchronous, so a file cannot be deleted between the moment its page is
/// taken and the moment the application's function gets the path.
///
/// Only this process knows these files. Other processes are kept away from
/// them by the lock of the session, which `ScanFolder.close` holds until
/// [pagesReleased] says that the last of them is done.
final Set<String> _inUse = {};

/// The folders somebody waits for in [pagesReleased].
final Map<String, Completer<void>> _waiting = {};

void markPageInUse(String path) => _inUse.add(_key(path));

void releasePage(String path) {
  _inUse.remove(_key(path));
  _waiting.removeWhere((folder, released) {
    if (_hasPageIn(folder)) return false;
    released.complete();
    return true;
  });
}

bool isPageInUse(String path) => _inUse.contains(_key(path));

/// Whether the application is working on a file in [folder].
bool hasPageInUse(String folder) => _hasPageIn(_folderKey(folder));

/// Completes when the application is working on no file in [folder] any
/// more; at once if it is working on none now.
Future<void> pagesReleased(String folder) {
  final key = _folderKey(folder);
  if (!_hasPageIn(key)) return Future.value();
  return (_waiting[key] ??= Completer<void>()).future;
}

bool _hasPageIn(String folderKey) =>
    _inUse.any((path) => path.startsWith(folderKey));

/// The same file can be named with either slash and any letter case.
String _key(String path) =>
    File(path).absolute.path.replaceAll('/', r'\').toLowerCase();

/// Ends with a separator, so that a folder does not match another one
/// whose name merely starts the same.
String _folderKey(String folder) {
  final key = _key(folder);
  return key.endsWith(r'\') ? key : '$key\\';
}
