import 'dart:io';

/// The folders the preview shows its pages from, all in one temporary folder.
///
/// Every running copy of the example holds a shared lock on one file there.
/// Whoever gets that lock exclusively is the only copy running, so any folder
/// it finds was left by a copy that is gone, and is deleted. The system frees
/// the lock when a copy ends, however it ends.
class PreviewStorage {
  PreviewStorage._(this._root, this._lock);

  final Directory _root;
  final RandomAccessFile _lock;

  /// The folders this copy has made and not deleted yet.
  final List<Directory> _folders = [];

  /// Deletes what earlier runs left behind, unless another copy is running.
  ///
  /// Throws a [FileSystemException] if the temporary folder cannot be used.
  static Future<PreviewStorage> open() async {
    final separator = Platform.pathSeparator;
    final root = Directory(
      '${Directory.systemTemp.path}${separator}paper_io_example',
    );
    await root.create(recursive: true);
    final lock = await File('${root.path}${separator}in_use.lock')
        .open(mode: FileMode.append);
    try {
      if (await _tryLockExclusively(lock)) {
        await _deleteFoldersIn(root);
        await lock.unlock();
      }
      // Waits while another copy that has just started deletes old folders.
      await lock.lock(FileLock.blockingShared);
    } on Object {
      await lock.close();
      rethrow;
    }
    return PreviewStorage._(root, lock);
  }

  /// Makes a new folder for the pages of one scan.
  Future<Directory> createFolder() async {
    final folder = await _root.createTemp('scan_');
    _folders.add(folder);
    return folder;
  }

  /// Deletes the folders of this copy. One that cannot be deleted now is
  /// tried again by the next call, or by a later run.
  Future<void> clear() async {
    for (final folder in _folders.toList()) {
      if (await _delete(folder)) _folders.remove(folder);
    }
  }

  /// Deletes the folders of this copy and gives the lock back.
  Future<void> close() async {
    await clear();
    await _lock.close();
  }

  static Future<bool> _tryLockExclusively(RandomAccessFile lock) async {
    try {
      await lock.lock(FileLock.exclusive);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  static Future<void> _deleteFoldersIn(Directory root) async {
    for (final entry in await root.list(followLinks: false).toList()) {
      if (entry is Directory) await _delete(entry);
    }
  }

  /// Returns whether [folder] is gone.
  static Future<bool> _delete(Directory folder) async {
    try {
      await folder.delete(recursive: true);
    } on FileSystemException {
      // Checked below.
    }
    return !await folder.exists();
  }
}
