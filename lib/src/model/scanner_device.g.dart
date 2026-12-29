// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'scanner_device.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ScannerDevice _$ScannerDeviceFromJson(Map<String, dynamic> json) =>
    $checkedCreate('ScannerDevice', json, ($checkedConvert) {
      final val = ScannerDevice(
        id: $checkedConvert('id', (v) => v as String),
        name: $checkedConvert('name', (v) => v as String),
        technology: $checkedConvert(
          'technology',
          (v) => $enumDecode(_$ScannerTechnologyEnumMap, v),
        ),
      );
      return val;
    });

Map<String, dynamic> _$ScannerDeviceToJson(ScannerDevice instance) =>
    <String, dynamic>{
      'id': instance.id,
      'name': instance.name,
      'technology': _$ScannerTechnologyEnumMap[instance.technology]!,
    };

const _$ScannerTechnologyEnumMap = {
  ScannerTechnology.twain: 'twain',
  ScannerTechnology.wia: 'wia',
};
