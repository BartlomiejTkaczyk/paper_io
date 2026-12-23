import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

void main() {
  const device = ScannerDevice(
    id: 'twain:Example Scanner',
    name: 'Example Scanner',
    technology: ScannerTechnology.twain,
  );

  test('a stored device reads back equal', () {
    final stored = jsonEncode(device.toJson());

    expect(ScannerDevice.fromJson(jsonDecode(stored)), device);
  });

  test('uses the documented field names', () {
    expect(device.toJson(), {
      'id': 'twain:Example Scanner',
      'name': 'Example Scanner',
      'technology': 'twain',
    });
  });

  test('skips unknown fields', () {
    final json = {...device.toJson(), 'addedLater': true};

    expect(ScannerDevice.fromJson(json), device);
  });

  test('refuses a broken stored device', () {
    expect(() => ScannerDevice.fromJson('twain'), throwsFormatException);
    expect(
      () => ScannerDevice.fromJson({...device.toJson(), 'id': ''}),
      throwsFormatException,
    );
    expect(
      () => ScannerDevice.fromJson({...device.toJson()}..remove('name')),
      throwsFormatException,
    );
    expect(
      () => ScannerDevice.fromJson({...device.toJson(), 'technology': 'usb'}),
      throwsFormatException,
    );
  });
}
