import 'scan_settings.dart';

/// What a scanner reported about itself.
///
/// **A null field means "unknown", not "not available".** Drivers often
/// report only part of this. A setting the scanner reported nothing about
/// does not stop a scan.
class ScannerCapabilities {
  const ScannerCapabilities({
    this.manufacturer,
    this.model,
    this.serialNumber,
    this.paperSources,
    this.flatbed,
    this.feeder,
    this.duplex,
  });

  final String? manufacturer;
  final String? model;
  final String? serialNumber;

  /// The paper sources the scanner has, or null if it did not say.
  final Set<PaperSource>? paperSources;

  final SourceCapabilities? flatbed;
  final SourceCapabilities? feeder;

  /// Null when the scanner has nothing separate for two-sided scans. Use
  /// [capabilitiesFor], which then answers with [feeder].
  final SourceCapabilities? duplex;

  /// What is known about scanning from [source].
  ///
  /// Null if nothing is known, and also if the scanner said it does not
  /// have [source]; [paperSources] tells the two apart.
  SourceCapabilities? capabilitiesFor(PaperSource source) {
    final sources = paperSources;
    if (sources != null && !sources.contains(source)) return null;
    return switch (source) {
      PaperSource.flatbed => flatbed,
      PaperSource.feeder => feeder,
      PaperSource.duplex => duplex ?? feeder,
    };
  }

  @override
  String toString() =>
      'ScannerCapabilities(manufacturer: $manufacturer, '
      'model: $model, serialNumber: $serialNumber, '
      'paperSources: ${paperSources?.map((s) => s.name).toList()}, '
      'flatbed: $flatbed, feeder: $feeder, duplex: $duplex)';
}

/// What a scanner can do when it takes paper from one source.
///
/// A null field means "unknown".
class SourceCapabilities {
  const SourceCapabilities({
    this.resolutions,
    this.colorModes,
    this.maxScanArea,
  });

  /// The resolutions the scanner offers, in dots per inch, lowest first.
  final List<int>? resolutions;

  final Set<ColorMode>? colorModes;

  /// The largest page the scanner can scan from this source.
  final PageSize? maxScanArea;

  @override
  String toString() =>
      'SourceCapabilities(resolutions: $resolutions, '
      'colorModes: ${colorModes?.map((m) => m.name).toList()}, '
      'maxScanArea: $maxScanArea)';
}
