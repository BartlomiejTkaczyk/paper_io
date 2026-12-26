import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../model/pages_in_use.dart';

/// The folder the helper program writes the pages of one `PaperIo`
/// instance to, and its cleanup.
///
/// Every instance, here called a session, has a folder of its own under
/// [root], so everything in that folder is this session's to delete. While
/// the session runs it holds a lock on a file next to its folder; the
/// system frees the lock when the process ends, however it ends. A folder
/// whose lock is free therefore belongs to a session that is gone, and any
/// other session may delete it.
///
/// A file the application is working on in `ScannedPage.withFile` is never
/// deleted here; its page deletes it when the application is done. Until
/// then the session keeps its lock, also after [close]. A file
/// that cannot be deleted, because something holds it open, stays for a
/// later call. Cleanup never throws: a folder that is gone or cannot be
/// read is nothing to clean.
class ScanFolder {
  /// [root] and [sessionId] are for tests; by default the root is
  /// [defaultRoot] and the session gets a random name.
  ///
  /// Throws an [ArgumentError] for a [root] that is not an absolute path
  /// or a [pageLifetime] that is not more than zero.
  ScanFolder({
    String? root,
    String? sessionId,
    this.pageLifetime = const Duration(hours: 24),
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

  /// How often a running `PaperIo` calls [removeExpired] and
  /// [removeDeadSessions].
  static const Duration cleanupInterval = Duration(hours: 1);

  /// `paper_io` in the system's temporary folder. The application cannot
  /// choose another place.
  static String get defaultRoot => _join(Directory.systemTemp.path, 'paper_io');

  /// Holds the folders of all sessions.
  final String root;

  /// How long a page of this session waits for the application.
  final Duration pageLifetime;

  final bool _sessionIdGiven;
  String _sessionId;
  RandomAccessFile? _lock;

  /// When the scan of each page that waits for the application ended, by
  /// the name of its file in lower case.
  final Map<String, DateTime> _scanEnds = {};

  /// Names this session's folder. Settled once [open] has returned.
  String get sessionId => _sessionId;

  /// Where the helper program is asked to write the pages. Exists between
  /// [open] and [close].
  String get directory => _join(root, _sessionId);

  bool get isOpen => _lock != null;

  /// Takes the session's lock and creates its folder.
  ///
  /// Throws a [FileSystemException] if the folder cannot be created.
  void open() {
    if (_lock != null) return;
    Directory(root).createSync(recursive: true);
    for (var attempt = 0; attempt < 5; attempt++) {
      final lockFile = _lockFile(_sessionId);
      final lock = _tryLock(lockFile);
      // Another session may have taken the name for dead and removed the
      // lock file just before it was locked; then the name is given up.
      if (lock != null && lockFile.existsSync()) {
        try {
          Directory(directory).createSync();
        } on FileSystemException {
          // Without its folder the session does not start, so the name
          // is given back.
          _release(lock);
          _tryDelete(lockFile);
          rethrow;
        }
        _lock = lock;
        return;
      }
      if (lock != null) _release(lock);
      if (_sessionIdGiven) break;
      _sessionId = _newSessionId();
    }
    throw FileSystemException('Could not reserve a session folder', root);
  }

  /// Starts the lifetime of the pages at [paths], files in [directory]
  /// whose scan has just ended.
  ///
  /// The end is kept in memory and the files are left alone: the
  /// application may be working on them.
  void scanEnded(Iterable<String> paths, {DateTime? now}) {
    final ended = now ?? DateTime.now();
    for (final path in paths) {
      _scanEnds[_nameOf(path)] = ended;
    }
  }

  /// Deletes the pages of this session that are older than [pageLifetime].
  ///
  /// The age of a page counts from the end of its scan, which [scanEnded]
  /// told. A file nothing was told about is as old as its last writing.
  /// The caller keeps this from running during a scan, whose pages the
  /// application may not have been given yet.
  Future<void> removeExpired({DateTime? now}) async {
    final limit = (now ?? DateTime.now()).subtract(pageLifetime);
    // A scan can end while the folder is being read. Its pages are not
    // among the ones to forget below.
    final known = _scanEnds.keys.toSet();
    final found = <String>{};
    await _deleteFiles(Directory(directory), (file, written) {
      final name = _nameOf(file.path);
      found.add(name);
      final ended = _scanEnds[name];
      // The helper program gives a new page the name of one that is gone,
      // so what is kept for a name can be of an earlier page.
      final start = ended != null && ended.isAfter(written) ? ended : written;
      return start.isBefore(limit);
    });
    // The application took these pages, so their files are gone.
    _scanEnds.removeWhere(
      (name, _) => known.contains(name) && !found.contains(name),
    );
  }

  /// Deletes the folders of sessions that are gone: left by a run that
  /// crashed, or closed with a file that could not be deleted then.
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

  /// Deletes this session's folder with the pages the application did not
  /// take, and frees the lock.
  ///
  /// While the application is still working on a page, in
  /// `ScannedPage.withFile`, the lock is kept. Only this process knows
  /// which pages are in use; to every other process the lock is what says
  /// that the folder is not to be deleted. The folder and the lock then go
  /// when the last such page is done, and this call does not wait for it.
  Future<void> close() async {
    final lock = _lock;
    if (lock == null) return;
    _lock = null;
    _scanEnds.clear();
    final folder = Directory(directory);
    final lockFile = _lockFile(_sessionId);
    final gone = await _deleteFolder(folder);
    if (gone || !hasPageInUse(folder.path)) {
      _free(lock, lockFile, folderGone: gone);
      return;
    }
    unawaited(
      pagesReleased(folder.path).then((_) async {
        _free(lock, lockFile, folderGone: await _deleteFolder(folder));
      }),
    );
  }

  /// Gives the lock back. The lock file goes with the folder; a folder
  /// that holds something that could not be deleted keeps it and is left
  /// to the next [removeDeadSessions] of any session.
  static void _free(
    RandomAccessFile lock,
    File lockFile, {
    required bool folderGone,
  }) {
    _release(lock);
    if (folderGone) _tryDelete(lockFile);
  }

  Future<void> _removeIfDead(String session) async {
    final lockFile = _lockFile(session);
    // Holding the lock while deleting keeps a session from starting under
    // this name in the middle of it.
    final lock = _tryLock(lockFile);
    if (lock == null) return;
    final bool gone;
    try {
      gone = await _deleteFolder(Directory(_join(root, session)));
    } finally {
      _release(lock);
    }
    if (gone) _tryDelete(lockFile);
  }

  File _lockFile(String session) => File(_join(root, '$session.lock'));

  /// Returns the locked file, or null if a running session holds the lock.
  static RandomAccessFile? _tryLock(File file) {
    RandomAccessFile? handle;
    try {
      handle = file.openSync(mode: FileMode.append);
      handle.lockSync(FileLock.exclusive);
      return handle;
    } on FileSystemException {
      if (handle != null) _release(handle);
      return null;
    }
  }

  static void _release(RandomAccessFile lock) {
    try {
      lock.closeSync();
    } on FileSystemException {
      // The system frees the lock with the process at the latest.
    }
  }

  /// Deletes the files in [folder] and then the folder. Returns whether
  /// the folder is gone.
  static Future<bool> _deleteFolder(Directory folder) async {
    await _deleteFiles(folder, (_, _) => true);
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
    bool Function(File file, DateTime written) test,
  ) async {
    for (final entry in await _list(folder)) {
      if (entry is! File) continue;
      try {
        final written = (await entry.stat()).modified;
        // Nothing may run between the question and the deletion, or the
        // application could take the page in between.
        if (test(entry, written) && !isPageInUse(entry.path)) {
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

  static void _tryDelete(File file) {
    try {
      file.deleteSync();
    } on FileSystemException {
      // Left for a later call.
    }
  }

  /// The temporary folder can be the root of a drive, which already ends
  /// with a separator.
  static String _join(String folder, String name) =>
      folder.endsWith(r'\') || folder.endsWith('/')
      ? '$folder$name'
      : '$folder${Platform.pathSeparator}$name';

  /// The name of the file at [path], the same however the path spells it.
  static String _nameOf(String path) =>
      path.split(RegExp(r'[\\/]')).last.toLowerCase();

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
