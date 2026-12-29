import 'package:json_annotation/json_annotation.dart';

/// Reads [json] with [read], a function that `json_serializable` generated
/// with `checked: true`.
///
/// Throws a [FormatException] if a field is missing or not valid, so that
/// an application does not have to know the generator's own exception.
T readJson<T>(
  Map<String, dynamic> json,
  T Function(Map<String, dynamic> json) read,
) {
  try {
    return read(json);
  } on CheckedFromJsonException catch (e) {
    throw FormatException('$e');
  }
}
