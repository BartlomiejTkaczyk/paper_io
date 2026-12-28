import 'package:freezed_annotation/freezed_annotation.dart';

import 'page_size.dart';
import 'scan_settings.dart';

part 'scanner_info.freezed.dart';

/// What a scanner reported about itself.
///
/// **A null field means "unknown", not "not available".** Drivers often
/// report only part of this. A setting the scanner reported nothing about
/// does not stop a scan.
///
/// The collections are copies that cannot be changed.
@freezed
class ScannerInfo with _$ScannerInfo {
  ScannerInfo({
    this.manufacturer,
    this.model,
    this.serialNumber,
    Set<ScanMethod>? methods,
    this.flatbed,
    this.feeder,
    this.duplex,
  }) : methods = methods == null ? null : Set.unmodifiable(methods);

  final String? manufacturer;
  final String? model;
  final String? serialNumber;

  /// The ways of scanning the scanner offers, or null if it did not say.
  final Set<ScanMethod>? methods;

  final ScanCapabilities? flatbed;
  final ScanCapabilities? feeder;

  /// Null when the scanner has nothing separate for two-sided scans. Use
  /// [capabilitiesFor], which then answers with [feeder].
  final ScanCapabilities? duplex;

  /// What is known about scanning with [method].
  ///
  /// Null if nothing is known, and also if the scanner said it does not
  /// offer [method]; [methods] tells the two apart.
  ScanCapabilities? capabilitiesFor(ScanMethod method) {
    final methods = this.methods;
    if (methods != null && !methods.contains(method)) return null;
    return switch (method) {
      ScanMethod.flatbed => flatbed,
      ScanMethod.feeder => feeder,
      ScanMethod.duplex => duplex ?? feeder,
    };
  }
}

/// What a scanner can do with one [ScanMethod].
///
/// A null field means "unknown". The collections are copies that cannot be
/// changed.
@freezed
class ScanCapabilities with _$ScanCapabilities {
  ScanCapabilities({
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

  /// The largest page the scanner can scan this way.
  final PageSize? maxScanArea;
}
