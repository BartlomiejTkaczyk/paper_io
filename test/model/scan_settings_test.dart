import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

void main() {
  ScanSettings sample() => ScanSettings(
    paperSource: PaperSource.duplex,
    resolution: 300,
    colorMode: ColorMode.grayscale,
    pageSize: PageSize.a4,
    brightness: -150,
    contrast: 200,
    unsupportedResolution: UnsupportedResolutionPolicy.nearest,
    oversizedPage: OversizedPagePolicy.clip,
  );

  group('ScanSettings', () {
    test('has no adjustment and rejects unsupported values by default', () {
      final settings = ScanSettings(
        paperSource: PaperSource.flatbed,
        resolution: 200,
        colorMode: ColorMode.color,
        pageSize: PageSize.a4,
      );
      expect(settings.brightness, 0);
      expect(settings.contrast, 0);
      expect(
        settings.unsupportedResolution,
        UnsupportedResolutionPolicy.reject,
      );
      expect(settings.oversizedPage, OversizedPagePolicy.reject);
    });

    test('survives being stored as JSON text', () {
      final text = jsonEncode(sample().toJson());
      expect(ScanSettings.fromJson(jsonDecode(text)), sample());
    });

    test('writes the documented field names and values', () {
      expect(sample().toJson(), {
        'paperSource': 'duplex',
        'resolution': 300,
        'colorMode': 'grayscale',
        'pageSize': {'widthMm': 210.0, 'heightMm': 297.0},
        'brightness': -150,
        'contrast': 200,
        'unsupportedResolution': 'nearest',
        'oversizedPage': 'clip',
      });
    });

    test('reads settings without the optional fields', () {
      final settings = ScanSettings.fromJson({
        'paperSource': 'feeder',
        'resolution': 200,
        'colorMode': 'blackAndWhite',
        'pageSize': {'widthMm': 210, 'heightMm': 297},
        'addedByALaterVersion': true,
      });
      expect(
        settings,
        ScanSettings(
          paperSource: PaperSource.feeder,
          resolution: 200,
          colorMode: ColorMode.blackAndWhite,
          pageSize: PageSize.a4,
        ),
      );
    });

    test('refuses stored settings that are incomplete or wrong', () {
      final valid = sample().toJson();
      Map<String, Object?> without(String key) => {...valid}..remove(key);
      Map<String, Object?> withValue(String key, Object? value) => {
        ...valid,
        key: value,
      };

      for (final broken in <Object?>[
        null,
        'duplex',
        without('paperSource'),
        without('resolution'),
        without('colorMode'),
        without('pageSize'),
        withValue('paperSource', 'tray'),
        withValue('colorMode', 'sepia'),
        withValue('resolution', '300'),
        withValue('resolution', 300.5),
        withValue('resolution', double.infinity),
        withValue('resolution', double.nan),
        withValue('resolution', 1e300),
        withValue('brightness', double.negativeInfinity),
        withValue('pageSize', {'widthMm': double.infinity, 'heightMm': 297}),
        withValue('resolution', 0),
        withValue('brightness', 1001),
        withValue('contrast', -1001),
        withValue('pageSize', {'widthMm': 210}),
        withValue('pageSize', {'widthMm': 0, 'heightMm': 297}),
        withValue('unsupportedResolution', 'maybe'),
        withValue('oversizedPage', 'shrink'),
      ]) {
        expect(
          () => ScanSettings.fromJson(broken),
          throwsFormatException,
          reason: '$broken',
        );
      }
    });

    test('refuses values outside their range', () {
      ScanSettings build({
        int resolution = 300,
        int brightness = 0,
        int contrast = 0,
      }) => ScanSettings(
        paperSource: PaperSource.flatbed,
        resolution: resolution,
        colorMode: ColorMode.color,
        pageSize: PageSize.a4,
        brightness: brightness,
        contrast: contrast,
      );

      expect(() => build(resolution: 0), throwsArgumentError);
      expect(() => build(resolution: 9601), throwsArgumentError);
      expect(() => build(brightness: -1001), throwsArgumentError);
      expect(() => build(contrast: 1001), throwsArgumentError);
      expect(
        build(resolution: 9600, brightness: -1000, contrast: 1000).resolution,
        9600,
      );
    });

    test('copyWith changes only what is named', () {
      final changed = sample().copyWith(
        resolution: 600,
        colorMode: ColorMode.color,
      );
      expect(changed.resolution, 600);
      expect(changed.colorMode, ColorMode.color);
      expect(
        changed.copyWith(resolution: 300, colorMode: ColorMode.grayscale),
        sample(),
      );
    });
  });

  group('PageSize', () {
    test('refuses sides that are not positive, not numbers or too long', () {
      expect(() => PageSize(0, 297), throwsArgumentError);
      expect(() => PageSize(210, -1), throwsArgumentError);
      expect(() => PageSize(double.nan, 297), throwsArgumentError);
      expect(() => PageSize(210, double.infinity), throwsArgumentError);
      expect(() => PageSize(5000.1, 297), throwsArgumentError);
      expect(PageSize(5000, 0.1).widthMm, 5000);
    });

    test('turns by 90 degrees', () {
      expect(PageSize.a4.rotated, PageSize(297, 210));
    });
  });
}
