import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io/src/protocol/messages.dart';
import 'package:paper_io/src/protocol/protocol_names.dart';

import '../support/host_side_codec.dart';

/// Compares the names this client writes into messages with the list in
/// `protocol_fixtures/names.json`. The tests of the helper program
/// (`ProtocolNamesTests.cs`) compare its names with the same list, so a
/// name spelled differently on one side fails there.
///
/// Each list is in the order of the values here, and is compared in that
/// order. A name given to the wrong value fails too, then.
///
/// The example messages cannot do that: they do not carry every name. None
/// of them has a `warmingUp` error, for one.
void main() {
  final shared =
      (jsonDecode(File('protocol_fixtures/names.json').readAsStringSync())
              as Map<String, Object?>)
          .map((list, names) => MapEntry(list, (names as List).cast<String>()));

  /// The names the client has for every value, from the tables the codec
  /// writes and reads them with.
  final own = <String, List<String>>{
    'methods': [for (final method in Method.values) method.wireName],
    'events': [for (final kind in EventKind.values) kind.wireName],
    'technologies': technologyNames.all,
    'paperSources': scanMethodNames.all,
    'colorModes': colorModeNames.all,
    'unsupportedResolutionPolicies': unsupportedResolutionPolicyNames.all,
    'oversizedPagePolicies': oversizedPagePolicyNames.all,
    'formats': [
      ImageFormat.png,
      ImageFormat.jpeg(),
      ImageFormat.tiff,
      ImageFormat.bmp,
    ].map(imageFormatName).toList(),
    'errorCategories': errorCategoryNames.all,
    'responseErrorCategories': [
      ProtocolErrors.invalidRequest,
      ProtocolErrors.versionMismatch,
    ],
  };

  test('the shared file has the lists this test compares, and no other', () {
    expect(shared.keys, unorderedEquals(own.keys));
  });

  for (final list in own.keys) {
    test('$list are the names of the shared list, in its order', () {
      expect(own[list], shared[list] ?? const <String>[]);
    });
  }
}
