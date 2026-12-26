import 'dart:async';
import 'dart:io' show pid;

import '../model/scan_exception.dart';
import '../model/scan_output.dart';
import '../model/scan_settings.dart';
import '../model/scanner_capabilities.dart';
import '../model/scanner_device.dart';
import '../protocol/frame_codec.dart';
import '../protocol/message_codec.dart';
import '../protocol/messages.dart';
import '../protocol/protocol_version.dart';
import 'host_process.dart';

/// The largest whole number the helper program takes in a request.
const int _maxInt32 = 0x7FFFFFFF;

/// The exit codes of a helper program that ended by its own choice: it had
/// nothing to do for too long (0), or a driver ignored cancellation and it
/// made room for a fresh program (4).
const Set<int> _ownEndExitCodes = {0, 4};

/// [timeout] in the whole seconds that `hello` takes.
///
/// A part of a second counts as a full one, because 0 means "never" to the
/// helper program. A time too long for the protocol becomes the longest it
/// can say.
///
/// Throws an [ArgumentError] for a [timeout] below zero.
int toIdleTimeoutSeconds(Duration timeout) {
  if (timeout.isNegative) {
    throw ArgumentError.value(timeout, 'timeout', 'must not be below zero');
  }
  final part = timeout.inMicroseconds % Duration.microsecondsPerSecond;
  final seconds = timeout.inSeconds + (part == 0 ? 0 : 1);
  return seconds > _maxInt32 ? _maxInt32 : seconds;
}

/// The number of the request after the one numbered [last]: from 1 up, and
/// from 1 again after the largest number the helper program takes.
int nextRequestId(int last) => last >= _maxInt32 ? 1 : last + 1;

/// Whether [path] names a file directly in [folder], whichever slashes and
/// letter case the two are written with.
///
/// The helper program names a page by joining the folder it was given and
/// a file name, so the two are compared as text. A path that reaches the
/// folder another way, through `..` or from the working directory, does not
/// count, and neither does one that ends in `.` or `..` and so names a
/// folder.
bool isFileIn(String path, String folder) {
  final cut = path.lastIndexOf(RegExp(r'[\\/]'));
  if (cut < 0) return false;
  final name = path.substring(cut + 1);
  if (name.isEmpty || name == '.' || name == '..') return false;
  return _spelledOneWay(path.substring(0, cut)) == _spelledOneWay(folder);
}

