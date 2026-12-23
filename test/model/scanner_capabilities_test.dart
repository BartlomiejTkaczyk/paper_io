import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

void main() {
  const flatbed = SourceCapabilities(resolutions: [300]);
  const feeder = SourceCapabilities(resolutions: [200, 300]);
  const duplex = SourceCapabilities(resolutions: [200]);

  test('answers for each source the scanner has', () {
    const capabilities = ScannerCapabilities(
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
    const capabilities = ScannerCapabilities(
      paperSources: {PaperSource.feeder, PaperSource.duplex},
      feeder: feeder,
    );

    expect(capabilities.capabilitiesFor(PaperSource.duplex), same(feeder));
  });

  test('a source the scanner does not have has no capabilities', () {
    const capabilities = ScannerCapabilities(
      paperSources: {PaperSource.flatbed, PaperSource.feeder},
      flatbed: flatbed,
      feeder: feeder,
    );

    expect(capabilities.capabilitiesFor(PaperSource.duplex), isNull);
  });

  test('a scanner that did not list its sources is still answered', () {
    const capabilities = ScannerCapabilities(feeder: feeder);

    expect(capabilities.capabilitiesFor(PaperSource.feeder), same(feeder));
    expect(capabilities.capabilitiesFor(PaperSource.duplex), same(feeder));
    expect(capabilities.capabilitiesFor(PaperSource.flatbed), isNull);
  });
}
