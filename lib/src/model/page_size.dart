import 'package:freezed_annotation/freezed_annotation.dart';

import '../tools.dart';

part 'page_size.freezed.dart';
part 'page_size.g.dart';

/// The size of a sheet, in millimetres.
@freezed
@JsonSerializable(checked: true)
class PageSize with _$PageSize {
  /// Throws an [ArgumentError] unless both sides are between 0 (exclusive)
  /// and [maxSideMm].
  PageSize(this.widthMm, this.heightMm) {
    _checkSide(widthMm, 'widthMm');
    _checkSide(heightMm, 'heightMm');
  }

  const PageSize._(this.widthMm, this.heightMm);

  static const double maxSideMm = 5000;

  static const PageSize a3 = PageSize._(297, 420);
  static const PageSize a4 = PageSize._(210, 297);
  static const PageSize a5 = PageSize._(148, 210);
  static const PageSize letter = PageSize._(215.9, 279.4);
  static const PageSize legal = PageSize._(215.9, 355.6);

  final double widthMm;
  final double heightMm;

  /// The same sheet turned by 90 degrees.
  PageSize get rotated => PageSize._(heightMm, widthMm);

  Map<String, Object?> toJson() => _$PageSizeToJson(this);

  /// Throws a [FormatException] if [json] is not a valid page size.
  factory PageSize.fromJson(Map<String, dynamic> json) =>
      readJson(json, _$PageSizeFromJson);

  static void _checkSide(double value, String name) {
    if (!(value > 0 && value <= maxSideMm)) {
      throw ArgumentError.value(
        value,
        name,
        'must be greater than 0 and at most $maxSideMm',
      );
    }
  }
}
