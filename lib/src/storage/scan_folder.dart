import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:meta/meta.dart';

import 'page_expiry.dart';
import 'pages_in_use.dart';
import 'session_lock.dart';

/// The folder the helper program writes the pages of one `PaperIo`
/// instance to, and its cleanup.
///
/// Every instance, here called a session, has a folder of its own under
/// [root], so everything in that folder is this session's to delete. While
/// the session runs it holds a [SessionLock] on a file next to its folder.
/// A folder whose lock is free therefore belongs to a session that is gone,
/// and any other session may delete it.
///
/// `PaperIo` tells the folder of each scan with [beginScan] and [endScan].
/// The first scan opens the folder. From then on, every [cleanupInterval],
/// the folder deletes the pages that have waited for longer than
/// [pageLifetime] and the folders of sessions that are gone, until [close].
///
/// A file the application is working on in `ScannedPage.withFile` is never
/// deleted here; its page deletes it when the application is done. Until
/// then the session keeps its lock, also after [close]. A file
/// that cannot be deleted, because something holds it open, stays for a
/// later cleanup. Cleanup never throws: a folder that is gone or cannot be
/// read is nothing to clean.
class ScanFolder {
  /// [root], [sessionId] and [cleanupInterval] are for tests; by default
  /// the root is [defaultRoot] and the session gets a random name.
  ///
  /// Throws an [ArgumentError] for a [root] that is not an absolute path
  /// or a [pageLifetime] that is not more than zero.
  ScanFolder({
    String? root,
    String? sessionId,
    Duration pageLifetime = const Duration(hours: 24),
    this.cleanupInterval = defaultCleanupInterval,
  }) : root = root ?? defaultRoot,
       _sessionIdGiven = sessionId != null,
       _sessionId = sessionId ?? _newSessionId(),
       _expiry = PageExpiry(pageLifetime) {
    if (!_isAbsolute(this.root)) {
      throw ArgumentError.value(root, 'root', 'must be an absolute path');
    }
    if (!_sessionIdPattern.hasMatch(_sessionId)) {
      throw ArgumentError.value(sessionId, 'sessionId', 'must be 8 hex digits');
    }
    if (pageLifetime <= Duration.zero) {
      throw ArgumentError.value(
        pageLifetime,
        'pageLifetime',
        'must be more than zero',
      );
    }
  }

  static const Duration defaultCleanupInterval = Duration(hours: 1);

  /// `paper_io` in the system's temporary folder. The application cannot
  /// choose another place.
  static String get defaultRoot => _join(Directory.systemTemp.path, 'paper_io');

  /// Holds the folders of all sessions.
  final String root;

  /// How often an open folder is cleaned.
  final Duration cleanupInterval;

  final PageExpiry _expiry;
  final bool _sessionIdGiven;
  String _sessionId;
  SessionLock? _lock;

  /// Not null while the folder is open.
  Timer? _cleanupTimer;

  /// The cleanup that runs now; null when none does.
  Future<void>? _runningCleanup;

  /// True from [beginScan] to [endScan].
  bool _scanRunning = false;

  /// How long a page of this session waits for the application.
  Duration get pageLifetime => _expiry.pageLifetime;

  /// Names this session's folder. Settled once [open] has returned.
  String get sessionId => _sessionId;

  /// Where the helper program is asked to write the pages. Exists between
  /// [open] and [close].
  String get directory => _join(root, _sessionId);

  bool get isOpen => _lock != null;

  /// Takes the session's lock, creates its folder and starts the cleanup
  /// that runs every [cleanupInterval]. Does nothing if the folder is
  /// already open. In the plugin [beginScan] calls this.
  ///
  /// Throws a [FileSystemException] if the folder cannot be created.
  @visibleForTesting
  void open() {
    if (_lock != null) return;
    Directory(root).createSync(recursive: true);
    for (var attempt = 0; attempt < 5; attempt++) {
      final lock = SessionLock.tryAcquire(_lockFile(_sessionId));
      if (lock != null && lock.fileExists) {
        try {
          Directory(directory).createSync();
        } on FileSystemException {
          // Without its folder the session does not start, so the name
          // is given back.
          lock.release(deleteFile: true);
          rethrow;
        }
        _lock = lock;
        _cleanupTimer = Timer.periodic(cleanupInterval, (_) => startCleanup());
        return;
      }
      // Another session may have taken the name for dead and removed the
      // lock file just before it was locked; then the name is given up.
      lock?.release(deleteFile: false);
      if (_sessionIdGiven) break;
      _sessionId = _newSessionId();
    }
    throw FileSystemException('Could not reserve a session folder', root);
  }

  /// Tells the folder that a scan is about to be asked for, and returns
  /// where the helper program is to write its pages. The first scan opens
  /// the folder.
  ///
  /// Until [endScan] no page is deleted for its age: the pages of a running
  /// scan have no end to count their age from, and the application may not
  /// have been given them yet.
  ///
  /// Throws a [FileSystemException] if the folder cannot be created.
  String beginScan() {
    open();
    _scanRunning = true;
    return directory;
  }

  /// Tells the folder that the scan announced with [beginScan] has ended,
  /// or was never accepted. Starts the lifetime of its pages: the files in
  /// [directory] written since the scan before it ended.
  ///
  /// The files are left alone: the application may be working on them.
  /// Does nothing when no scan was announced.
  void endScan({DateTime? now}) {
    if (!_scanRunning) return;
    _scanRunning = false;
    _expiry.recordScanEnd(now ?? DateTime.now());
  }

