// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'scanner_capabilities.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ScannerCapabilities {


/// Create a copy of ScannerCapabilities
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ScannerCapabilitiesCopyWith<ScannerCapabilities> get copyWith => _$ScannerCapabilitiesCopyWithImpl<ScannerCapabilities>(this as ScannerCapabilities, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as ScannerCapabilities;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ScannerCapabilities&&(identical(other.manufacturer, _this.manufacturer) || other.manufacturer == _this.manufacturer)&&(identical(other.model, _this.model) || other.model == _this.model)&&(identical(other.serialNumber, _this.serialNumber) || other.serialNumber == _this.serialNumber)&&const DeepCollectionEquality().equals(other.paperSources, _this.paperSources)&&(identical(other.flatbed, _this.flatbed) || other.flatbed == _this.flatbed)&&(identical(other.feeder, _this.feeder) || other.feeder == _this.feeder)&&(identical(other.duplex, _this.duplex) || other.duplex == _this.duplex));
}


@override
int get hashCode {
  final _this = this as ScannerCapabilities;
  return Object.hash(runtimeType,_this.manufacturer,_this.model,_this.serialNumber,const DeepCollectionEquality().hash(_this.paperSources),_this.flatbed,_this.feeder,_this.duplex);
}

@override
String toString() {
  final _this = this as ScannerCapabilities;
  return 'ScannerCapabilities(manufacturer: ${_this.manufacturer}, model: ${_this.model}, serialNumber: ${_this.serialNumber}, paperSources: ${_this.paperSources}, flatbed: ${_this.flatbed}, feeder: ${_this.feeder}, duplex: ${_this.duplex})';
}


}

/// @nodoc
abstract mixin class $ScannerCapabilitiesCopyWith<$Res>  {
  factory $ScannerCapabilitiesCopyWith(ScannerCapabilities value, $Res Function(ScannerCapabilities) _then) = _$ScannerCapabilitiesCopyWithImpl;
@useResult
$Res call({
 String? manufacturer, String? model, String? serialNumber, Set<PaperSource>? paperSources, SourceCapabilities? flatbed, SourceCapabilities? feeder, SourceCapabilities? duplex
});


$SourceCapabilitiesCopyWith<$Res>? get flatbed;$SourceCapabilitiesCopyWith<$Res>? get feeder;$SourceCapabilitiesCopyWith<$Res>? get duplex;

}
/// @nodoc
class _$ScannerCapabilitiesCopyWithImpl<$Res>
    implements $ScannerCapabilitiesCopyWith<$Res> {
  _$ScannerCapabilitiesCopyWithImpl(this._self, this._then);

  final ScannerCapabilities _self;
  final $Res Function(ScannerCapabilities) _then;

/// Create a copy of ScannerCapabilities
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? manufacturer = freezed,Object? model = freezed,Object? serialNumber = freezed,Object? paperSources = freezed,Object? flatbed = freezed,Object? feeder = freezed,Object? duplex = freezed,}) {
  return _then(ScannerCapabilities(
manufacturer: freezed == manufacturer ? _self.manufacturer : manufacturer // ignore: cast_nullable_to_non_nullable
as String?,model: freezed == model ? _self.model : model // ignore: cast_nullable_to_non_nullable
as String?,serialNumber: freezed == serialNumber ? _self.serialNumber : serialNumber // ignore: cast_nullable_to_non_nullable
as String?,paperSources: freezed == paperSources ? _self.paperSources : paperSources // ignore: cast_nullable_to_non_nullable
as Set<PaperSource>?,flatbed: freezed == flatbed ? _self.flatbed : flatbed // ignore: cast_nullable_to_non_nullable
as SourceCapabilities?,feeder: freezed == feeder ? _self.feeder : feeder // ignore: cast_nullable_to_non_nullable
as SourceCapabilities?,duplex: freezed == duplex ? _self.duplex : duplex // ignore: cast_nullable_to_non_nullable
as SourceCapabilities?,
  ));
}
/// Create a copy of ScannerCapabilities
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$SourceCapabilitiesCopyWith<$Res>? get flatbed {
    if (_self.flatbed == null) {
    return null;
  }

  return $SourceCapabilitiesCopyWith<$Res>(_self.flatbed!, (value) {
    return _then(_self.copyWith(flatbed: value));
  });
}/// Create a copy of ScannerCapabilities
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$SourceCapabilitiesCopyWith<$Res>? get feeder {
    if (_self.feeder == null) {
    return null;
  }

  return $SourceCapabilitiesCopyWith<$Res>(_self.feeder!, (value) {
    return _then(_self.copyWith(feeder: value));
  });
}/// Create a copy of ScannerCapabilities
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$SourceCapabilitiesCopyWith<$Res>? get duplex {
    if (_self.duplex == null) {
    return null;
  }

  return $SourceCapabilitiesCopyWith<$Res>(_self.duplex!, (value) {
    return _then(_self.copyWith(duplex: value));
  });
}
}


