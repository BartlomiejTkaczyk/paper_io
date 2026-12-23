import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/src/protocol/frame_codec.dart';

void main() {
  const jsonKind = 1;
  const binaryKind = 2;

  /// The five bytes before a payload of [length] bytes.
  Uint8List header(int length, int kind) {
    final bytes = Uint8List(Frame.headerSize);
    ByteData.sublistView(bytes).setUint32(0, length, Endian.little);
    bytes[4] = kind;
    return bytes;
  }

  Uint8List join(List<List<int>> parts) =>
      Uint8List.fromList([for (final part in parts) ...part]);

  /// Bytes that are easy to tell apart when one is lost or moved.
  Uint8List pattern(int length) =>
      Uint8List.fromList([for (var i = 0; i < length; i++) (i * 31) % 251]);

  final isFormatException = throwsA(isA<FormatException>());

  /// The frames that [decoder] makes of [bytes].
  List<Frame> read(FrameDecoder decoder, List<int> bytes) {
    final frames = <Frame>[];
    decoder.add(bytes, frames.add);
    return frames;
  }

  group('Frame', () {
    test('is written as length, kind and payload', () {
      final bytes = Frame.json('{"a":1}').toBytes();

      expect(bytes, [7, 0, 0, 0, jsonKind, ...utf8.encode('{"a":1}')]);
    });

    test('writes the length with the low byte first', () {
      final bytes = Frame(FrameKind.binary, Uint8List(0x010203)).toBytes();

      expect(bytes.sublist(0, 5), [0x03, 0x02, 0x01, 0x00, binaryKind]);
    });

    test('counts bytes, not characters', () {
      final bytes = Frame.json('żółw').toBytes();

      expect(bytes.sublist(0, 4), [7, 0, 0, 0]);
    });

    test('holds a JSON payload up to the limit and no more', () {
      final atLimit = Frame(FrameKind.json, Uint8List(Frame.maxJsonPayload));
      final over = Frame(FrameKind.json, Uint8List(Frame.maxJsonPayload + 1));
      final binary = Frame(
        FrameKind.binary,
        Uint8List(Frame.maxJsonPayload + 1),
      );

      expect(atLimit.toBytes(), hasLength(Frame.headerSize + 1024 * 1024));
      expect(over.toBytes, throwsArgumentError);
      expect(binary.toBytes(), hasLength(Frame.headerSize + 1024 * 1024 + 1));
    });

    test('has no text when its bytes are not UTF-8', () {
      final frame = Frame(FrameKind.json, Uint8List.fromList([0xC3, 0x28]));

      expect(() => frame.text, isFormatException);
    });
  });

  group('FrameDecoder', () {
    test('reads back what was written', () {
      final image = pattern(300);
      final stream = join([
        Frame.json('{"event":"page"}').toBytes(),
        Frame(FrameKind.binary, image).toBytes(),
      ]);

      final frames = read(FrameDecoder(), stream);

      expect(frames, hasLength(2));
      expect(frames[0].kind, FrameKind.json);
      expect(frames[0].text, '{"event":"page"}');
      expect(frames[1].kind, FrameKind.binary);
      expect(frames[1].payload, image);
    });

    test('takes the stream cut at every point', () {
      final stream = join([
        Frame.json('{"id":1}').toBytes(),
        Frame(FrameKind.binary, pattern(40)).toBytes(),
        Frame.json('').toBytes(),
        Frame.json('{"id":2,"result":{}}').toBytes(),
      ]);
      final decoder = FrameDecoder();

      final frames = [
        for (final byte in stream) ...read(decoder, [byte]),
      ];

      expect(frames.map((f) => f.kind), [
        FrameKind.json,
        FrameKind.binary,
        FrameKind.json,
        FrameKind.json,
      ]);
      expect(frames[0].text, '{"id":1}');
      expect(frames[1].payload, pattern(40));
      expect(frames[2].payload, isEmpty);
      expect(frames[3].text, '{"id":2,"result":{}}');
    });

    test('keeps a long payload that came in pieces', () {
      final image = pattern(200000);
      final stream = Frame(FrameKind.binary, image).toBytes();
      final decoder = FrameDecoder();
      final frames = <Frame>[];

      for (var start = 0; start < stream.length; start += 4096) {
        final end = start + 4096 < stream.length ? start + 4096 : stream.length;
        decoder.add(Uint8List.sublistView(stream, start, end), frames.add);
      }

      expect(frames, hasLength(1));
      expect(frames.single.payload, image);
    });

    test('takes a list of bytes that is not typed data', () {
      final frames = read(FrameDecoder(), [2, 0, 0, 0, jsonKind, 0x7B, 0x7D]);

      expect(frames.single.text, '{}');
    });

    test('hands over nothing until a frame is complete', () {
      final stream = Frame.json('{"id":1}').toBytes();
      final decoder = FrameDecoder();

      expect(read(decoder, stream.sublist(0, 3)), isEmpty);
      expect(read(decoder, stream.sublist(3, 9)), isEmpty);
      expect(read(decoder, const []), isEmpty);
      expect(read(decoder, stream.sublist(9)).single.text, '{"id":1}');
    });

    test('reads a frame with no payload as soon as its header is in', () {
      final decoder = FrameDecoder();

      final frames = read(decoder, header(0, binaryKind));

      expect(frames.single.kind, FrameKind.binary);
      expect(frames.single.payload, isEmpty);
    });

    test('refuses an unknown frame kind, from then on for good', () {
      final decoder = FrameDecoder();

      expect(() => read(decoder, header(3, 7)), isFormatException);
      expect(
        () => read(decoder, Frame.json('{}').toBytes()),
        isFormatException,
      );
    });

    test('refuses a JSON frame over the limit before its payload', () {
      final decoder = FrameDecoder();

      expect(
        () => read(decoder, header(Frame.maxJsonPayload + 1, jsonKind)),
        isFormatException,
      );
    });

    test('reads a JSON frame of exactly the limit', () {
      final text = 'a' * Frame.maxJsonPayload;

      final frames = read(FrameDecoder(), Frame.json(text).toBytes());

      expect(frames.single.payload, hasLength(Frame.maxJsonPayload));
    });

    test('a header that announces gigabytes is refused, not allocated', () {
      final decoder = FrameDecoder();

      expect(
        () => read(decoder, header(0xFFFFFFFF, binaryKind)),
        isFormatException,
      );
    });

    test('refuses a binary frame over the limit it was given', () {
      final none = FrameDecoder(maxBinaryPayload: 0);
      final small = FrameDecoder(maxBinaryPayload: 16);

      expect(read(none, header(0, binaryKind)), hasLength(1));
      expect(() => read(none, header(1, binaryKind)), isFormatException);
      expect(
        read(small, Frame(FrameKind.binary, pattern(16)).toBytes()),
        hasLength(1),
      );
      expect(() => read(small, header(17, binaryKind)), isFormatException);
    });

    test('hands over the frames before a broken one and throws at once', () {
      final decoder = FrameDecoder();
      final stream = join([
        Frame.json('{"event":"page"}').toBytes(),
        header(1, 9),
        [0],
        Frame.json('{"event":"finished"}').toBytes(),
      ]);
      final frames = <Frame>[];

      // No later call is needed to learn of the failure: the helper program
      // may send nothing more for a long time.
      expect(() => decoder.add(stream, frames.add), isFormatException);

      // What follows the broken frame cannot be read, whole or not.
      expect(frames.single.text, '{"event":"page"}');
      expect(() => decoder.add(const [], frames.add), isFormatException);
      expect(frames, hasLength(1));
    });

    test('stays in step with the stream when the receiver throws', () {
      final decoder = FrameDecoder();
      final stream = join([
        Frame.json('{"id":1}').toBytes(),
        Frame.json('{"id":2}').toBytes(),
        Frame.json('{"id":3}').toBytes().sublist(0, 7),
      ]);

      expect(
        () => decoder.add(stream, (frame) => throw StateError(frame.text)),
        throwsStateError,
      );

      final rest = Frame.json('{"id":3}').toBytes().sublist(7);
      expect(read(decoder, rest).single.text, '{"id":3}');
    });
  });
}
