import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io/src/protocol/frame_codec.dart';
import 'package:paper_io/src/protocol/message_reader.dart';
import 'package:paper_io/src/protocol/messages.dart';
import 'package:paper_io/src/protocol/protocol_version.dart';
import 'package:paper_io/src/protocol/request_writer.dart';

/// How long a real program may take over anything in a test.
const patience = Timeout(Duration(seconds: 40));

/// The scanner with [id], as an application holds one it has stored.
ScannerDevice scanner(String id) =>
    ScannerDevice(id: id, name: id, technology: ScannerTechnology.twain);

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

  /// Fails while the helper program is older than its sources: a change in
  /// them would otherwise be tested on the program built before it.
  static void expectBuiltFromSources() => expect(
    sourcesNewerThanBuild(),
    isEmpty,
    reason: 'Build it again: $buildCommand',
  );

  /// The argument that gives the helper program one virtual scanner, `a`,
  /// which behaves during a scan as [scan] says (the fields are listed in
  /// `host/README.md`). The scenario is written to a file in [folder].
  static String scenarioArgument(Map<String, Object?> scan, Directory folder) {
    final scenario = File(
      '${folder.path}${Platform.pathSeparator}scenario.json',
    );
    scenario.writeAsStringSync(
      jsonEncode({
        'devices': [
          {'id': 'a', 'name': 'A', 'technology': 'twain', 'scan': scan},
        ],
      }),
    );
    return '--virtual-scenario=${scenario.path}';
  }

  static Future<RealHost> start(List<String> arguments) async =>
      RealHost._(await Process.start(File(exePath).absolute.path, arguments));

  final Process _process;
  late final StreamSubscription<List<int>> _output;
  final FrameDecoder _decoder = FrameDecoder();
  final Map<int, ({Method method, Completer<Response> response})> _waiting = {};
  final StreamController<EventMessage> _events = StreamController();
  late final StreamIterator<EventMessage> _nextEvent = StreamIterator(
    _events.stream,
  );
  final Completer<void> _outputClosed = Completer();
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
  Future<void> hello({int? idleTimeoutSeconds}) async {
    final response = await call(
      HelloParams(
        protocolVersion: protocolVersion,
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

  Future<EventMessage> nextEvent() async {
    // Throws what [_fail] was given once nothing more can arrive.
    await _nextEvent.moveNext().timeout(
      waitLimit,
      onTimeout: () =>
          throw TimeoutException('No event from the helper program.'),
    );
    return _nextEvent.current;
  }

  /// The events of scan [scanId] up to the one that ends it.
  Future<List<EventMessage>> readScan(int scanId) async {
    final events = <EventMessage>[];
    while (true) {
      final event = await nextEvent();
      if (event.scanId != scanId) {
        throw StateError('An event of scan ${event.scanId}, expected $scanId.');
      }
      events.add(event);
      if (event is! PageEvent) return events;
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
    final message = HostMessage.parse(frame.text);
    if (message.isEvent) {
      _events.add(message.toEvent());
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
