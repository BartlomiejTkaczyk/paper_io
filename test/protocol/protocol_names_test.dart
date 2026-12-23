import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/src/model/scan_exception.dart';
import 'package:paper_io/src/model/scan_output.dart';
import 'package:paper_io/src/model/scan_settings.dart';
import 'package:paper_io/src/model/scanner_device.dart';
import 'package:paper_io/src/protocol/message_codec.dart';
import 'package:paper_io/src/protocol/messages.dart';

/// Compares the names this client writes into messages with the list in
/// `protocol_fixtures/names.json`. The tests of the helper program
/// (`ProtocolNamesTests.cs`) compare its names with the same list, so a
/// name spelled differently on one side fails there.
///
/// The example messages cannot do that: they do not carry every name. None
/// of them has a `warmingUp` error, for one.
void main() {
  final shared =
      (jsonDecode(File('protocol_fixtures/names.json').readAsStringSync())
              as Map<String, Object?>)
          .map((list, names) => MapEntry(list, (names as List).cast<String>()));

  /// What the client writes for every value it has. The names are taken
  /// from written messages, as their tables are private to the codec.
  final written = <String, List<String>>{
    'methods': [for (final method in Method.values) method.wireName],
    'events': [for (final kind in EventKind.values) kind.wireName],
    'technologies': [
      for (final technology in ScannerTechnology.values)
        nameIn(
          encodeResponse(
            Response.ok(
              1,
              ListDevicesResult([
                ScannerDevice(id: 'a', name: 'A', technology: technology),
              ]),
            ),
          ),
          ['result', 'devices', 0, 'technology'],
        ),
    ],
    'paperSources': [
      for (final source in PaperSource.values)
        nameIn(startScan(paperSource: source), [
          'params',
          'settings',
          'paperSource',
        ]),
    ],
    'colorModes': [
      for (final mode in ColorMode.values)
        nameIn(startScan(colorMode: mode), ['params', 'settings', 'colorMode']),
    ],
    'unsupportedResolutionPolicies': [
      for (final policy in UnsupportedResolutionPolicy.values)
        nameIn(startScan(unsupportedResolution: policy), [
          'params',
          'settings',
          'unsupportedResolution',
        ]),
    ],
    'oversizedPagePolicies': [
      for (final policy in OversizedPagePolicy.values)
        nameIn(startScan(oversizedPage: policy), [
          'params',
          'settings',
          'oversizedPage',
        ]),
    ],
    'deliveries': [
      for (final delivery in Delivery.values)
        nameIn(startScan(delivery: delivery), ['params', 'output', 'delivery']),
    ],
    'formats': [
      for (final format in ImageFormat.values)
        nameIn(startScan(format: format), ['params', 'output', 'format']),
    ],
    'errorCategories': [
      for (final category in ScanErrorCategory.values)
        nameIn(
          encodeEvent(
            ErrorEvent(
              scanId: 1,
              category: category,
              message: 'm',
              pageCount: 0,
            ),
          ),
          ['category'],
        ),
    ],
    'responseErrorCategories': [
      ProtocolErrors.invalidRequest,
      ProtocolErrors.versionMismatch,
    ],
  };

  test('the shared file has the lists this test compares, and no other', () {
    expect(shared.keys, unorderedEquals(written.keys));
  });

  for (final list in written.keys) {
    test('$list are the names of the shared list', () {
      expect(written[list], unorderedEquals(shared[list] ?? const <String>[]));
    });
  }
}

/// A `startScan` request, as the client writes it.
String startScan({
  PaperSource paperSource = PaperSource.flatbed,
  ColorMode colorMode = ColorMode.color,
  UnsupportedResolutionPolicy unsupportedResolution =
      UnsupportedResolutionPolicy.reject,
  OversizedPagePolicy oversizedPage = OversizedPagePolicy.reject,
  Delivery delivery = Delivery.memory,
  ImageFormat format = ImageFormat.png,
}) {
  final output = ScanOutput(format: format);
  return encodeRequest(
    Request(
      1,
      StartScanParams(
        deviceId: 'a',
        settings: ScanSettings(
          paperSource: paperSource,
          resolution: 300,
          colorMode: colorMode,
          pageSize: PageSize(210, 297),
          unsupportedResolution: unsupportedResolution,
          oversizedPage: oversizedPage,
        ),
        output: switch (delivery) {
          Delivery.file => OutputSettings.file(output, directory: r'C:\scans'),
          Delivery.memory => OutputSettings.memory(output),
        },
      ),
    ),
  );
}

/// The text at [path] in [json]; a number in the path is a place in an
/// array.
String nameIn(String json, List<Object> path) {
  Object? value = jsonDecode(json);
  for (final step in path) {
    value = step is int
        ? (value as List<Object?>)[step]
        : (value as Map<String, Object?>)[step];
  }
  return value as String;
}
