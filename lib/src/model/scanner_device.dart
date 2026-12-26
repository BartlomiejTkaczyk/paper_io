/// The driver technology a scanner is reached through.
enum ScannerTechnology { twain, wia }

/// A scanner found on this computer.
///
/// A scanner that has both a TWAIN and a WIA driver appears as two devices.
///
/// To remember the user's scanner between runs, store [toJson] and read it
/// back with [ScannerDevice.fromJson]; the scanner does not have to be
/// listed again before it is used.
class ScannerDevice {
  /// Throws an [ArgumentError] for an [id] that is empty or blank.
  ScannerDevice({
    required this.id,
    required this.name,
    required this.technology,
  }) {
    if (id.trim().isEmpty) {
      throw ArgumentError.value(id, 'id', 'must not be empty or blank');
    }
  }

  /// Reads what [toJson] wrote. Unknown fields are skipped.
  ///
  /// Throws a [FormatException] if a field is missing or not valid.
  factory ScannerDevice.fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException('A device must be an object.');
    }
    final id = json['id'];
    final name = json['name'];
    final technology = ScannerTechnology.values.asNameMap()[json['technology']];
    if (id is! String || id.trim().isEmpty) {
      throw const FormatException('A device needs an id that is not blank.');
    }
    if (name is! String) {
      throw const FormatException('A device needs a name.');
    }
    if (technology == null) {
      throw FormatException(
        'Unknown device technology: ${json['technology']}.',
      );
    }
    return ScannerDevice(id: id, name: name, technology: technology);
  }

  /// Identifies the scanner to the plugin. Its contents mean nothing to the
  /// application.
  final String id;

  /// The name to show to the user.
  final String name;

  final ScannerTechnology technology;

  /// A map of plain JSON values that [ScannerDevice.fromJson] reads back.
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'technology': technology.name,
  };

  @override
  bool operator ==(Object other) =>
      other is ScannerDevice &&
      other.id == id &&
      other.name == name &&
      other.technology == technology;

  @override
  int get hashCode => Object.hash(id, name, technology);

  @override
  String toString() => 'ScannerDevice($id, "$name", ${technology.name})';
}
