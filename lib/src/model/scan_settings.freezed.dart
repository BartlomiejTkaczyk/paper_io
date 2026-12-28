// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'scan_settings.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ScanSettings {


/// Create a copy of ScanSettings
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ScanSettingsCopyWith<ScanSettings> get copyWith => _$ScanSettingsCopyWithImpl<ScanSettings>(this as ScanSettings, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as ScanSettings;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ScanSettings&&(identical(other.paperSource, _this.paperSource) || other.paperSource == _this.paperSource)&&(identical(other.resolution, _this.resolution) || other.resolution == _this.resolution)&&(identical(other.colorMode, _this.colorMode) || other.colorMode == _this.colorMode)&&(identical(other.pageSize, _this.pageSize) || other.pageSize == _this.pageSize)&&(identical(other.brightness, _this.brightness) || other.brightness == _this.brightness)&&(identical(other.contrast, _this.contrast) || other.contrast == _this.contrast)&&(identical(other.unsupportedResolution, _this.unsupportedResolution) || other.unsupportedResolution == _this.unsupportedResolution)&&(identical(other.oversizedPage, _this.oversizedPage) || other.oversizedPage == _this.oversizedPage));
}


@override
int get hashCode {
  final _this = this as ScanSettings;
  return Object.hash(runtimeType,_this.paperSource,_this.resolution,_this.colorMode,_this.pageSize,_this.brightness,_this.contrast,_this.unsupportedResolution,_this.oversizedPage);
}

@override
String toString() {
  final _this = this as ScanSettings;
  return 'ScanSettings(paperSource: ${_this.paperSource}, resolution: ${_this.resolution}, colorMode: ${_this.colorMode}, pageSize: ${_this.pageSize}, brightness: ${_this.brightness}, contrast: ${_this.contrast}, unsupportedResolution: ${_this.unsupportedResolution}, oversizedPage: ${_this.oversizedPage})';
}


}

/// @nodoc
abstract mixin class $ScanSettingsCopyWith<$Res>  {
  factory $ScanSettingsCopyWith(ScanSettings value, $Res Function(ScanSettings) _then) = _$ScanSettingsCopyWithImpl;
@useResult
$Res call({
 PaperSource paperSource, int resolution, ColorMode colorMode, PageSize pageSize, int brightness, int contrast, UnsupportedResolutionPolicy unsupportedResolution, OversizedPagePolicy oversizedPage
});


$PageSizeCopyWith<$Res> get pageSize;

}
/// @nodoc
class _$ScanSettingsCopyWithImpl<$Res>
    implements $ScanSettingsCopyWith<$Res> {
  _$ScanSettingsCopyWithImpl(this._self, this._then);

  final ScanSettings _self;
  final $Res Function(ScanSettings) _then;

/// Create a copy of ScanSettings
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? paperSource = null,Object? resolution = null,Object? colorMode = null,Object? pageSize = null,Object? brightness = null,Object? contrast = null,Object? unsupportedResolution = null,Object? oversizedPage = null,}) {
  return _then(ScanSettings(
paperSource: null == paperSource ? _self.paperSource : paperSource // ignore: cast_nullable_to_non_nullable
as PaperSource,resolution: null == resolution ? _self.resolution : resolution // ignore: cast_nullable_to_non_nullable
as int,colorMode: null == colorMode ? _self.colorMode : colorMode // ignore: cast_nullable_to_non_nullable
as ColorMode,pageSize: null == pageSize ? _self.pageSize : pageSize // ignore: cast_nullable_to_non_nullable
as PageSize,brightness: null == brightness ? _self.brightness : brightness // ignore: cast_nullable_to_non_nullable
as int,contrast: null == contrast ? _self.contrast : contrast // ignore: cast_nullable_to_non_nullable
as int,unsupportedResolution: null == unsupportedResolution ? _self.unsupportedResolution : unsupportedResolution // ignore: cast_nullable_to_non_nullable
as UnsupportedResolutionPolicy,oversizedPage: null == oversizedPage ? _self.oversizedPage : oversizedPage // ignore: cast_nullable_to_non_nullable
as OversizedPagePolicy,
  ));
}
/// Create a copy of ScanSettings
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$PageSizeCopyWith<$Res> get pageSize {
  
  return $PageSizeCopyWith<$Res>(_self.pageSize, (value) {
    return _then(_self.copyWith(pageSize: value));
  });
}
}


/// Adds pattern-matching-related methods to [ScanSettings].
extension ScanSettingsPatterns on ScanSettings {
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
