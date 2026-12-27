import 'dart:convert';

import 'protocol_names.dart';

/// What a message without the field [name] is refused with, when it must
/// have that field.
FormatException missingField(String name) =>
    FormatException("Missing field '$name'.");

FormatException _wrong(String name, String expected) =>
    FormatException("Field '$name' must be $expected.");

/// The fields of a JSON object, read by type.
extension type JsonFields(Map<String, Object?> _map) {
  /// Throws a [FormatException] if [json] is not one JSON object.
  factory JsonFields.parse(String json) {
    final Object? value;
    try {
      value = jsonDecode(json);
    } on FormatException catch (e) {
      throw FormatException('The message is not valid JSON: ${e.message}');
    }
    if (value is Map<String, Object?>) return JsonFields(value);
    throw const FormatException('The message is not a JSON object.');
  }

  /// A field set to null counts as absent.
  bool has(String name) => _map[name] != null;

  int integer(String name) =>
      optionalInteger(name) ?? (throw missingField(name));

  int? optionalInteger(String name) {
    final value = _map[name];
    if (value == null) return null;
    if (value is int) return value;
    throw _wrong(name, 'an integer');
  }

  int nonNegativeInteger(String name) {
    final value = integer(name);
    if (value < 0) throw _wrong(name, 'zero or more');
    return value;
  }

  int positiveInteger(String name) {
    final value = integer(name);
    if (value <= 0) throw _wrong(name, 'more than zero');
    return value;
  }

  double number(String name) {
    final value = _map[name];
    if (value == null) throw missingField(name);
    if (value is! num) throw _wrong(name, 'a number');
    // JSON text can hold a number too large for a double, which is then
    // read as infinity.
    if (!value.isFinite) throw _wrong(name, 'a finite number');
    return value.toDouble();
  }

  double positiveNumber(String name) {
    final value = number(name);
    if (value <= 0) throw _wrong(name, 'more than zero');
    return value;
  }

  String string(String name) =>
      optionalString(name) ?? (throw missingField(name));

  String? optionalString(String name) {
    final value = _map[name];
    if (value == null) return null;
    if (value is String) return value;
    throw _wrong(name, 'a string');
  }

  bool? optionalBool(String name) {
    final value = _map[name];
    if (value == null) return null;
    if (value is bool) return value;
    throw _wrong(name, 'true or false');
  }

  JsonFields object(String name) =>
      optionalObject(name) ?? (throw missingField(name));

  JsonFields? optionalObject(String name) {
    final value = _map[name];
    if (value == null) return null;
    if (value is Map<String, Object?>) return JsonFields(value);
    throw _wrong(name, 'an object');
  }

  List<Object?> array(String name) =>
      optionalArray(name) ?? (throw missingField(name));

  List<Object?>? optionalArray(String name) {
    final value = _map[name];
    if (value == null) return null;
    if (value is List<Object?>) return value;
    throw _wrong(name, 'an array');
  }

  T enumValue<T extends Enum>(String name, ProtocolEnumNames<T> names) =>
      optionalEnumValue(name, names) ?? (throw missingField(name));

  T? optionalEnumValue<T extends Enum>(
    String name,
    ProtocolEnumNames<T> names,
  ) {
    final text = optionalString(name);
    if (text == null) return null;
    return names.parse(text) ??
        (throw FormatException(
          "Field '$name' has an unknown value '$text'. "
          "Allowed: ${names.all.join(', ')}.",
        ));
  }
}