/// [folder] without the separator it may end with, as the root of a drive
/// does.
String _spelledOneWay(String folder) => folder
    .replaceAll('/', r'\')
    .replaceFirst(RegExp(r'\\+$'), '')
    .toLowerCase();

/// The plugin's line to its helper program.
///
/// Starts the program when it is first needed and says `hello`. From then
/// on it turns calls into requests, and the responses and events of the
/// program into results, pages and [ScanException]s.
///
/// The program can go away at any moment: a driver takes it down, it hangs,
/// or it ends by itself after being idle. A program that ends, sends
/// something that breaks the protocol or stops answering fails whatever was
/// waiting for it with [ScanErrorCategory.driverFailure], and the next call
/// starts a fresh one. A scan that was broken off this way is not repeated.
///
/// A request can cross the program's own end, after being idle or after a
/// driver ignored cancellation. It is then made once more, of the new
/// program. A request to scan is not: were the program at work on it after
/// all, the scanner would take in paper twice.
final class HostConnection {
  /// [launch] starts the helper program. [logFile] and [idleTimeout] go to
  /// it in `hello`.
  ///
  /// While something is waited for, a response or the end of a scan, the
  /// program is sent a `ping` every [pingInterval]. A program that leaves a
  /// ping unanswered for two more intervals is taken for hung and ended.
  ///
  /// [shutdownLimit] is how long [close] waits for the program to end by
  /// itself. The program gives a driver 7 seconds to stop and needs some
  /// more to tidy up.
  ///
  /// Throws an [ArgumentError] for an [idleTimeout] below zero.
  HostConnection({
    required this._launch,
    this._logFile,
    Duration idleTimeout = const Duration(minutes: 5),
    this._pingInterval = const Duration(seconds: 5),
    this._shutdownLimit = const Duration(seconds: 15),
  }) : _idleTimeoutSeconds = toIdleTimeoutSeconds(idleTimeout);

  final HostLauncher _launch;
  final String? _logFile;
  final int _idleTimeoutSeconds;
  final Duration _pingInterval;
  final Duration _shutdownLimit;

  /// The helper program that has answered `hello`. It may be gone by now.
  _Session? _session;

  /// The helper program that runs but has not answered `hello` yet, kept
  /// for [close], which does not wait for that answer.
  _Session? _startingSession;

  /// Not null while a helper program is being started, so that calls made
  /// at the same time share the one program.
  Future<_Session>? _starting;

  Future<void>? _closing;

  /// The scanners the helper program finds on this computer.
  Future<List<ScannerDevice>> listDevices() => _send(
    (session) => session.request(
      const ListDevicesParams(),
      (result) => (result as ListDevicesResult).devices,
    ),
  );

  /// What [device] reports about itself.
  Future<ScannerCapabilities> getCapabilities(ScannerDevice device) => _send(
    (session) => session.request(
      GetCapabilitiesParams(deviceId: device.id),
      (result) => (result as CapabilitiesResult).capabilities,
    ),
  );

  /// Starts a scan on [device] whose pages are written to [directory], an
  /// absolute path.
  ///
  /// With [settings] the scan runs without the driver's window. With null
  /// the driver shows its window, in front of the window with the handle
  /// [parentWindow], and the user chooses the settings there.
  ///
  /// The future completes when the helper program has accepted the scan. A
  /// program that ends before that fails it, and the scan is not asked for
  /// again.
  ///
  /// A page the program reports anywhere but directly in [directory] breaks
  /// the protocol: the program is ended and the scan with it.
  ///
  /// Throws a [StateError] while another scan is running or being started.
  Future<HostScan> startScan({
    required ScannerDevice device,
    required ScanSettings? settings,
    required ScanOutput output,
    required String directory,
    int? parentWindow,
  }) async {
    final params = StartScanParams(
      deviceId: device.id,
      useDriverUi: settings == null,
      parentWindow: parentWindow,
      settings: settings,
      output: OutputSettings.file(output, directory: directory),
    );
    final session = await _ready();
    return session.startScan(params, directory);
  }

  /// Asks the helper program to end, which cancels a running scan, and
  /// waits until it is gone. A program that does not end in time is ended
  /// by force.
  ///
  /// Every other method throws a [StateError] afterwards.
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    // The answer to `hello` may never come, so it is not waited for.
    await _startingSession?.shutdown(_shutdownLimit);
    try {
      // A program that does not run yet is ended by [_start], once it does.
      await _starting;
    } on Object {
      // Whoever asked for that program is told.
    }
    await _session?.shutdown(_shutdownLimit);
  }

  /// Makes a request of a helper program that is there, a new one if
  /// needed. Only for a request that does no harm when it is made twice.
  Future<T> _send<T>(Future<T> Function(_Session session) request) async {
    final session = await _ready();
    try {
      return await request(session);
    } on ScanException catch (e) {
      if (!identical(e, session.ownEnd)) rethrow;
      // The program was ending by its own choice just as the request was on
      // its way. Once more, then.
      return request(await _ready());
    }
  }

  /// A helper program that has answered `hello` and is still there.
  Future<_Session> _ready() {
    if (_closing != null) throw StateError(_closedMessage);
    final session = _session;
    if (session != null && session.isUsable) return Future.value(session);
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<_Session> _start() async {
    final session = _Session(await _launch(), _pingInterval);
    if (_closing != null) {
      // [close] came before the program ran, and waits for this.
      await session.shutdown(_shutdownLimit);
      throw StateError(_closedMessage);
    }
    _startingSession = session;
    try {
      final version = await session.request(
        HelloParams(
          protocolVersion: protocolVersion,
          logFile: _logFile,
          idleTimeoutSeconds: _idleTimeoutSeconds,
          // The program ends when this process is gone, however it went.
          parentProcessId: pid,
        ),
        (result) => (result as HelloResult).protocolVersion,
      );
      if (version != protocolVersion) {
        throw ScanException(
          ScanErrorCategory.driverFailure,
          'The helper program speaks protocol $version, this client '
          'protocol $protocolVersion.',
        );
      }
    } on ScanException catch (e) {
      // [close] has ended the program.
      if (_closing != null) throw StateError(_closedMessage);
      session.abandon('did not accept this client');
      // A program that ended or hung has said so already.
      if (e.category == ScanErrorCategory.driverFailure) rethrow;
      throw ScanException(
        ScanErrorCategory.driverFailure,
        'The helper program did not accept this client: ${e.message}',
      );
    } on Object {
      // Such as a `hello` that cannot be sent. Nobody else knows of this
      // program, so nobody else would end it.
      session.abandon('could not be told hello');
      rethrow;
    } finally {
      _startingSession = null;
    }
    // The answer came just as [close] began to end the program.
    if (_closing != null) throw StateError(_closedMessage);
    return _session = session;
  }

  static const String _closedMessage =
      'The connection to the helper program was closed.';
}

/// A page of a scan, as the helper program reported it. Its numbers
/// describe the image itself, not what was asked for.
final class HostPage {
  HostPage._(PageEvent event, this.path)
    : index = event.index,
      width = event.width,
      height = event.height,
      dpiX = event.dpiX,
      dpiY = event.dpiY,
      colorMode = event.colorMode,
      format = event.format;

  /// The position in scan order, from zero.
  final int index;

  final int width;
  final int height;
  final double dpiX;
  final double dpiY;
  final ColorMode colorMode;
  final ImageFormat format;

  /// The finished file, directly in the folder the scan was started with.
  final String path;
}

/// A scan the helper program accepted.
final class HostScan {
  HostScan._(this._id, this._directory, this._requestCancel);

  final int _id;

  /// Where the helper program was asked to write the pages.
  final String _directory;

  final Future<void> Function(int scanId) _requestCancel;
  final StreamController<HostPage> _pages = StreamController();
  bool _hasEnded = false;

  /// The pages in scan order.
  ///
  /// The stream closes when the scan ends. If the scan was broken off, it
  /// reports a [ScanException] first; the pages before it stay valid.
  ///
  /// Can be listened to once. Pages that arrive before that, or while the
  /// listener is paused, are kept and reported later.
  Stream<HostPage> get pages => _pages.stream;

  /// Asks the helper program to stop the scan, which then ends with
  /// [ScanErrorCategory.cancelled]. Does nothing once the scan has ended.
  Future<void> cancel() async {
    if (_hasEnded) return;
    try {
      await _requestCancel(_id);
    } on ScanException {
      // The helper program is gone, which [pages] reports.
    }
  }

  void _end(ScanException? failure) {
    _hasEnded = true;
    if (failure != null) _pages.addError(failure);
    _pages.close();
  }
}

/// What is kept of a request until its response comes.
typedef _Waiting = ({
  Method method,
  void Function(Response response) answer,
  void Function(ScanException failure) fail,
});

/// The conversation with one running helper program, until the program is
/// gone.
final class _Session {
  _Session(this._process, this._pingInterval) {
    _process.output.listen(
      _onBytes,
      onError: (Object error) => abandon('could not be read ($error)'),
      onDone: _onOutputEnded,
    );
  }

  final HostProcess _process;
  final Duration _pingInterval;

  /// The client asks for pages as files only, so no image data may come.
  final FrameDecoder _decoder = FrameDecoder(maxBinaryPayload: 0);

  final Map<int, _Waiting> _waiting = {};
  HostScan? _scan;
  int _lastId = 0;

  Timer? _pingTimer;

  /// The ping that has no answer yet.
  int? _pingId;
  int _looksWithoutAnswer = 0;

  /// Set once nothing more is read from the program or written to it.
  bool _over = false;

  /// Set by [shutdown]: the end of the program is then what was asked for.
  bool _closing = false;

  /// What everything that waited was failed with. Set a moment after
  /// [_over], once the exit code is known.
  ScanException? _failure;

  /// Completes when [_failure] is set.
  final Completer<void> _ended = Completer();

  /// False once the program is gone or was given up. The next call then
  /// needs a new program.
  bool get isUsable => !_over;

  /// What the requests without a response failed with, if the program
  /// ended by its own choice.
  ScanException? ownEnd;

  /// Sends [params] and completes with what [read] makes of the result.
  /// [read] runs before the next message of the program is looked at.
  ///
  /// Fails with a [ScanException] if the program answers with an error or
  /// is gone before it answers.
  Future<T> request<T>(RequestParams params, T Function(ResultBody) read) {
    // Fails the way everything else did, once it is known how that was.
    if (_over) return _ended.future.then((_) => throw _failure!);
    final id = _lastId = _freeId();
    final bytes = Frame.json(encodeRequest(Request(id, params))).toBytes();
    final result = Completer<T>();
    _waiting[id] = (
      method: params.method,
      answer: (response) {
        final error = response.error;
        if (error != null) {
          result.completeError(scanExceptionOf(error));
        } else {
          result.complete(read(response.result!));
        }
      },
      fail: result.completeError,
    );
    _process.write(bytes);
    _watch();
    return result.future;
  }

  /// [directory] is where [params] asks for the pages.
  ///
  /// Throws a [StateError] while a scan is running or waits to be accepted.
  Future<HostScan> startScan(StartScanParams params, String directory) {
    // [_scan] holds one scan. A second one would take its place, and the
    // first would never learn of its end.
    if (_scan != null ||
        _waiting.values.any((waiting) => waiting.method == Method.startScan)) {
      throw StateError('A scan is already running.');
    }
    return request(params, (result) {
      // The first page can come in the same read as this response, so the
      // scan is there to take it before this method's caller runs again.
      return _scan = HostScan._(
        (result as StartScanResult).scanId,
        directory,
        (scanId) => request<void>(CancelScanParams(scanId: scanId), (_) {}),
      );
    });
  }

  /// Asks the program to end and waits until it is gone. After [limit] it
  /// is ended by force.
  Future<void> shutdown(Duration limit) async {
    if (!_over) {
      _closing = true;
      request<void>(const ShutdownParams(), (_) {}).ignore();
    }
    await _ended.future.timeout(
      limit,
      onTimeout: () => abandon('did not end when asked to'),
    );
    // Only a program that is gone has let go of the files it wrote.
    await _process.exitCode.timeout(limit, onTimeout: () => -1);
  }

  /// Ends the program by force and fails everything that waits for it,
  /// naming [what] the program did.
  void abandon(String what) {
    if (_over) return;
    _over = true;
    _pingTimer?.cancel();
    _process.kill();
    _endAll(
      ScanException(
        ScanErrorCategory.driverFailure,
        'The helper program $what, so the client ended it.',
      ),
    );
  }

  int _freeId() {
    var id = nextRequestId(_lastId);
    // After the numbers have started over, one may still be waited for.
    while (_waiting.containsKey(id)) {
      id = nextRequestId(id);
    }
    return id;
  }

  // ---- reading ----

  void _onBytes(List<int> bytes) {
    if (_over) return;
    try {
      _decoder.add(bytes, _onFrame);
    } on FormatException catch (e) {
      abandon('sent data this client cannot read (${e.message})');
    }
  }

  /// Does not throw, as the decoder asks.
  void _onFrame(Frame frame) {
    // Frames that came in one read with the one that ended it all.
    if (_over) return;
    try {
      _onMessage(frame);
    } on FormatException catch (e) {
      abandon('sent a message this client cannot read (${e.message})');
    }
  }

  void _onMessage(Frame frame) {
    if (frame.kind == FrameKind.binary) {
      throw const FormatException('image data, which is never asked for');
    }
    final message = HostMessage.parse(frame.text);
    if (message.isEvent) {
      _onEvent(message.toEvent());
      return;
    }
    final id = message.responseId;
    final waiting = _waiting[id];
    if (waiting == null) {
      throw FormatException('a response to no request, id $id');
    }
    // Read before the request is taken off the list: if this throws, the
    // request fails with the others.
    final response = message.toResponse(waiting.method);
    _waiting.remove(id);
    waiting.answer(response);
  }

  void _onEvent(EventMessage event) {
    final scan = _scan;
    if (scan == null || scan._id != event.scanId) {
      throw FormatException('an event of scan ${event.scanId}, not running');
    }
    switch (event) {
      case PageEvent():
        final path = event.path;
        if (path == null) {
          throw const FormatException('a page as image data, not as a file');
        }
        // Whoever takes the page deletes its file, and only the files in
        // the folder of the scan are there to be deleted.
        if (!isFileIn(path, scan._directory)) {
          throw FormatException('a page outside the folder of its scan, $path');
        }
        scan._pages.add(HostPage._(event, path));
      case FinishedEvent():
        _scan = null;
        scan._end(null);
      case ErrorEvent():
        _scan = null;
        scan._end(ScanException(event.category, event.message));
    }
  }

  Future<void> _onOutputEnded() async {
    if (_over) return;
    _over = true;
    _pingTimer?.cancel();
    int? exitCode;
    try {
      exitCode = await _process.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      // It closed its output but still runs, and nobody can talk to it.
      _process.kill();
    }
    if (_closing) {
      _endAll(
        const ScanException(
          ScanErrorCategory.cancelled,
          'The helper program was closed before it answered.',
        ),
      );
    } else {
      final failure = _goneBeforeAnswer(exitCode);
      if (_ownEndExitCodes.contains(exitCode)) ownEnd = failure;
      _endAll(failure);
    }
  }

  static ScanException _goneBeforeAnswer(int? exitCode) => ScanException(
    ScanErrorCategory.driverFailure,
    'The helper program ended while the client was waiting for it'
    '${exitCode == null ? '' : ' (exit code $exitCode)'}.',
  );

  /// Ends every wait with [failure].
  void _endAll(ScanException failure) {
    _failure = failure;
    final waiting = _waiting.values.toList();
    _waiting.clear();
    for (final request in waiting) {
      request.fail(failure);
    }
    final scan = _scan;
    _scan = null;
    scan?._end(failure);
    _ended.complete();
  }

  // ---- watching ----

  /// Makes sure the program is looked at again in [_pingInterval].
  void _watch() => _pingTimer ??= Timer(_pingInterval, _look);

  /// A response to `ping` shows that the program still reads its requests.
  /// How long a driver may take is the program's own business.
  void _look() {
    _pingTimer = null;
    // A program that was asked to end stops answering; [shutdown] waits.
    if (_over || _closing) return;
    final requests = _waiting.length - (_pingId == null ? 0 : 1);
    // Nothing is waited for, so nothing is asked: the program counts a ping
    // as work and would never find itself idle.
    if (requests == 0 && _scan == null) return;
    if (_pingId == null) {
      request<void>(const PingParams(), (_) {}).whenComplete(() {
        // Any answer will do, also a refusal: the program read the request.
        _pingId = null;
        _looksWithoutAnswer = 0;
      }).ignore();
      _pingId = _lastId;
    } else if (++_looksWithoutAnswer == 2) {
      // Two looks, each a full interval after the one before, and not one
      // deadline: after this isolate was busy for long, the timer can fire
      // before the answer that has been waiting is read.
      abandon('stopped answering');
      return;
    }
    _watch();
  }
}
