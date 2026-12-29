import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/src/protocol/messages.dart';
import 'package:paper_io/src/protocol/protocol_version.dart';
import 'package:paper_io/src/protocol/request_writer.dart';

import '../support/host_side_codec.dart';

/// Reads every example message in `protocol_fixtures/` and writes it back.
/// The tests of the helper program (`ProtocolFixturesTests.cs`) do the same
/// with the same files, so a protocol change made on one side only fails on
/// the other.
void main() {
  List<File> fixtures(String kind) =>
      Directory('protocol_fixtures/$kind')
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  String fileName(File file) => file.uri.pathSegments.last;

  /// Files are named `<method or event>[.variant].json`.
  String methodOf(File file) {
    final name = fileName(file);
    return name.substring(0, name.indexOf('.'));
  }

  Set<String> names(String kind) => fixtures(kind).map(methodOf).toSet();

  group('requests', () {
    for (final file in fixtures('requests')) {
      test(fileName(file), () {
        final json = file.readAsStringSync();

        final request = decodeRequest(json);

        expect(request.params.method.wireName, methodOf(file));
        expectSameJson(json, encodeRequest(request));
      });
    }
  });

  group('responses', () {
    for (final file in fixtures('responses')) {
      test(fileName(file), () {
        final json = file.readAsStringSync();

        final response = decodeResponse(json, methodNamed(methodOf(file)));

        expectSameJson(json, encodeResponse(response));
      });
    }
  });

  group('events', () {
    for (final file in fixtures('events')) {
      test(fileName(file), () {
        final json = file.readAsStringSync();

        final event = decodeEvent(json);

        expect(kindOf(event).wireName, methodOf(file));
        expectSameJson(json, encodeEvent(event));
      });
    }
  });

  test('every method and event has an example', () {
    final methods = Method.values.map((method) => method.wireName);
    final events = EventKind.values.map((kind) => kind.wireName);

    expect(names('requests'), containsAll(methods));
    expect(names('responses'), containsAll(methods));
    expect(names('events'), containsAll(events));
  });

  // The tests of the helper program check the same examples against its
  // own number, so the two cannot drift apart.
  test('the hello examples carry the version this client speaks', () {
    bool isHello(File file) => methodOf(file) == Method.hello.wireName;

    final asked = [
      for (final file in fixtures('requests').where(isHello))
        (decodeRequest(file.readAsStringSync()).params as HelloParams)
            .protocolVersion,
    ];
    final answered = [
      for (final file in fixtures('responses').where(isHello))
        // The example of a refused hello has no result.
        if (decodeResponse(file.readAsStringSync(), Method.hello).result
            case final HelloResult result)
          result.protocolVersion,
    ];

    expect(asked, isNotEmpty);
    expect(asked, everyElement(protocolVersion));
    expect(answered, isNotEmpty);
    expect(answered, everyElement(protocolVersion));
  });

  group('the comparison', () {
    test('takes 300 and 300.0 for the same number', () {
      expect(
        difference(jsonDecode('{"a":300}'), jsonDecode('{"a":300.0}')),
        isNull,
      );
    });

    test('tells a missing field from a field set to null', () {
      expect(
        difference(jsonDecode('{"a":null}'), jsonDecode('{}')),
        r'$: missing a',
      );
      expect(
        difference(jsonDecode('{}'), jsonDecode('{"a":null}')),
        r'$: unexpected a',
      );
    });

    test('names the place of a difference', () {
      expect(
        difference(
          jsonDecode('{"a":[1,{"b":"x"}]}'),
          jsonDecode('{"a":[1,{"b":"y"}]}'),
        ),
        r'$.a[1].b: expected x, got y',
      );
      expect(
        difference(jsonDecode('{"a":[1]}'), jsonDecode('{"a":[1,2]}')),
        r'$.a: expected 1 items, got 2',
      );
      expect(
        difference(jsonDecode('{"a":1}'), jsonDecode('{"a":"1"}')),
        r'$.a: expected 1, got 1',
      );
    });
  });
}

void expectSameJson(String expected, String actual) {
  expect(
    difference(jsonDecode(expected), jsonDecode(actual)),
    isNull,
    reason: 'Written back as: $actual',
  );
}

/// Compares two JSON values by structure and returns the first difference,
/// or null. The order of the fields of an object does not count.
String? difference(Object? expected, Object? actual, [String path = r'$']) {
  if (expected is num && actual is num) {
    return expected == actual ? null : '$path: expected $expected, got $actual';
  }
  if (expected is Map<String, Object?> && actual is Map<String, Object?>) {
    final missing = expected.keys.where((key) => !actual.containsKey(key));
    final extra = actual.keys.where((key) => !expected.containsKey(key));
    if (missing.isNotEmpty) return '$path: missing ${missing.join(', ')}';
    if (extra.isNotEmpty) return '$path: unexpected ${extra.join(', ')}';
    for (final key in expected.keys) {
      final problem = difference(expected[key], actual[key], '$path.$key');
      if (problem != null) return problem;
    }
    return null;
  }
  if (expected is List<Object?> && actual is List<Object?>) {
    if (expected.length != actual.length) {
      return '$path: expected ${expected.length} items, got ${actual.length}';
    }
    for (var i = 0; i < expected.length; i++) {
      final problem = difference(expected[i], actual[i], '$path[$i]');
      if (problem != null) return problem;
    }
    return null;
  }
  // A string is never the same as a number, a list or null, even when the
  // two print alike.
  if (expected.runtimeType == actual.runtimeType && expected == actual) {
    return null;
  }
  return '$path: expected $expected, got $actual';
}
