/// Reading single fields of settings that were stored as JSON.
///
/// Internal to the model: `paper_io.dart` does not export this file.
library;

/// The whole number in the field [name] of [json].
///
/// [orElse] is the value of a field that is missing; without it, the field
/// is required. Throws a [FormatException] if the value is not valid.
int readInt(Map json, String name, {int? orElse}) {
  final value = json[name] ?? orElse;
  if (value is int) return value;
  // JSON text can hold a number too large for a double, which is then
  // read as infinity.
  if (value is double && value.isFinite && value == value.truncateToDouble()) {
    return value.toInt();
  }
  throw FormatException('$name must be a whole number.');
}

/// The one of [values] whose name is in the field [name] of [json].
///
/// [orElse] and the exception work as in [readInt].
T readEnum<T extends Enum>(Map json, String name, List<T> values, {T? orElse}) {
  final value = json[name];
  final found = value == null ? orElse : values.asNameMap()[value];
  if (found != null) return found;
  throw FormatException(
    '$name must be one of: ${values.map((v) => v.name).join(', ')}.',
  );
}
