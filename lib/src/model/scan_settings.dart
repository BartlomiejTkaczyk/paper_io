import 'page_size.dart';

/// Where the scanner takes the paper from.
enum PaperSource {
  /// The glass: one sheet, one side.
  flatbed,

  /// The feeder, one side of each sheet.
  feeder,

  /// The feeder, both sides of each sheet.
  duplex,
}

enum ColorMode { color, grayscale, blackAndWhite }

/// What to do when the scanner does not offer the requested resolution.
enum UnsupportedResolutionPolicy {
  /// The scan fails with `ScanErrorCategory.unsupportedSetting`.
  reject,

  /// The scan uses the nearest resolution the scanner offers, the lower one
  /// when two are equally near.
  nearest,
}

/// What to do when the requested page is larger than the scan area.
enum OversizedPagePolicy {
  /// The scan fails with `ScanErrorCategory.unsupportedSetting`.
  reject,

  /// The page is reduced to the scan area.
  clip,
}

/// How to scan, for a scan without the driver's own window.
///
/// The scanner's capabilities say which values it accepts. A value the
/// scanner reported as not available fails the scan, except where a policy
/// here says otherwise. A value the scanner reported nothing about is tried.
///
/// A set of settings can be stored with [toJson] and restored with
/// [ScanSettings.fromJson], for example as a named profile.
class ScanSettings {
  /// Throws an [ArgumentError] for a value outside its range.
  ScanSettings({
    required this.paperSource,
    required this.resolution,
    required this.colorMode,
    required this.pageSize,
    this.brightness = 0,
    this.contrast = 0,
    this.unsupportedResolution = UnsupportedResolutionPolicy.reject,
    this.oversizedPage = OversizedPagePolicy.reject,
  }) {
    RangeError.checkValueInInterval(
      resolution,
      minResolution,
      maxResolution,
      'resolution',
    );
    RangeError.checkValueInInterval(
      brightness,
      minAdjustment,
      maxAdjustment,
      'brightness',
    );
    RangeError.checkValueInInterval(
      contrast,
      minAdjustment,
      maxAdjustment,
      'contrast',
    );
  }

  static const int minResolution = 1;
  static const int maxResolution = 9600;
  static const int minAdjustment = -1000;
  static const int maxAdjustment = 1000;

  final PaperSource paperSource;

  /// Dots per inch, the same in both directions.
  final int resolution;

  final ColorMode colorMode;

  /// The area to scan. The scanner does not measure the sheet: a larger
  /// sheet is cut off, a smaller one leaves an empty margin.
  final PageSize pageSize;

  /// From [minAdjustment] to [maxAdjustment], 0 for no change. A driver that
  /// cannot adjust brightness ignores it without an error.
  final int brightness;

  /// From [minAdjustment] to [maxAdjustment], 0 for no change. A driver that
  /// cannot adjust contrast ignores it without an error.
  final int contrast;

  final UnsupportedResolutionPolicy unsupportedResolution;
  final OversizedPagePolicy oversizedPage;

  ScanSettings copyWith({
    PaperSource? paperSource,
    int? resolution,
    ColorMode? colorMode,
    PageSize? pageSize,
    int? brightness,
    int? contrast,
    UnsupportedResolutionPolicy? unsupportedResolution,
    OversizedPagePolicy? oversizedPage,
  }) => ScanSettings(
    paperSource: paperSource ?? this.paperSource,
    resolution: resolution ?? this.resolution,
    colorMode: colorMode ?? this.colorMode,
    pageSize: pageSize ?? this.pageSize,
    brightness: brightness ?? this.brightness,
    contrast: contrast ?? this.contrast,
    unsupportedResolution: unsupportedResolution ?? this.unsupportedResolution,
    oversizedPage: oversizedPage ?? this.oversizedPage,
  );

  /// A map of plain JSON values that [ScanSettings.fromJson] reads back.
  Map<String, Object?> toJson() => {
    'paperSource': paperSource.name,
    'resolution': resolution,
    'colorMode': colorMode.name,
    'pageSize': pageSize.toJson(),
    'brightness': brightness,
    'contrast': contrast,
    'unsupportedResolution': unsupportedResolution.name,
    'oversizedPage': oversizedPage.name,
  };

  /// Reads what [toJson] wrote. Unknown fields are skipped; a missing
  /// optional field takes its default.
  ///
  /// Throws a [FormatException] if a required field is missing or a value
  /// is not valid.
  factory ScanSettings.fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException('Settings must be an object.');
    }
    try {
      return ScanSettings(
        paperSource: _enumField(json, 'paperSource', PaperSource.values)!,
        resolution: _intField(json, 'resolution')!,
        colorMode: _enumField(json, 'colorMode', ColorMode.values)!,
        pageSize: PageSize.fromJson(json['pageSize']),
        brightness: _intField(json, 'brightness', required: false) ?? 0,
        contrast: _intField(json, 'contrast', required: false) ?? 0,
        unsupportedResolution:
            _enumField(
              json,
              'unsupportedResolution',
              UnsupportedResolutionPolicy.values,
              required: false,
            ) ??
            UnsupportedResolutionPolicy.reject,
        oversizedPage:
            _enumField(
              json,
              'oversizedPage',
              OversizedPagePolicy.values,
              required: false,
            ) ??
            OversizedPagePolicy.reject,
      );
    } on ArgumentError catch (e) {
      throw FormatException(e.toString());
    }
  }

  static int? _intField(Map json, String name, {bool required = true}) {
    final value = json[name];
    if (value == null && !required) return null;
    if (value is int) return value;
    // JSON text can hold a number too large for a double, which is then
    // read as infinity.
    if (value is double &&
        value.isFinite &&
        value == value.truncateToDouble()) {
      return value.toInt();
    }
    throw FormatException('$name must be a whole number.');
  }

  static T? _enumField<T extends Enum>(
    Map json,
    String name,
    List<T> values, {
    bool required = true,
  }) {
    final value = json[name];
    if (value == null && !required) return null;
    for (final candidate in values) {
      if (candidate.name == value) return candidate;
    }
    throw FormatException(
      '$name must be one of: ${values.map((v) => v.name).join(', ')}.',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ScanSettings &&
      other.paperSource == paperSource &&
      other.resolution == resolution &&
      other.colorMode == colorMode &&
      other.pageSize == pageSize &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.unsupportedResolution == unsupportedResolution &&
      other.oversizedPage == oversizedPage;

  @override
  int get hashCode => Object.hash(
    paperSource,
    resolution,
    colorMode,
    pageSize,
    brightness,
    contrast,
    unsupportedResolution,
    oversizedPage,
  );

  @override
  String toString() => 'ScanSettings(${toJson()})';
}
