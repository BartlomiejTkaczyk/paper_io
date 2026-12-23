import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:paper_io/src/protocol/frame_codec.dart';
import 'package:paper_io/src/protocol/message_codec.dart';
import 'package:paper_io/src/protocol/messages.dart';
import 'package:paper_io/src/protocol/protocol_version.dart';

/// An event as it arrived, with the bytes of the page when they followed
/// it.
final class ReceivedEvent {
  ReceivedEvent(this.message, this.data);

  final EventMessage message;
  final Uint8List? data;
}

/// The built `paper_io_host.exe`, started by the Dart runtime and driven
/// over its standard streams with the protocol layer of `lib/`.
///
/// Every wait has a limit, so a helper program that stays silent fails a
/// test instead of holding it up.
final class RealHost {
  RealHost._(this._process) {
    _output = _process.stdout.listen(
      _onBytes,
      onDone: () {
        _outputClosed.complete();
        _fail(StateError('The helper program closed its output.'));
      },
    );
    // The helper program writes nothing there, and a write that fails
    // because it is gone shows as the missing response.
    _process.stderr.drain<void>().ignore();
    _process.stdin.done.ignore();
  }

  /// Where `dotnet build host/PaperIo.Host.sln` puts the helper program.
  static const String exePath =
      'host/src/PaperIo.Host/bin/Debug/net462/paper_io_host.exe';

  static const String buildCommand = 'dotnet build host/PaperIo.Host.sln';

  /// How long a response, an event or the end of the process may take.
  static const Duration waitLimit = Duration(seconds: 20);

  /// Why the helper program cannot be started, or null when it is built.
  static String? get notBuilt => File(exePath).existsSync()
      ? null
      : 'paper_io_host.exe is not built. Run: $buildCommand';

