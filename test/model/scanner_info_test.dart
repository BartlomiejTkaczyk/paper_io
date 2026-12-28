import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

void main() {
  final flatbed = ScanCapabilities(resolutions: [300]);
  final feeder = ScanCapabilities(resolutions: [200, 300]);
  final duplex = ScanCapabilities(resolutions: [200]);

  test('answers for each method the scanner offers', () {
    final info = ScannerInfo(
      methods: {ScanMethod.flatbed, ScanMethod.feeder, ScanMethod.duplex},
      flatbed: flatbed,
      feeder: feeder,
      duplex: duplex,
    );

    expect(info.capabilitiesFor(ScanMethod.flatbed), same(flatbed));
    expect(info.capabilitiesFor(ScanMethod.feeder), same(feeder));
    expect(info.capabilitiesFor(ScanMethod.duplex), same(duplex));
  });

  test('two-sided scans use the feeder when nothing separate is known', () {
    final info = ScannerInfo(
      methods: {ScanMethod.feeder, ScanMethod.duplex},
      feeder: feeder,
    );

    expect(info.capabilitiesFor(ScanMethod.duplex), same(feeder));
  });

  test('a method the scanner does not offer has no capabilities', () {
    final info = ScannerInfo(
      methods: {ScanMethod.flatbed, ScanMethod.feeder},
      flatbed: flatbed,
      feeder: feeder,
    );

    expect(info.capabilitiesFor(ScanMethod.duplex), isNull);
  });

  group('equality', () {
    ScannerInfo build({
      String? model = 'X100',
      Set<ScanMethod>? methods = const {ScanMethod.flatbed, ScanMethod.feeder},
      List<int>? resolutions = const [200, 300],
      Set<ColorMode>? colorModes = const {ColorMode.color, ColorMode.grayscale},
    }) => ScannerInfo(
      manufacturer: 'Example',
      model: model,
      methods: methods,
      feeder: ScanCapabilities(
        resolutions: resolutions,
        colorModes: colorModes,
        maxScanArea: PageSize.a4,
      ),
    );

    test('infos with the same values are equal', () {
      expect(build(), build());
      expect(build().hashCode, build().hashCode);
    });

    test('the order within a set does not count', () {
      final reordered = build(
        methods: {ScanMethod.feeder, ScanMethod.flatbed},
        colorModes: {ColorMode.grayscale, ColorMode.color},
      );

      expect(reordered, build());
      expect(reordered.hashCode, build().hashCode);
    });

    test('any different value makes them differ', () {
      for (final other in [
        build(model: 'X200'),
        build(methods: {ScanMethod.flatbed}),
        build(methods: null),
        build(resolutions: [300, 200]),
        build(resolutions: [200]),
        build(resolutions: null),
        build(colorModes: {ColorMode.color}),
        build(colorModes: null),
      ]) {
        expect(other, isNot(build()), reason: '$other');
      }
    });
  });

  group('collections', () {
    test('cannot be changed', () {
      final capabilities = ScanCapabilities(
        resolutions: [300],
        colorModes: {ColorMode.color},
      );
      final info = ScannerInfo(methods: {ScanMethod.flatbed});

      expect(() => capabilities.resolutions!.add(600), throwsUnsupportedError);
      expect(
        () => capabilities.colorModes!.add(ColorMode.grayscale),
        throwsUnsupportedError,
      );
      expect(
        () => info.methods!.add(ScanMethod.feeder),
        throwsUnsupportedError,
      );
    });

    test('are copies of what was passed in', () {
      final resolutions = [300];
      final methods = {ScanMethod.flatbed};
      final capabilities = ScanCapabilities(resolutions: resolutions);
      final info = ScannerInfo(methods: methods);

      resolutions.add(600);
      methods.add(ScanMethod.feeder);

      expect(capabilities.resolutions, [300]);
      expect(info.methods, {ScanMethod.flatbed});
    });
  });

  test('a scanner that did not list its methods is still answered', () {
    final info = ScannerInfo(feeder: feeder);

    expect(info.capabilitiesFor(ScanMethod.feeder), same(feeder));
    expect(info.capabilitiesFor(ScanMethod.duplex), same(feeder));
    expect(info.capabilitiesFor(ScanMethod.flatbed), isNull);
  });
}
