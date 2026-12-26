import 'page_size.dart';
import 'scan_settings.dart';

/// What a scanner reported about itself.
///
/// **A null field means "unknown", not "not available".** Drivers often
/// report only part of this. A setting the scanner reported nothing about
/// does not stop a scan.
///
/// The collections are copies that cannot be changed.
class ScannerCapabilities {
  ScannerCapabilities({
    this.manufacturer,
    this.model,
    this.serialNumber,
    Set<PaperSource>? paperSources,
    this.flatbed,
    this.feeder,
    this.duplex,
  }) : paperSources = paperSources == null
           ? null
           : Set.unmodifiable(paperSources);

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
  bool operator ==(Object other) =>
      other is ScannerCapabilities &&
      other.manufacturer == manufacturer &&
      other.model == model &&
      other.serialNumber == serialNumber &&
      _sameSet(other.paperSources, paperSources) &&
      other.flatbed == flatbed &&
      other.feeder == feeder &&
      other.duplex == duplex;

  @override
  int get hashCode => Object.hash(
    manufacturer,
    model,
    serialNumber,
    _hashSet(paperSources),
    flatbed,
    feeder,
    duplex,
  );

  @override
  String toString() =>
      'ScannerCapabilities(manufacturer: $manufacturer, '
      'model: $model, serialNumber: $serialNumber, '
      'paperSources: ${paperSources?.map((s) => s.name).toList()}, '
      'flatbed: $flatbed, feeder: $feeder, duplex: $duplex)';
}

/// What a scanner can do when it takes paper from one source.
///
/// A null field means "unknown". The collections are copies that cannot be
/// changed.
class SourceCapabilities {
  SourceCapabilities({
    List<int>? resolutions,
    Set<ColorMode>? colorModes,
    this.maxScanArea,
  }) : resolutions = resolutions == null
           ? null
           : List.unmodifiable(resolutions),
       colorModes = colorModes == null ? null : Set.unmodifiable(colorModes);

  /// The resolutions the scanner offers, in dots per inch, lowest first.
  final List<int>? resolutions;

  final Set<ColorMode>? colorModes;

  /// The largest page the scanner can scan from this source.
  final PageSize? maxScanArea;

  @override
  bool operator ==(Object other) =>
      other is SourceCapabilities &&
      _sameList(other.resolutions, resolutions) &&
      _sameSet(other.colorModes, colorModes) &&
      other.maxScanArea == maxScanArea;

  @override
  int get hashCode => Object.hash(
    resolutions == null ? null : Object.hashAll(resolutions!),
    _hashSet(colorModes),
    maxScanArea,
  );

  @override
  String toString() =>
      'SourceCapabilities(resolutions: $resolutions, '
      'colorModes: ${colorModes?.map((m) => m.name).toList()}, '
      'maxScanArea: $maxScanArea)';
}

/// The order of a set does not count.
bool _sameSet<T>(Set<T>? a, Set<T>? b) {
  if (a == null || b == null) return a == b;
  return a.length == b.length && a.containsAll(b);
}

int? _hashSet<T>(Set<T>? set) =>
    set == null ? null : Object.hashAllUnordered(set);

bool _sameList<T>(List<T>? a, List<T>? b) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
