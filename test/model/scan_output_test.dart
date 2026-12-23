import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

void main() {
  test('JPEG quality defaults to 90', () {
    expect(ScanOutput(format: ImageFormat.jpeg).jpegQuality, 90);
  });

  test('JPEG quality must be between 1 and 100', () {
    expect(ScanOutput(format: ImageFormat.jpeg, jpegQuality: 1).jpegQuality, 1);
    for (final quality in [0, 101]) {
      expect(
        () => ScanOutput(format: ImageFormat.jpeg, jpegQuality: quality),
        throwsArgumentError,
        reason: '$quality',
      );
    }
  });

  test('outputs with the same values are equal', () {
    expect(
      ScanOutput(format: ImageFormat.png),
      ScanOutput(format: ImageFormat.png, jpegQuality: 90),
    );
    expect(
      ScanOutput(format: ImageFormat.png),
      isNot(ScanOutput(format: ImageFormat.tiff)),
    );
  });
}
