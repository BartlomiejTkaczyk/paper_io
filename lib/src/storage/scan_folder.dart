import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:meta/meta.dart';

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
/// Every scan has a folder of its own in the folder of its session.
/// `PaperIo` gets it from [beginScan] and tells of the end of the scan with
/// [endScan]. From that end the pages of the scan wait for the application
/// for [pageLifetime]: an application that takes the pages together gets
/// them only then. The ends are kept in memory.
///
/// The first scan opens the folder of the session. From then on, every
/// [cleanupInterval], the pages that have waited for too long and the
/// folders of sessions that are gone are deleted, until [close].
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
    this.pageLifetime = const Duration(hours: 24),
    this.cleanupInterval = defaultCleanupInterval,
  }) : root = root ?? defaultRoot,
       _sessionIdGiven = sessionId != null,
       _sessionId = sessionId ?? _newSessionId() {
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

  /// How long a page of this session waits for the application, counted
  /// from the end of its scan.
  final Duration pageLifetime;

  /// How often an open folder is cleaned.
  final Duration cleanupInterval;

  final bool _sessionIdGiven;
  String _sessionId;
  SessionLock? _lock;

  /// Not null while the folder is open.
  Timer? _cleanupTimer;

  /// The cleanup that runs now; null when none does.
  Future<void>? _runningCleanup;

  /// The scans of this session so far; the folder of a scan is named with
  /// its number.
  int _scanCount = 0;

  /// The folder of the scan that runs now; null when none does.
  String? _runningScan;

  /// When each scan that has ended did so, by the folder of the scan.
  /// A scan is forgotten once its folder is gone.
  final Map<String, DateTime> _endedScans = {};

  /// Names this session's folder. Settled once [open] has returned.
  String get sessionId => _sessionId;

  /// The folder of this session, which holds a folder for each scan.
  /// Exists between [open] and [close].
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

  /// Makes the folder for a scan that is about to be asked for and returns
  /// its path, where the helper program is to write the pages of that
  /// scan. The first scan opens the folder of the session.
  ///
  /// The pages of the scan are left alone, however old, until [endScan].
  /// One scan runs at a time, which `PaperIo` sees to.
  ///
  /// Throws a [FileSystemException] if a folder cannot be created.
  String beginScan() {
    assert(_runningScan == null, 'The scan before this one has not ended.');
    open();
    final folder = _join(directory, '${++_scanCount}'.padLeft(4, '0'));
    Directory(folder).createSync();
    return _runningScan = folder;
  }

  /// Tells the folder that the scan [beginScan] made a folder for has
  /// ended, or was never accepted. The lifetime of its pages starts now.
  ///
  /// The files are left alone: the application may be working on them.
  /// Does nothing when no scan runs.
  void endScan({DateTime? now}) {
    final folder = _runningScan;
    if (folder == null) return;
    _runningScan = null;
    _endedScans[folder] = now ?? DateTime.now();
  }

  /// Starts a cleanup in the background, unless one is still running.
  ///
  /// It deletes the folders of sessions that are gone and the pages of
  /// this session that have waited for longer than [pageLifetime].
  void startCleanup() {
    _runningCleanup ??= _cleanUp().whenComplete(() => _runningCleanup = null);
  }

  Future<void> _cleanUp() async {
    await removeDeadSessions();
    await removeExpired();
  }

  /// Deletes the pages of the scans that ended longer ago than
  /// [pageLifetime], and the folder of every ended scan that holds nothing
  /// any more.
  ///
  /// The scan that runs now has no end yet, so its pages stay.
  @visibleForTesting
  Future<void> removeExpired({DateTime? now}) async {
    final limit = (now ?? DateTime.now()).subtract(pageLifetime);
    // A copy, as a scan may end while this waits for the disk.
    for (final MapEntry(key: path, value: ended)
        in _endedScans.entries.toList()) {
      final folder = Directory(path);
      final gone = ended.isBefore(limit)
          ? await _deleteFolder(folder)
          : _deleteIfEmpty(folder);
      if (gone) _endedScans.remove(path);
    }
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
    _runningScan = null;
    _endedScans.clear();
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

  /// Deletes what [folder] holds, in the folders inside it too, except the
  /// files the application is working on, and then the folder. Returns
  /// whether the folder is gone.
  static Future<bool> _deleteFolder(Directory folder) async {
    for (final entry in await _list(folder)) {
      if (entry is Directory) {
        await _deleteFolder(entry);
      } else if (entry is File) {
        _deleteUnlessInUse(entry);
      }
    }
    return _deleteIfEmpty(folder);
  }

  /// Deletes [folder] unless it holds something. Returns whether it is
  /// gone.
  static bool _deleteIfEmpty(Directory folder) {
    try {
      // Not recursive: a folder that still holds something stays.
      folder.deleteSync();
    } on FileSystemException {
      // Checked below.
    }
    return !folder.existsSync();
  }

  static void _deleteUnlessInUse(File file) {
    try {
      // Nothing may run between the question and the deletion, or the
      // application could take the page in between.
      if (!isPageInUse(file.path)) file.deleteSync();
    } on FileSystemException {
      // Held open by something; left for a later cleanup.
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
