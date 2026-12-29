import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../model/image_format.dart';
import '../model/scan_settings.dart';
import '../storage/pages_in_use.dart';

/// One scanned page.
///
/// [width], [height], [dpiX], [dpiY] and [colorMode] describe the image
/// itself, not what was asked for. A driver can ignore a setting without
/// an error; compare these with the request to notice it.
///
/// The image is a file that belongs to the plugin. The application reaches
/// it once, through [withFile] or [readBytes], and the plugin deletes the
/// file straight after. A page the application does not want is released
/// with [discard]. Pages left untouched are deleted by `PaperIo.dispose`,
/// and before that once they are older than `PaperIoOptions.pageLifetime`.
class ScannedPage {
  /// The plugin creates the pages of a scan. This constructor is for tests
  /// of application code: [path] names a file the page may delete.
  ScannedPage({
    required this.index,
    required this.width,
    required this.height,
    required this.dpiX,
    required this.dpiY,
    required this.colorMode,
    required this.format,
    required this._path,
  });

  /// The position of the page in its scan, from 0, in scan order.
  final int index;

  /// In pixels.
  final int width;

  /// In pixels.
  final int height;

  /// Dots per inch across the page.
  final double dpiX;

  /// Dots per inch down the page.
  final double dpiY;

  final ColorMode colorMode;

  /// The format the scan was started with. The plugin writes the file, so
  /// a driver cannot change it.
  final ImageFormat format;

  final String _path;
  bool _taken = false;

  /// Whether the image can still be taken. False once [withFile],
  /// [readBytes] or [discard] has been called, and once the plugin has
  /// deleted the file of a page that was left untouched for too long.
  bool get isAvailable => !_taken && File(_path).existsSync();

  /// Calls [action] with the path of the image file and deletes the file
  /// when [action] is done, also when it throws.
  ///
  /// Everything that uses the file has to finish before [action] returns;
  /// the path is of no use afterwards. To keep the scan, copy or move the
  /// file inside [action].
  ///
  /// Returns what [action] returns. Throws a [StateError] if the image has
  /// already been taken or discarded, or if the page was left untouched
  /// for so long that the plugin deleted its file.
  Future<T> withFile<T>(FutureOr<T> Function(String path) action) async {
    _take();
    // From here on the plugin's cleanup leaves the file alone.
    markPageInUse(_path);
    try {
      if (!File(_path).existsSync()) {
        throw StateError(
          'The image of page ${index + 1} is gone. A page that is not taken '
          'within the page lifetime is deleted.',
        );
      }
      return await action(_path);
    } finally {
      // Deleted before the page is released, so that the folder's cleanup
      // does not go for the same file at the same moment.
      await _delete();
      releasePage(_path);
    }
  }

  /// Reads the encoded image, in [format], and deletes the file.
  ///
  /// The application then holds the bytes; with a large batch, let go of
  /// each page before reading the next.
  ///
  /// Throws a [StateError] if the image has already been taken or
  /// discarded, or if the page was left untouched for so long that the
  /// plugin deleted its file.
  Future<Uint8List> readBytes() => withFile((path) => File(path).readAsBytes());

  /// Deletes the image file without reading it.
  ///
  /// Does nothing if the image has already been taken or discarded.
  Future<void> discard() async {
    if (_taken) return;
    _taken = true;
    await _delete();
  }

  void _take() {
    if (_taken) {
      throw StateError(
        'The image of page ${index + 1} was already taken or discarded.',
      );
    }
    _taken = true;
  }

  /// A file that is gone was moved away by the application. A file that
  /// cannot be deleted now, because something still holds it open, is left
  /// to the plugin's later cleanup.
  Future<void> _delete() async {
    try {
      await File(_path).delete();
    } on FileSystemException {
      // See above.
    }
  }

  @override
  String toString() =>
      'ScannedPage(#$index, ${width}x$height px, '
      '${dpiX}x$dpiY dpi, ${colorMode.name}, $format)';
}
