import '../model/image_format.dart';
import '../model/scan_exception.dart';
import '../model/scan_settings.dart';
import '../model/scanner_device.dart';

/// The names of an enum's values in messages. The names are spelled out
/// here and not taken from the Dart identifiers, so that renaming a value
/// in the code cannot change the protocol.
final class ProtocolEnumNames<T extends Enum> {
  ProtocolEnumNames(this._values, this.nameOf);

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

  /// The names of all values.
  List<String> get all => _values.map(nameOf).toList();
}

final technologyNames = ProtocolEnumNames<ScannerTechnology>(
  ScannerTechnology.values,
  (value) => switch (value) {
    ScannerTechnology.twain => 'twain',
    ScannerTechnology.wia => 'wia',
  },
);

final scanMethodNames = ProtocolEnumNames<ScanMethod>(
  ScanMethod.values,
  (value) => switch (value) {
    ScanMethod.flatbed => 'flatbed',
    ScanMethod.feeder => 'feeder',
    ScanMethod.duplex => 'duplex',
  },
);

final colorModeNames = ProtocolEnumNames<ColorMode>(
  ColorMode.values,
  (value) => switch (value) {
    ColorMode.color => 'color',
    ColorMode.grayscale => 'grayscale',
    ColorMode.blackAndWhite => 'blackAndWhite',
  },
);

final unsupportedResolutionPolicyNames =
    ProtocolEnumNames<UnsupportedResolutionPolicy>(
      UnsupportedResolutionPolicy.values,
      (value) => switch (value) {
        UnsupportedResolutionPolicy.reject => 'reject',
        UnsupportedResolutionPolicy.nearest => 'nearest',
      },
    );

final oversizedPagePolicyNames = ProtocolEnumNames<OversizedPagePolicy>(
  OversizedPagePolicy.values,
  (value) => switch (value) {
    OversizedPagePolicy.reject => 'reject',
    OversizedPagePolicy.clip => 'clip',
  },
);

/// The name of [format] in messages. The client only writes it.
String imageFormatName(ImageFormat format) => switch (format) {
  PngFormat() => 'png',
  JpegFormat() => 'jpeg',
  TiffFormat() => 'tiff',
  BmpFormat() => 'bmp',
};

final errorCategoryNames = ProtocolEnumNames<ScanErrorCategory>(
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
