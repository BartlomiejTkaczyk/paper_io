import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// One unit of the stream between the plugin and its helper program: the
/// length of the payload (4 bytes, little endian), the kind (1 byte) and
/// the payload. There is one kind, a message as JSON text in UTF-8.
final class Frame {
  Frame(this.payload);

  /// A frame that carries [text].
  Frame.json(String text) : this(utf8.encode(text));

  static const int headerSize = 5;

  /// The byte that names the kind in the frame header.
  static const int jsonKind = 1;

  /// Messages are small. A longer frame means the stream is corrupt.
  static const int maxJsonPayload = 1024 * 1024;

  final Uint8List payload;

  /// The payload as text. Throws a [FormatException] if it is not UTF-8.
  String get text => utf8.decode(payload);

  /// The header and the payload, ready to be written to the stream.
  ///
  /// Throws an [ArgumentError] for a payload over [maxJsonPayload].
  Uint8List toBytes() {
    final length = payload.length;
    if (length > maxJsonPayload) {
      throw ArgumentError.value(
        length,
        'payload',
        'a JSON frame holds at most $maxJsonPayload bytes',
      );
    }
    final bytes = Uint8List(headerSize + length);
    ByteData.sublistView(bytes).setUint32(0, length, Endian.little);
    bytes[4] = jsonKind;
    bytes.setRange(headerSize, bytes.length, payload);
    return bytes;
  }
}

/// Cuts the bytes read from a stream into frames. The bytes may arrive
/// split at any point.
///
/// A stream that breaks the framing rules cannot be read any further, as
/// nothing says where the next frame starts. From then on [add] throws the
/// same [FormatException].
///
/// The decoder is not told when the stream ends. A frame that the end of
/// the stream cut short is never returned; to the client the end of the
/// stream means that the helper program is gone, wherever it fell.
final class FrameDecoder {
  final Uint8List _header = Uint8List(Frame.headerSize);
  int _headerLength = 0;

  /// The length of the payload being read; null while the header of its
  /// frame is not complete.
  int? _payloadLength;

  /// Grows with the bytes that really arrive.
  final BytesBuilder _payload = BytesBuilder();

  FormatException? _failure;

  /// Takes the next bytes of the stream and hands the frames they complete
  /// to [onFrame], in order.
  ///
  /// Throws a [FormatException] for an unknown frame kind and for a frame
  /// that is longer than allowed. The frames that were complete before such
  /// a frame are handed over first, so the failure is reported in the same
  /// call and nothing that arrived whole is lost.
  ///
  /// [onFrame] should not throw: the frames after the one it threw for are
  /// then dropped.
  void add(List<int> chunk, void Function(Frame frame) onFrame) {
    _throwIfFailed();
    final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    final frames = <Frame>[];
    var offset = 0;
    while (true) {
      var length = _payloadLength;
      if (length == null) {
        if (offset == bytes.length) break;
        final take = math.min(
          Frame.headerSize - _headerLength,
          bytes.length - offset,
        );
        _header.setRange(_headerLength, _headerLength + take, bytes, offset);
        _headerLength += take;
        offset += take;
        if (_headerLength < Frame.headerSize) break;
        try {
          length = _payloadLength = _readHeader();
        } on FormatException catch (e) {
          _failure = e;
          break;
        }
      }
      final take = math.min(length - _payload.length, bytes.length - offset);
      if (take > 0) {
        _payload.add(Uint8List.sublistView(bytes, offset, offset + take));
        offset += take;
      }
      if (_payload.length < length) break;
      frames.add(Frame(_payload.takeBytes()));
      _payloadLength = null;
      _headerLength = 0;
    }
    // Handed over only now, with the whole chunk read: an exception from
    // [onFrame] then leaves the decoder at the right place in the stream.
    frames.forEach(onFrame);
    _throwIfFailed();
  }

  /// The length of the payload that the complete header announces.
  int _readHeader() {
    final length = ByteData.sublistView(_header).getUint32(0, Endian.little);
    final kind = _header[4];
    if (kind != Frame.jsonKind) {
      throw FormatException('Unknown frame kind $kind.');
    }
    if (length > Frame.maxJsonPayload) {
      throw FormatException(
        'A frame of $length bytes exceeds the limit of '
        '${Frame.maxJsonPayload}.',
      );
    }
    return length;
  }

  void _throwIfFailed() {
    final failure = _failure;
    if (failure != null) throw failure;
  }
}
