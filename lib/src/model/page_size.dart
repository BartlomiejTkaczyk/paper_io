/// The size of a sheet, in millimetres.
class PageSize {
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

  Map<String, Object?> toJson() => {'widthMm': widthMm, 'heightMm': heightMm};

  /// Throws a [FormatException] if [json] is not a valid page size.
  factory PageSize.fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException('pageSize must be an object.');
    }
    final width = json['widthMm'];
    final height = json['heightMm'];
    if (width is! num || height is! num) {
      throw const FormatException(
        'pageSize needs numeric widthMm and heightMm.',
      );
    }
    try {
      return PageSize(width.toDouble(), height.toDouble());
    } on ArgumentError catch (e) {
      throw FormatException(e.toString());
    }
  }

  static void _checkSide(double value, String name) {
    if (!(value > 0 && value <= maxSideMm)) {
      throw ArgumentError.value(
        value,
        name,
        'must be greater than 0 and at most $maxSideMm',
      );
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PageSize &&
      other.widthMm == widthMm &&
      other.heightMm == heightMm;

  @override
  int get hashCode => Object.hash(widthMm, heightMm);

  @override
  String toString() => 'PageSize($widthMm x $heightMm mm)';
}
