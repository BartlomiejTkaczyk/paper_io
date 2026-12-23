import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// What a frame carries.
enum FrameKind {
  /// One message, as JSON text in UTF-8.
  json(1),

  /// The encoded image of a page. Only the helper program sends these.
  binary(2);

  const FrameKind(this.code);

  /// The byte that names the kind in the frame header.
  final int code;
}

/// One unit of the stream between the plugin and its helper program: the
/// length of the payload (4 bytes, little endian), the kind (1 byte) and
/// the payload.
final class Frame {
  Frame(this.kind, this.payload);

  /// A JSON frame that carries [text].
  Frame.json(String text) : this(FrameKind.json, utf8.encode(text));

  static const int headerSize = 5;

  /// Messages are small. A longer JSON frame means the stream is corrupt.
  static const int maxJsonPayload = 1024 * 1024;

  final FrameKind kind;
  final Uint8List payload;

  /// The payload as text. Throws a [FormatException] if it is not UTF-8.
  String get text => utf8.decode(payload);

  /// The header and the payload, ready to be written to the stream.
  ///
  /// Throws an [ArgumentError] for a JSON payload over [maxJsonPayload] or
  /// a payload whose length does not fit the header.
  Uint8List toBytes() {
    final length = payload.length;
    if (kind == FrameKind.json && length > maxJsonPayload) {
      throw ArgumentError.value(
        length,
        'payload',
        'a JSON frame holds at most $maxJsonPayload bytes',
      );
    }
    if (length > 0xFFFFFFFF) {
      throw ArgumentError.value(length, 'payload', 'does not fit a frame');
    }
    final bytes = Uint8List(headerSize + length);
    ByteData.sublistView(bytes).setUint32(0, length, Endian.little);
    bytes[4] = kind.code;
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
  /// [maxBinaryPayload] is the longest binary frame to accept. A client
  /// that asked for no image data can set it to zero.
  FrameDecoder({this.maxBinaryPayload = defaultMaxBinaryPayload});

  /// The helper program refuses to buffer more than this as well.
  static const int defaultMaxBinaryPayload = 0x7FFFFFFF;

  final int maxBinaryPayload;

  final Uint8List _header = Uint8List(Frame.headerSize);
  int _headerLength = 0;

  /// The kind of the frame whose payload is being read; null while its
  /// header is not complete.
  FrameKind? _kind;
  int _payloadLength = 0;

  /// Grows with the bytes that really arrive, so a corrupt header that
  /// announces gigabytes takes no memory.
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
      if (_kind == null) {
        if (offset == bytes.length) break;
        final take = math.min(
          Frame.headerSize - _headerLength,
          bytes.length - offset,
        );
        _header.setRange(_headerLength, _headerLength + take, bytes, offset);
        _headerLength += take;
        offset += take;
        if (_headerLength < Frame.headerSize) break;
        final failure = _readHeader();
        if (failure != null) {
          _failure = failure;
          break;
        }
      }
      final take = math.min(
        _payloadLength - _payload.length,
        bytes.length - offset,
      );
      if (take > 0) {
        _payload.add(Uint8List.sublistView(bytes, offset, offset + take));
        offset += take;
      }
      if (_payload.length < _payloadLength) break;
      frames.add(Frame(_kind!, _payload.takeBytes()));
      _kind = null;
      _headerLength = 0;
    }
    // Handed over only now, with the whole chunk read: an exception from
    // [onFrame] then leaves the decoder at the right place in the stream.
    frames.forEach(onFrame);
    _throwIfFailed();
  }

  /// Returns what is wrong with the header, or null after setting [_kind]
  /// and [_payloadLength] from it.
  FormatException? _readHeader() {
    final length = ByteData.sublistView(_header).getUint32(0, Endian.little);
    final code = _header[4];
    FrameKind? kind;
    for (final candidate in FrameKind.values) {
      if (candidate.code == code) kind = candidate;
    }
    if (kind == null) {
      return FormatException('Unknown frame kind $code.');
    }
    final limit = kind == FrameKind.json
        ? Frame.maxJsonPayload
        : maxBinaryPayload;
    if (length > limit) {
      return FormatException(
        'A ${kind.name} frame of $length bytes exceeds the limit of $limit.',
      );
    }
    _kind = kind;
    _payloadLength = length;
    return null;
  }

  void _throwIfFailed() {
    final failure = _failure;
    if (failure != null) throw failure;
  }
}
