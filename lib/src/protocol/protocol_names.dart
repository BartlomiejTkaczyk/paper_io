part of 'message_codec.dart';

/// The names of an enum's values in messages. The names are spelled out
/// here and not taken from the Dart identifiers, so that renaming a value
/// in the code cannot change the protocol.
final class _Names<T extends Enum> {
  _Names(this._values, this.nameOf);

  final List<T> _values;
  final String Function(T value) nameOf;

  T? parse(Object? name) {
    for (final value in _values) {
      if (nameOf(value) == name) return value;
    }
    return null;
  }

  /// Reads one entry of the array in [field].
  T item(Object? name, String field) =>
      parse(name) ??
      (throw FormatException("Field '$field' has an unknown value '$name'."));

  String get allowed => _values.map(nameOf).join(', ');
}

final _technologies = _Names<ScannerTechnology>(
  ScannerTechnology.values,
  (value) => switch (value) {
    ScannerTechnology.twain => 'twain',
    ScannerTechnology.wia => 'wia',
  },
);

final _paperSources = _Names<PaperSource>(
  PaperSource.values,
  (value) => switch (value) {
    PaperSource.flatbed => 'flatbed',
    PaperSource.feeder => 'feeder',
    PaperSource.duplex => 'duplex',
  },
);

final _colorModes = _Names<ColorMode>(
  ColorMode.values,
  (value) => switch (value) {
    ColorMode.color => 'color',
    ColorMode.grayscale => 'grayscale',
    ColorMode.blackAndWhite => 'blackAndWhite',
  },
);

final _resolutionPolicies = _Names<UnsupportedResolutionPolicy>(
  UnsupportedResolutionPolicy.values,
  (value) => switch (value) {
    UnsupportedResolutionPolicy.reject => 'reject',
    UnsupportedResolutionPolicy.nearest => 'nearest',
  },
);

final _pagePolicies = _Names<OversizedPagePolicy>(
  OversizedPagePolicy.values,
  (value) => switch (value) {
    OversizedPagePolicy.reject => 'reject',
    OversizedPagePolicy.clip => 'clip',
  },
);

final _formats = _Names<ImageFormat>(
  ImageFormat.values,
  (value) => switch (value) {
    ImageFormat.png => 'png',
    ImageFormat.jpeg => 'jpeg',
    ImageFormat.tiff => 'tiff',
    ImageFormat.bmp => 'bmp',
  },
);

final _categories = _Names<ScanErrorCategory>(
  ScanErrorCategory.values,
  (value) => switch (value) {
    ScanErrorCategory.noPaper => 'noPaper',
    ScanErrorCategory.paperJam => 'paperJam',
    ScanErrorCategory.deviceUnavailable => 'deviceUnavailable',
    ScanErrorCategory.deviceBusy => 'deviceBusy',
    ScanErrorCategory.coverOpen => 'coverOpen',
    ScanErrorCategory.warmingUp => 'warmingUp',
    ScanErrorCategory.communication => 'communication',
    ScanErrorCategory.unsupportedSetting => 'unsupportedSetting',
    ScanErrorCategory.driverFailure => 'driverFailure',
    ScanErrorCategory.outOfResources => 'outOfResources',
    ScanErrorCategory.cancelled => 'cancelled',
    ScanErrorCategory.unknown => 'unknown',
  },
);
