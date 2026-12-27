import 'dart:async';

import '../model/scan_exception.dart';
import '../protocol/frame_codec.dart';
import '../protocol/message_codec.dart';
import '../protocol/messages.dart';
import 'host_process.dart';
import 'host_scan.dart';

/// The exit codes of a helper program that ended by its own choice: it had
/// nothing to do for too long (0), or a driver ignored cancellation and it
/// made room for a fresh program (4).
const Set<int> _ownEndExitCodes = {0, 4};

/// The number of the request after the one numbered [last]: from 1 up, and
/// from 1 again after the largest number the helper program takes.
int nextRequestId(int last) => last >= maxInt32 ? 1 : last + 1;

/// What is kept of a request until its response comes.
typedef _Waiting = ({
  Method method,
  void Function(Response response) answer,
  void Function(ScanException failure) fail,
});

enum _SessionState {
  /// Reads messages, sends requests and checks responsiveness.
  active,

  /// [HostSession.shutdown] asked the program to end; messages are still read
  /// until output closes.
  closing,

  /// Output ended; waiting briefly for the exit code before failing waits.
  disconnecting,

  /// Every wait has been failed and the session is over.
  ended,
}

/// The conversation with one running helper program, until the program is
/// gone.
final class HostSession {
  HostSession(this._process, this._pingInterval) {
    _process.output.listen(
      _onBytes,
      onError: (Object error) => abandon('could not be read ($error)'),
      onDone: _onOutputEnded,
    );
  }

  final HostProcess _process;
  final Duration _pingInterval;

  final FrameDecoder _decoder = FrameDecoder();

  final Map<int, _Waiting> _pendingRequests = {};
  HostScan? _scan;
  int _lastId = 0;

  Timer? _pingTimer;
  bool _pingPending = false;
  int _missedPingIntervals = 0;

  _SessionState _state = _SessionState.active;
  final Completer<ScanException> _ended = Completer();
  ScanException? _retryableFailure;

  /// False once the session is closing or the program is gone. The next call
  /// then needs a new program.
  bool get isUsable => _state == _SessionState.active;

  bool get _canRead =>
      _state == _SessionState.active || _state == _SessionState.closing;

  bool get _hasPendingWork =>
      _scan != null ||
      _pendingRequests.values.any((waiting) => waiting.method != Method.ping);

  /// Whether [error] came from the program ending by its own choice.
  bool canRetry(ScanException error) => identical(error, _retryableFailure);

  /// Sends [params] and completes with what [read] makes of the result.
  /// [read] runs before the next message of the program is looked at.
  ///
  /// Fails with a [ScanException] if the program answers with an error or
  /// is gone before it answers.
  Future<T> request<R extends ResultBody, T>(
    RequestParams<R> params,
    T Function(R result) read,
  ) {
    // Fails the way everything else did, once it is known how that was.
    if (_state != _SessionState.active) {
      return _ended.future.then((failure) => throw failure);
    }
    final future = _sendRequest(params, read);
    _scheduleHealthCheck();
    return future;
  }

  Future<T> _sendRequest<R extends ResultBody, T>(
    RequestParams<R> params,
    T Function(R result) read,
  ) {
    final id = _lastId = _freeId();
    final bytes = Frame.json(encodeRequest(Request(id, params))).toBytes();
    final result = Completer<T>();
    _pendingRequests[id] = (
      method: params.method,
      answer: (response) {
        final error = response.error;
        if (error != null) {
          result.completeError(scanExceptionOf(error));
        } else {
          // The codec read the result as that of the method of [params].
          result.complete(read(response.result! as R));
        }
      },
      fail: result.completeError,
    );
    _process.write(bytes);
    return result.future;
  }

  /// [onEnd] is called when the scan that [params] asks for has ended.
  ///
  /// Throws a [StateError] while a scan is running or waits to be accepted.
  Future<HostScan> startScan(StartScanParams params, void Function() onEnd) {
    // [_scan] holds one scan. A second one would take its place, and the
    // first would never learn of its end.
    if (_scan != null ||
        _pendingRequests.values.any(
          (waiting) => waiting.method == Method.startScan,
        )) {
      throw StateError('A scan is already running.');
    }
    return request(params, (result) {
      // The first page can come in the same read as this response, so the
      // scan is there to take it before this method's caller runs again.
      return _scan = HostScan(result.scanId, params.output.directory, () {
        // Release the slot before the caller can start another scan.
        _scan = null;
        onEnd();
      }, (scanId) => request(CancelScanParams(scanId: scanId), (_) {}));
    });
  }

