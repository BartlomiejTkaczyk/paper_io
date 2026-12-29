import 'dart:async';

import '../model/scan_exception.dart';
import '../protocol/frame_codec.dart';
import '../protocol/message_reader.dart';
import '../protocol/messages.dart';
import '../protocol/request_writer.dart';
import 'host_process.dart';
import 'host_scan.dart';
import 'host_watchdog.dart';

/// The exit codes of a helper program that ended by its own choice: it had
/// nothing to do for too long (0), or a driver ignored cancellation and it
/// made room for a fresh program (4).
const Set<int> _ownEndExitCodes = {0, 4};

/// How long a helper program that has closed its output is given to end.
/// After that it is ended by force.
const Duration _exitLimit = Duration(seconds: 2);

/// What is kept of a request until its response comes.
typedef _PendingRequest = ({
  Method method,
  void Function(Response response) answer,
  void Function(ScanException failure) fail,
});

enum _ConnectionState {
  /// Reads messages, sends requests and checks responsiveness.
  active,

  /// [HostConnection.shutdown] asked the program to end; messages are still read
  /// until output closes.
  closing,

  /// Output ended; waiting briefly for the exit code before failing waits.
  disconnecting,

  /// Every wait has been failed and the connection is over.
  ended,
}

/// The conversation with one running helper program, until the program is
/// gone.
final class HostConnection {
  HostConnection(this._process, this._pingInterval) {
    _process.output.listen(
      _onBytes,
      onError: (Object error) => abandon('could not be read ($error)'),
      onDone: _onOutputEnded,
    );
  }

  final HostProcess _process;
  final Duration _pingInterval;

  final FrameDecoder _decoder = FrameDecoder();

  final Map<int, _PendingRequest> _pendingRequests = {};
  HostScan? _scan;

  /// The number of the last request, counted from 1 for each helper
  /// program. No program is sent as many requests as it takes numbers:
  /// more than two thousand million.
  int _lastId = 0;

  late final HostWatchdog _watchdog = HostWatchdog(
    interval: _pingInterval,
    hasPendingWork: () => _hasPendingWork,
    ping: () => _sendRequest(const PingParams(), (_) {}),
    onHung: () => abandon('stopped answering'),
  );

  _ConnectionState _state = _ConnectionState.active;
  final Completer<ScanException> _ended = Completer();
  ScanException? _retryableFailure;

  /// False once the connection is closing or the program is gone. The next call
  /// then needs a new program.
  bool get isUsable => _state == _ConnectionState.active;

  bool get _canRead =>
      _state == _ConnectionState.active || _state == _ConnectionState.closing;

  bool get _hasPendingWork =>
      _scan != null ||
      _pendingRequests.values.any((pending) => pending.method != Method.ping);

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
    if (_state != _ConnectionState.active) {
      return _ended.future.then((failure) => throw failure);
    }
    final future = _sendRequest(params, read);
    _watchdog.watch();
    return future;
  }

  Future<T> _sendRequest<R extends ResultBody, T>(
    RequestParams<R> params,
    T Function(R result) read,
  ) {
    final id = ++_lastId;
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
          (pending) => pending.method == Method.startScan,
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
    if (_state == _ConnectionState.active) {
      _state = _ConnectionState.closing;
      _watchdog.stop();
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
    if (_state == _ConnectionState.ended) return;
    _watchdog.stop();
    _process.kill();
    _finish(
      ScanException(
        ScanErrorCategory.driverFailure,
        'The helper program $what, so the client ended it.',
      ),
    );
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
    final pending = _pendingRequests[id];
    if (pending == null) {
      throw FormatException('a response to no request, id $id');
    }
    // Read before the request is taken off the list: if this throws, the
    // request fails with the others.
    final response = message.toResponse(pending.method);
    _pendingRequests.remove(id);
    pending.answer(response);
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
    final wasClosing = _state == _ConnectionState.closing;
    _state = _ConnectionState.disconnecting;
    _watchdog.stop();
    int? exitCode;
    try {
      exitCode = await _process.exitCode.timeout(_exitLimit);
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
    if (_state == _ConnectionState.ended) return;
    _state = _ConnectionState.ended;
    if (retryable) _retryableFailure = failure;
    final pending = _pendingRequests.values.toList();
    _pendingRequests.clear();
    for (final request in pending) {
      request.fail(failure);
    }
    _scan?.end(failure);
    _ended.complete(failure);
  }
}