  /// Starts a cleanup in the background, unless one is still running.
  ///
  /// It deletes the folders of sessions that are gone and, in an open
  /// folder with no scan running, the pages older than [pageLifetime].
  void startCleanup() {
    _runningCleanup ??= _cleanUp().whenComplete(() => _runningCleanup = null);
  }

  Future<void> _cleanUp() async {
    await removeDeadSessions();
    await removeExpired();
  }

  /// Deletes the pages of this session that are older than [pageLifetime],
  /// as [PageExpiry] counts their age.
  ///
  /// Does nothing before the folder is open and while a scan runs.
  @visibleForTesting
  Future<void> removeExpired({DateTime? now}) async {
    if (!isOpen || _scanRunning) return;
    final time = now ?? DateTime.now();
    await _deleteFiles(Directory(directory), (written) {
      return _expiry.isExpired(written, now: time);
    });
  }

  /// Deletes the folders of sessions that are gone: left by a run that
  /// crashed, or closed with a file that could not be deleted then.
  @visibleForTesting
  Future<void> removeDeadSessions() async {
    final sessions = <String>{};
    for (final entry in await _list(Directory(root))) {
      final name = entry.path.split(RegExp(r'[\\/]')).last;
      if (entry is Directory && _sessionIdPattern.hasMatch(name)) {
        sessions.add(name);
      } else if (entry is File) {
        final session = _lockNamePattern.firstMatch(name)?.group(1);
        if (session != null) sessions.add(session);
      }
    }
    if (isOpen) sessions.remove(_sessionId);
    for (final session in sessions) {
      await _removeIfDead(session);
    }
  }

  /// Stops the cleanup, deletes this session's folder with the pages the
  /// application did not take, and frees the lock.
  ///
  /// While the application is still working on a page, in
  /// `ScannedPage.withFile`, the lock is kept. Only this process knows
  /// which pages are in use; to every other process the lock is what says
  /// that the folder is not to be deleted. The folder and the lock then go
  /// when the last such page is done, and this call does not wait for it.
  Future<void> close() async {
    _cleanupTimer?.cancel();
    _cleanupTimer = null;
    // A cleanup that has read the root before the folder is closed would
    // take this session for one that is gone. Besides, no cleanup touches
    // the disk once this method has returned.
    await _runningCleanup;
    final lock = _lock;
    if (lock == null) return;
    _lock = null;
    _scanRunning = false;
    _expiry.clear();
    final folder = Directory(directory);
    // The lock file goes with the folder. A folder that holds something
    // that could not be deleted keeps it, and is left to the next
    // [removeDeadSessions] of any session.
    final gone = await _deleteFolder(folder);
    if (gone || !hasPageInUse(folder.path)) {
      lock.release(deleteFile: gone);
      return;
    }
    unawaited(
      pagesReleased(folder.path).then((_) async {
        lock.release(deleteFile: await _deleteFolder(folder));
      }),
    );
  }

  Future<void> _removeIfDead(String session) async {
    // Holding the lock while deleting keeps a session from starting under
    // this name in the middle of it.
    final lock = SessionLock.tryAcquire(_lockFile(session));
    if (lock == null) return;
    var gone = false;
    try {
      gone = await _deleteFolder(Directory(_join(root, session)));
    } finally {
      lock.release(deleteFile: gone);
    }
  }

  File _lockFile(String session) => File(_join(root, '$session.lock'));

  /// Deletes the files in [folder] and then the folder. Returns whether
  /// the folder is gone.
  static Future<bool> _deleteFolder(Directory folder) async {
    await _deleteFiles(folder, (_) => true);
    try {
      // Not recursive: a folder that still holds something stays.
      folder.deleteSync();
    } on FileSystemException {
      // Checked below.
    }
    return !folder.existsSync();
  }

  /// Deletes the files in [folder] that [test] chooses, by when each was
  /// last written, and that the application is not working on.
  static Future<void> _deleteFiles(
    Directory folder,
    bool Function(DateTime written) test,
  ) async {
    for (final entry in await _list(folder)) {
      if (entry is! File) continue;
      try {
        final written = (await entry.stat()).modified;
        // Nothing may run between the question and the deletion, or the
        // application could take the page in between.
        if (test(written) && !isPageInUse(entry.path)) {
          entry.deleteSync();
        }
      } on FileSystemException {
        // Held open by something; left for a later call.
      }
    }
  }

  /// What [folder] holds; nothing if it is gone or cannot be read.
  static Future<List<FileSystemEntity>> _list(Directory folder) async {
    try {
      return await folder.list(followLinks: false).toList();
    } on FileSystemException {
      return const [];
    }
  }

  /// The temporary folder can be the root of a drive, which already ends
  /// with a separator.
  static String _join(String folder, String name) =>
      folder.endsWith(r'\') || folder.endsWith('/')
      ? '$folder$name'
      : '$folder${Platform.pathSeparator}$name';

  static String _newSessionId() =>
      Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0');

  /// A drive path such as `C:\scans` or a network path with a server and
  /// a share, such as `\\server\share`. The helper program applies the
  /// same rule.
  static bool _isAbsolute(String path) =>
      RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path) ||
      RegExp(r'^\\\\[^\\/]+[\\/][^\\/]+').hasMatch(path);

  static final RegExp _sessionIdPattern = RegExp(r'^[0-9a-f]{8}$');
  static final RegExp _lockNamePattern = RegExp(r'^([0-9a-f]{8})\.lock$');
}