  /// The source files of the helper program that changed after it was
  /// built. With any of them, the tests would check an old program.
  static List<String> sourcesNewerThanBuild() {
    final built = File(exePath).lastModifiedSync();
    bool isSource(File file) {
      final path = file.path.replaceAll(r'\', '/');
      if (path.contains('/bin/') || path.contains('/obj/')) return false;
      return path.endsWith('.cs') || path.endsWith('.csproj');
    }

    final sources = Directory('host/src')
        .listSync(recursive: true)
        .whereType<File>()
        .where(isSource);
    return [
      for (final file in sources)
        if (file.lastModifiedSync().isAfter(built)) file.path,
    ];
  }

  static Future<RealHost> start(List<String> arguments) async =>
      RealHost._(await Process.start(File(exePath).absolute.path, arguments));

  final Process _process;
  late final StreamSubscription<List<int>> _output;
  final FrameDecoder _decoder = FrameDecoder();
  final Map<int, ({Method method, Completer<Response> response})> _waiting = {};
  final StreamController<ReceivedEvent> _events = StreamController();
  late final StreamIterator<ReceivedEvent> _nextEvent = StreamIterator(
    _events.stream,
  );
  final Completer<void> _outputClosed = Completer();
  PageEvent? _pageWithoutData;
  Object? _failure;
  int _lastId = 0;

  /// Completes when the helper program has closed its output, which is how
  /// the client learns that it is gone.
  Future<void> get outputClosed => _outputClosed.future.timeout(waitLimit);

  Future<int> get exitCode => _process.exitCode.timeout(waitLimit);

  /// Sends a request and waits for its response.
  Future<Response> call(RequestParams params, {Duration limit = waitLimit}) {
    final failure = _failure;
    if (failure != null) return Future.error(failure);
    final id = ++_lastId;
    final response = Completer<Response>();
    _waiting[id] = (method: params.method, response: response);
    _process.stdin.add(
      Frame.json(encodeRequest(Request(id, params))).toBytes(),
    );
    return response.future.timeout(
      limit,
      onTimeout: () => throw TimeoutException(
        'No response to request $id (${params.method.wireName}).',
        limit,
      ),
    );
  }

  /// Sends `hello`, which has to come first, and expects it to be accepted.
  Future<void> hello({required String tempDir, int? idleTimeoutSeconds}) async {
    final response = await call(
      HelloParams(
        protocolVersion: protocolVersion,
        tempDir: tempDir,
        idleTimeoutSeconds: idleTimeoutSeconds,
      ),
    );
    final error = response.error;
    if (error != null) {
      throw StateError('hello failed: ${error.category}: ${error.message}');
    }
  }

  /// Starts a scan, expects the request to be accepted and returns the
  /// number of the scan.
  Future<int> startScan(StartScanParams params) async {
    final response = await call(params);
    final error = response.error;
    if (error != null) {
      throw StateError('startScan failed: ${error.category}: ${error.message}');
    }
    return (response.result! as StartScanResult).scanId;
  }

  Future<ReceivedEvent> nextEvent() async {
    // Throws what [_fail] was given once nothing more can arrive.
    await _nextEvent.moveNext().timeout(
      waitLimit,
      onTimeout: () =>
          throw TimeoutException('No event from the helper program.'),
    );
    return _nextEvent.current;
  }

  /// The events of scan [scanId] up to the one that ends it.
  Future<List<ReceivedEvent>> readScan(int scanId) async {
    final events = <ReceivedEvent>[];
    while (true) {
      final event = await nextEvent();
      if (event.message.scanId != scanId) {
        throw StateError(
          'An event of scan ${event.message.scanId}, expected $scanId.',
        );
      }
      events.add(event);
      if (event.message is! PageEvent) return events;
    }
  }

  /// Stops taking the output of the helper program, like an application
  /// that is busy.
  void pauseReading() => _output.pause();

  void resumeReading() => _output.resume();

  /// Closes the input of the helper program, like a client that went away.
  Future<void> closeInput() => _process.stdin.close();

  /// Ends the helper program if it is still running.
  Future<void> dispose() async {
    _process.kill();
    await _process.exitCode;
    await _output.cancel();
  }

  void _onBytes(List<int> bytes) {
    try {
      _decoder.add(bytes, (frame) {
        // The decoder asks for a callback that does not throw.
        try {
          _onFrame(frame);
        } on Object catch (error) {
          _fail(error);
        }
      });
    } on FormatException catch (error) {
      _fail(error);
    }
  }

  void _onFrame(Frame frame) {
    if (frame.kind == FrameKind.binary) {
      final page = _pageWithoutData;
      if (page == null) {
        throw StateError('Page bytes without a page event before them.');
      }
      if (frame.payload.length != page.byteLength) {
        throw StateError(
          'A page of ${frame.payload.length} bytes, '
          'announced as ${page.byteLength}.',
        );
      }
      _pageWithoutData = null;
      _events.add(ReceivedEvent(page, frame.payload));
      return;
    }
    if (_pageWithoutData != null) {
      throw StateError('A page event without the bytes it announced.');
    }
    final message = HostMessage.parse(frame.text);
    if (message.isEvent) {
      final event = message.toEvent();
      if (event is PageEvent && event.byteLength != null) {
        _pageWithoutData = event;
      } else {
        _events.add(ReceivedEvent(event, null));
      }
      return;
    }
    final asked = _waiting[message.responseId];
    if (asked == null) {
      throw StateError('A response to no request: ${frame.text}');
    }
    // If this throws, the request fails with the others in [_fail].
    final response = message.toResponse(asked.method);
    _waiting.remove(message.responseId);
    asked.response.complete(response);
  }

  /// Nothing more can be read: every wait for a response or an event, open
  /// now or started later, ends with [reason].
  void _fail(Object reason) {
    _failure ??= reason;
    for (final asked in _waiting.values) {
      asked.response.completeError(reason);
    }
    _waiting.clear();
    if (_events.isClosed) return;
    _events.addError(reason);
    _events.close();
  }
}