/// Adds pattern-matching-related methods to [ScannerCapabilities].
extension ScannerCapabilitiesPatterns on ScannerCapabilities {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({required TResult orElse(),}){
final _that = this;
switch (_that) {
case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(){
final _that = this;
switch (_that) {
case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(){
final _that = this;
switch (_that) {
case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({required TResult orElse(),}) {final _that = this;
switch (_that) {
case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>() {final _that = this;
switch (_that) {
case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>() {final _that = this;
switch (_that) {
case _:
  return null;

}
}

}

/// @nodoc
mixin _$SourceCapabilities {


/// Create a copy of SourceCapabilities
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SourceCapabilitiesCopyWith<SourceCapabilities> get copyWith => _$SourceCapabilitiesCopyWithImpl<SourceCapabilities>(this as SourceCapabilities, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as SourceCapabilities;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SourceCapabilities&&const DeepCollectionEquality().equals(other.resolutions, _this.resolutions)&&const DeepCollectionEquality().equals(other.colorModes, _this.colorModes)&&(identical(other.maxScanArea, _this.maxScanArea) || other.maxScanArea == _this.maxScanArea));
}


@override
int get hashCode {
  final _this = this as SourceCapabilities;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.resolutions),const DeepCollectionEquality().hash(_this.colorModes),_this.maxScanArea);
}

@override
String toString() {
  final _this = this as SourceCapabilities;
  return 'SourceCapabilities(resolutions: ${_this.resolutions}, colorModes: ${_this.colorModes}, maxScanArea: ${_this.maxScanArea})';
}


}

/// @nodoc
abstract mixin class $SourceCapabilitiesCopyWith<$Res>  {
  factory $SourceCapabilitiesCopyWith(SourceCapabilities value, $Res Function(SourceCapabilities) _then) = _$SourceCapabilitiesCopyWithImpl;
@useResult
$Res call({
 List<int>? resolutions, Set<ColorMode>? colorModes, PageSize? maxScanArea
});


$PageSizeCopyWith<$Res>? get maxScanArea;

}
/// @nodoc
class _$SourceCapabilitiesCopyWithImpl<$Res>
    implements $SourceCapabilitiesCopyWith<$Res> {
  _$SourceCapabilitiesCopyWithImpl(this._self, this._then);

  final SourceCapabilities _self;
  final $Res Function(SourceCapabilities) _then;

/// Create a copy of SourceCapabilities
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? resolutions = freezed,Object? colorModes = freezed,Object? maxScanArea = freezed,}) {
  return _then(SourceCapabilities(
resolutions: freezed == resolutions ? _self.resolutions : resolutions // ignore: cast_nullable_to_non_nullable
as List<int>?,colorModes: freezed == colorModes ? _self.colorModes : colorModes // ignore: cast_nullable_to_non_nullable
as Set<ColorMode>?,maxScanArea: freezed == maxScanArea ? _self.maxScanArea : maxScanArea // ignore: cast_nullable_to_non_nullable
as PageSize?,
  ));
}
/// Create a copy of SourceCapabilities
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$PageSizeCopyWith<$Res>? get maxScanArea {
    if (_self.maxScanArea == null) {
    return null;
  }

  return $PageSizeCopyWith<$Res>(_self.maxScanArea!, (value) {
    return _then(_self.copyWith(maxScanArea: value));
  });
}
}


/// Adds pattern-matching-related methods to [SourceCapabilities].
extension SourceCapabilitiesPatterns on SourceCapabilities {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({required TResult orElse(),}){
final _that = this;
switch (_that) {
case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(){
final _that = this;
switch (_that) {
case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(){
final _that = this;
switch (_that) {
case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({required TResult orElse(),}) {final _that = this;
switch (_that) {
case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>() {final _that = this;
switch (_that) {
case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>() {final _that = this;
switch (_that) {
case _:
  return null;

}
}

}

// dart format on