  /// Asks the program to end and waits until it is gone. After [limit] it
  /// is ended by force.
  Future<void> shutdown(Duration limit) async {
    if (_state == _SessionState.active) {
      _state = _SessionState.closing;
      _pingTimer?.cancel();
      _pingTimer = null;
      _sendRequest(const ShutdownParams(), (_) {}).ignore();
    }
    try {
      await _ended.future.timeout(limit);
    } on TimeoutException {
      abandon('did not end when asked to');
    }
    // Only a program that is gone has let go of the files it wrote.
    await _process.exitCode.timeout(limit, onTimeout: () => -1);
  }

  /// Ends the program by force and fails everything that waits for it,
  /// naming [what] the program did.
  void abandon(String what) {
    if (_state == _SessionState.ended) return;
    _pingTimer?.cancel();
    _pingTimer = null;
    _process.kill();
    _finish(
      ScanException(
        ScanErrorCategory.driverFailure,
        'The helper program $what, so the client ended it.',
      ),
    );
  }

  int _freeId() {
    var id = nextRequestId(_lastId);
    // After the numbers have started over, one may still be waited for.
    while (_pendingRequests.containsKey(id)) {
      id = nextRequestId(id);
    }
    return id;
  }

  // ---- reading ----

  void _onBytes(List<int> bytes) {
    if (!_canRead) return;
    try {
      _decoder.add(bytes, _onFrame);
    } on FormatException catch (e) {
      abandon('sent data this client cannot read (${e.message})');
    }
  }

  /// Does not throw, as the decoder asks.
  void _onFrame(Frame frame) {
    // Frames that came in one read with the one that ended it all.
    if (!_canRead) return;
    try {
      _onMessage(frame);
    } on FormatException catch (e) {
      abandon('sent a message this client cannot read (${e.message})');
    }
  }

  void _onMessage(Frame frame) {
    final message = HostMessage.parse(frame.text);
    if (message.isEvent) {
      _onEvent(message.toEvent());
      return;
    }
    final id = message.responseId;
    final waiting = _pendingRequests[id];
    if (waiting == null) {
      throw FormatException('a response to no request, id $id');
    }
    // Read before the request is taken off the list: if this throws, the
    // request fails with the others.
    final response = message.toResponse(waiting.method);
    _pendingRequests.remove(id);
    waiting.answer(response);
  }

  void _onEvent(EventMessage event) {
    final scan = _scan;
    if (scan == null || scan.id != event.scanId) {
      throw FormatException('an event of scan ${event.scanId}, not running');
    }
    scan.handleEvent(event);
  }

  Future<void> _onOutputEnded() async {
    if (!_canRead) return;
    final wasClosing = _state == _SessionState.closing;
    _state = _SessionState.disconnecting;
    _pingTimer?.cancel();
    _pingTimer = null;
    int? exitCode;
    try {
      exitCode = await _process.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      // It closed its output but still runs, and nobody can talk to it.
      _process.kill();
    }
    if (wasClosing) {
      _finish(
        const ScanException(
          ScanErrorCategory.cancelled,
          'The helper program was closed before it answered.',
        ),
      );
    } else {
      final failure = _goneBeforeAnswer(exitCode);
      _finish(failure, retryable: _ownEndExitCodes.contains(exitCode));
    }
  }

  static ScanException _goneBeforeAnswer(int? exitCode) => ScanException(
    ScanErrorCategory.driverFailure,
    'The helper program ended while the client was waiting for it'
    '${exitCode == null ? '' : ' (exit code $exitCode)'}.',
  );

  /// Ends every wait with [failure].
  void _finish(ScanException failure, {bool retryable = false}) {
    if (_state == _SessionState.ended) return;
    _state = _SessionState.ended;
    if (retryable) _retryableFailure = failure;
    final waiting = _pendingRequests.values.toList();
    _pendingRequests.clear();
    for (final request in waiting) {
      request.fail(failure);
    }
    _scan?.end(failure);
    _ended.complete(failure);
  }

  // ---- watching ----

  /// Makes sure the program is looked at again in [_pingInterval].
  void _scheduleHealthCheck() {
    if (_state == _SessionState.active) {
      _pingTimer ??= Timer(_pingInterval, _checkHostResponsiveness);
    }
  }

  /// A response to `ping` shows that the program still reads its requests.
  /// How long a driver may take is the program's own business.
  void _checkHostResponsiveness() {
    _pingTimer = null;
    // Nothing is waited for, so nothing is asked: the program counts a ping
    // as work and would never find itself idle.
    if (_state != _SessionState.active || !_hasPendingWork) return;
    if (!_pingPending) {
      _pingPending = true;
      _sendRequest(const PingParams(), (_) {}).whenComplete(() {
        // Any answer will do, also a refusal: the program read the request.
        _pingPending = false;
        _missedPingIntervals = 0;
      }).ignore();
    } else if (++_missedPingIntervals == 2) {
      // Two looks, each a full interval after the one before, and not one
      // deadline: after this isolate was busy for long, the timer can fire
      // before the answer that has been waiting is read.
      abandon('stopped answering');
      return;
    }
    _scheduleHealthCheck();
  }
}
