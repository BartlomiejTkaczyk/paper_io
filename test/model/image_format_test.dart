import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

void main() {
  JpegFormat jpeg(int quality) =>
      ImageFormat.jpeg(quality: quality) as JpegFormat;

  test('JPEG quality defaults to 90', () {
    expect(ImageFormat.jpeg(), jpeg(90));
  });

  test('JPEG quality must be between 1 and 100', () {
    expect(jpeg(1).quality, 1);
    expect(jpeg(100).quality, 100);
    for (final quality in [0, 101]) {
      expect(() => jpeg(quality), throwsArgumentError, reason: '$quality');
    }
  });

  test('JPEG formats are equal when their quality is', () {
    expect(jpeg(85), jpeg(85));
    expect(jpeg(85).hashCode, jpeg(85).hashCode);
    expect(jpeg(85), isNot(jpeg(90)));
    expect(jpeg(85), isNot(ImageFormat.png));
  });
}
