import 'dart:io';

/// The image files that application code is working on right now, inside
/// `ScannedPage.withFile`. Cleanup of the scan folder must leave them alone.
///
/// Marking, asking and the deletion that follows the question are all
/// synchronous, so a file cannot be deleted between the moment its page is
/// taken and the moment the application's function gets the path.
final Set<String> _inUse = {};

void markPageInUse(String path) => _inUse.add(_key(path));

void releasePage(String path) => _inUse.remove(_key(path));

bool isPageInUse(String path) => _inUse.contains(_key(path));

/// The same file can be named with either slash and any letter case.
String _key(String path) =>
    File(path).absolute.path.replaceAll('/', r'\').toLowerCase();
