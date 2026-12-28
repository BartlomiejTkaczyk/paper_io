/// The image format the pages of a scan are saved in.
sealed class ImageFormat {
  const ImageFormat._();

  /// Lossy. A lower [quality], from 1 to 100, makes smaller files and worse
  /// images; [JpegFormat.defaultQuality] if left out.
  ///
  /// Throws an [ArgumentError] for a [quality] outside that range.
  factory ImageFormat.jpeg({int quality}) = JpegFormat;

  /// Lossless.
  static const ImageFormat png = PngFormat._();

  /// Lossless.
  static const ImageFormat tiff = TiffFormat._();

  /// Not compressed.
  static const ImageFormat bmp = BmpFormat._();
}

/// The type of [ImageFormat.png], its only instance.
final class PngFormat extends ImageFormat {
  const PngFormat._() : super._();

  @override
  String toString() => 'ImageFormat.png';
}

/// The type of [ImageFormat.jpeg].
final class JpegFormat extends ImageFormat {
  JpegFormat({this.quality = defaultQuality}) : super._() {
    RangeError.checkValueInInterval(quality, 1, 100, 'quality');
  }

  static const int defaultQuality = 90;

  /// From 1 to 100.
  final int quality;

  @override
  bool operator ==(Object other) =>
      other is JpegFormat && other.quality == quality;

  @override
  int get hashCode => quality.hashCode;

  @override
  String toString() => 'ImageFormat.jpeg(quality: $quality)';
}

/// The type of [ImageFormat.tiff], its only instance.
final class TiffFormat extends ImageFormat {
  const TiffFormat._() : super._();

  @override
  String toString() => 'ImageFormat.tiff';
}

/// The type of [ImageFormat.bmp], its only instance.
final class BmpFormat extends ImageFormat {
  const BmpFormat._() : super._();

  @override
  String toString() => 'ImageFormat.bmp';
}
