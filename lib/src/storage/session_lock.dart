import 'dart:io';

/// The lock that shows a session is running.
///
/// A session holds an exclusive lock on a file next to its folder for as
/// long as it runs. The system frees the lock when the process ends,
/// however it ends. A lock that can be taken therefore belongs to a session
/// that is gone.
final class SessionLock {
  SessionLock._(this._file, this._handle);

  /// Locks [file], which is created if it is not there. Returns null if
  /// a running session holds the lock.
  static SessionLock? tryAcquire(File file) {
    RandomAccessFile? handle;
    try {
      handle = file.openSync(mode: FileMode.append);
      handle.lockSync(FileLock.exclusive);
      return SessionLock._(file, handle);
    } on FileSystemException {
      if (handle != null) _close(handle);
      return null;
    }
  }

  final File _file;
  final RandomAccessFile _handle;

  /// False when another session took the name for dead and removed the
  /// lock file just before it was locked here.
  bool get fileExists => _file.existsSync();

  /// Gives the lock back. With [deleteFile] the lock file goes too; one
  /// that cannot be deleted now is left for a later cleanup.
  void release({required bool deleteFile}) {
    _close(_handle);
    if (!deleteFile) return;
    try {
      _file.deleteSync();
    } on FileSystemException {
      // Left for a later cleanup.
    }
  }

  static void _close(RandomAccessFile handle) {
    try {
      handle.closeSync();
    } on FileSystemException {
      // The system frees the lock with the process at the latest.
    }
  }
}
