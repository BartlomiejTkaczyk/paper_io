// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'page_size.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PageSize _$PageSizeFromJson(Map<String, dynamic> json) =>
    $checkedCreate('PageSize', json, ($checkedConvert) {
      final val = PageSize(
        $checkedConvert('widthMm', (v) => (v as num).toDouble()),
        $checkedConvert('heightMm', (v) => (v as num).toDouble()),
      );
      return val;
    });

Map<String, dynamic> _$PageSizeToJson(PageSize instance) => <String, dynamic>{
  'widthMm': instance.widthMm,
  'heightMm': instance.heightMm,
};
