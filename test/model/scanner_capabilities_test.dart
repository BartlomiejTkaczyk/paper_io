import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

void main() {
  final flatbed = SourceCapabilities(resolutions: [300]);
  final feeder = SourceCapabilities(resolutions: [200, 300]);
  final duplex = SourceCapabilities(resolutions: [200]);

  test('answers for each source the scanner has', () {
    final capabilities = ScannerCapabilities(
      paperSources: {
        PaperSource.flatbed,
        PaperSource.feeder,
        PaperSource.duplex,
      },
      flatbed: flatbed,
      feeder: feeder,
      duplex: duplex,
    );

    expect(capabilities.capabilitiesFor(PaperSource.flatbed), same(flatbed));
    expect(capabilities.capabilitiesFor(PaperSource.feeder), same(feeder));
    expect(capabilities.capabilitiesFor(PaperSource.duplex), same(duplex));
  });

  test('two-sided scans use the feeder when nothing separate is known', () {
    final capabilities = ScannerCapabilities(
      paperSources: {PaperSource.feeder, PaperSource.duplex},
      feeder: feeder,
    );

    expect(capabilities.capabilitiesFor(PaperSource.duplex), same(feeder));
  });

  test('a source the scanner does not have has no capabilities', () {
    final capabilities = ScannerCapabilities(
      paperSources: {PaperSource.flatbed, PaperSource.feeder},
      flatbed: flatbed,
      feeder: feeder,
    );

    expect(capabilities.capabilitiesFor(PaperSource.duplex), isNull);
  });

  group('equality', () {
    ScannerCapabilities build({
      String? model = 'X100',
      Set<PaperSource>? sources = const {
        PaperSource.flatbed,
        PaperSource.feeder,
      },
      List<int>? resolutions = const [200, 300],
      Set<ColorMode>? colorModes = const {ColorMode.color, ColorMode.grayscale},
    }) => ScannerCapabilities(
      manufacturer: 'Example',
      model: model,
      paperSources: sources,
      feeder: SourceCapabilities(
        resolutions: resolutions,
        colorModes: colorModes,
        maxScanArea: PageSize.a4,
      ),
    );

    test('capabilities with the same values are equal', () {
      expect(build(), build());
      expect(build().hashCode, build().hashCode);
    });

    test('the order within a set does not count', () {
      final reordered = build(
        sources: {PaperSource.feeder, PaperSource.flatbed},
        colorModes: {ColorMode.grayscale, ColorMode.color},
      );

      expect(reordered, build());
      expect(reordered.hashCode, build().hashCode);
    });

    test('any different value makes them differ', () {
      for (final other in [
        build(model: 'X200'),
        build(sources: {PaperSource.flatbed}),
        build(sources: null),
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
      final source = SourceCapabilities(
        resolutions: [300],
        colorModes: {ColorMode.color},
      );
      final capabilities = ScannerCapabilities(
        paperSources: {PaperSource.flatbed},
      );

      expect(() => source.resolutions!.add(600), throwsUnsupportedError);
      expect(
        () => source.colorModes!.add(ColorMode.grayscale),
        throwsUnsupportedError,
      );
      expect(
        () => capabilities.paperSources!.add(PaperSource.feeder),
        throwsUnsupportedError,
      );
    });

    test('are copies of what was passed in', () {
      final resolutions = [300];
      final sources = {PaperSource.flatbed};
      final source = SourceCapabilities(resolutions: resolutions);
      final capabilities = ScannerCapabilities(paperSources: sources);

      resolutions.add(600);
      sources.add(PaperSource.feeder);

      expect(source.resolutions, [300]);
      expect(capabilities.paperSources, {PaperSource.flatbed});
    });
  });

  test('a scanner that did not list its sources is still answered', () {
    final capabilities = ScannerCapabilities(feeder: feeder);

    expect(capabilities.capabilitiesFor(PaperSource.feeder), same(feeder));
    expect(capabilities.capabilitiesFor(PaperSource.duplex), same(feeder));
    expect(capabilities.capabilitiesFor(PaperSource.flatbed), isNull);
  });
}
