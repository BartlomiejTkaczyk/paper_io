import 'package:freezed_annotation/freezed_annotation.dart';

part 'scan_output.freezed.dart';

enum ImageFormat {
  /// Lossless.
  png,

  /// Lossy; see [ScanOutput.jpegQuality].
  jpeg,

  /// Lossless.
  tiff,

  /// Not compressed.
  bmp,
}

/// The image format of the pages of a scan.
@freezed
class ScanOutput with _$ScanOutput {
  /// Throws an [ArgumentError] for a [jpegQuality] outside 1 to 100.
  ScanOutput({required this.format, this.jpegQuality = defaultJpegQuality}) {
    RangeError.checkValueInInterval(jpegQuality, 1, 100, 'jpegQuality');
  }

  static const int defaultJpegQuality = 90;

  final ImageFormat format;

  /// From 1 to 100. Used only for [ImageFormat.jpeg].
  final int jpegQuality;
}
