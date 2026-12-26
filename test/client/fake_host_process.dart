import 'dart:async';

import 'package:paper_io/paper_io.dart';
import 'package:paper_io/src/client/host_process.dart';
import 'package:paper_io/src/protocol/frame_codec.dart';
import 'package:paper_io/src/protocol/message_codec.dart';
import 'package:paper_io/src/protocol/messages.dart';

/// The scanner of a program set up by [withScanner], and a scan to ask it
/// for.
final device = ScannerDevice(
  id: 'twain:A',
  name: 'A',
  technology: ScannerTechnology.twain,
);
final capabilities = ScannerCapabilities(
  model: 'A',
  paperSources: {PaperSource.flatbed},
  flatbed: SourceCapabilities(resolutions: [100, 300]),
);
final settings = ScanSettings(
  paperSource: PaperSource.flatbed,
  resolution: 300,
  colorMode: ColorMode.grayscale,
  pageSize: PageSize.a4,
);
final output = ScanOutput(format: ImageFormat.png);

/// Makes [host] a program with one scanner, [device]. It accepts every scan
/// and numbers the scans from 1.
void withScanner(FakeHostProcess host) {
  var scans = 0;
  host.on(Method.listDevices, (request) {
    host.reply(request, ListDevicesResult([device]));
  });
  host.on(Method.getCapabilities, (request) {
    host.reply(request, CapabilitiesResult(capabilities));
  });
  host.on(Method.startScan, (request) {
    host.reply(request, StartScanResult(scanId: ++scans));
  });
}

/// The event for page [index] of a scan made with [settings], saved at
/// [path].
PageEvent pageEvent(int index, String path, {int scanId = 1}) => PageEvent(
  scanId: scanId,
  index: index,
  width: 2480,
  height: 3508,
  dpiX: 300,
  dpiY: 300,
  colorMode: ColorMode.grayscale,
  format: ImageFormat.png,
  path: path,
);

/// A helper program that lives in the test: it reads the requests of the
/// client and writes what the test tells it to.
///
/// Left alone it is a healthy program with nothing to do: it accepts
/// `hello`, answers `ping` and `cancelScan`, and ends on `shutdown`. What it
/// does with another request, or instead of this, a test says with [on].
/// A request with nothing set for it gets no answer.
final class FakeHostProcess implements HostProcess {
  FakeHostProcess() {
    on(Method.hello, (request) {
      reply(
        request,
        const HelloResult(protocolVersion: 1, hostVersion: 'fake'),
      );
    });
    on(Method.ping, (request) => reply(request));
    on(Method.cancelScan, (request) => reply(request));
    on(Method.shutdown, (request) {
      reply(request);
      exit(0);
    });
  }

  final StreamController<List<int>> _output = StreamController();
  final Completer<int> _exit = Completer();
  final FrameDecoder _decoder = FrameDecoder();
  final Map<Method, void Function(Request request)> _handlers = {};
  bool _reads = true;

  /// Every request the program has read, in order.
  final List<Request> requests = [];

  /// Whether the client ended the program by force.
  bool killed = false;

  bool get hasExited => _exit.isCompleted;

  /// The requests for [method], in order.
  List<Request> requestsFor(Method method) => [
    for (final request in requests)
      if (request.params.method == method) request,
  ];

  // ---- what the test tells the program ----

  /// From now on [handler] deals with the requests for [method].
  void on(Method method, void Function(Request request) handler) =>
      _handlers[method] = handler;

  /// From now on requests for [method] get no answer.
  void leaveUnanswered(Method method) => _handlers.remove(method);

  /// The program hangs: it keeps running but reads nothing more.
  void hang() => _reads = false;

  /// Answers [request] with [result].
  void reply(Request request, [ResultBody result = const EmptyResult()]) =>
      send(encodeResponse(Response.ok(request.id, result)));

  /// Answers [request] with an error.
  void refuse(Request request, String category, String message) => send(
    encodeResponse(Response.fail(request.id, ErrorInfo(category, message))),
  );

  void emit(EventMessage event) => send(encodeEvent(event));

  /// Writes one JSON frame.
  void send(String json) => sendBytes(Frame.json(json).toBytes());

  /// Writes [bytes] as they are; the client gets them in one read.
  void sendBytes(List<int> bytes) {
    if (!_output.isClosed) _output.add(bytes);
  }

  /// The program closes its output but keeps running.
  void closeOutput() => _output.close();

  /// The program ends with [code], as after a crash or by its own choice.
  void exit(int code) {
    if (hasExited) return;
    _exit.complete(code);
    _output.close();
  }

  // ---- what the client sees ----

  @override
  Stream<List<int>> get output => _output.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(List<int> bytes) {
    if (hasExited || !_reads) return;
    _decoder.add(bytes, (frame) {
      final request = decodeRequest(frame.text);
      requests.add(request);
      _handlers[request.params.method]?.call(request);
    });
  }

  @override
  void kill() {
    if (hasExited) return;
    killed = true;
    exit(-1);
  }
}

/// Starts [FakeHostProcess]es and remembers them.
final class FakeHostLauncher {
  /// [prepare] sets up each program before the client talks to it.
  FakeHostLauncher([this.prepare]);

  void Function(FakeHostProcess host)? prepare;

  /// Thrown in place of starting a program, while it is set.
  Object? failure;

  /// Every program that was started, in order.
  final List<FakeHostProcess> started = [];

  FakeHostProcess get last => started.last;

  Future<HostProcess> launch() async {
    final failure = this.failure;
    if (failure != null) throw failure;
    final host = FakeHostProcess();
    prepare?.call(host);
    started.add(host);
    return host;
  }
}
