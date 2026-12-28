// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'scan_settings.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ScanSettings _$ScanSettingsFromJson(Map<String, dynamic> json) =>
    $checkedCreate('ScanSettings', json, ($checkedConvert) {
      final val = ScanSettings(
        method: $checkedConvert(
          'method',
          (v) => $enumDecode(_$ScanMethodEnumMap, v),
        ),
        resolution: $checkedConvert('resolution', (v) => (v as num).toInt()),
        colorMode: $checkedConvert(
          'colorMode',
          (v) => $enumDecode(_$ColorModeEnumMap, v),
        ),
        pageSize: $checkedConvert(
          'pageSize',
          (v) => PageSize.fromJson(v as Map<String, dynamic>),
        ),
        brightness: $checkedConvert(
          'brightness',
          (v) => (v as num?)?.toInt() ?? 0,
        ),
        contrast: $checkedConvert('contrast', (v) => (v as num?)?.toInt() ?? 0),
        unsupportedResolution: $checkedConvert(
          'unsupportedResolution',
          (v) =>
              $enumDecodeNullable(_$UnsupportedResolutionPolicyEnumMap, v) ??
              UnsupportedResolutionPolicy.reject,
        ),
        oversizedPage: $checkedConvert(
          'oversizedPage',
          (v) =>
              $enumDecodeNullable(_$OversizedPagePolicyEnumMap, v) ??
              OversizedPagePolicy.reject,
        ),
      );
      return val;
    });

Map<String, dynamic> _$ScanSettingsToJson(ScanSettings instance) =>
    <String, dynamic>{
      'method': _$ScanMethodEnumMap[instance.method]!,
      'resolution': instance.resolution,
      'colorMode': _$ColorModeEnumMap[instance.colorMode]!,
      'pageSize': instance.pageSize.toJson(),
      'brightness': instance.brightness,
      'contrast': instance.contrast,
      'unsupportedResolution':
          _$UnsupportedResolutionPolicyEnumMap[instance.unsupportedResolution]!,
      'oversizedPage': _$OversizedPagePolicyEnumMap[instance.oversizedPage]!,
    };

const _$ScanMethodEnumMap = {
  ScanMethod.flatbed: 'flatbed',
  ScanMethod.feeder: 'feeder',
  ScanMethod.duplex: 'duplex',
};

const _$ColorModeEnumMap = {
  ColorMode.color: 'color',
  ColorMode.grayscale: 'grayscale',
  ColorMode.blackAndWhite: 'blackAndWhite',
};

const _$UnsupportedResolutionPolicyEnumMap = {
  UnsupportedResolutionPolicy.reject: 'reject',
  UnsupportedResolutionPolicy.nearest: 'nearest',
};

const _$OversizedPagePolicyEnumMap = {
  OversizedPagePolicy.reject: 'reject',
  OversizedPagePolicy.clip: 'clip',
};
