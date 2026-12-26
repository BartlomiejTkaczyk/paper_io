part of 'host_connection.dart';

/// The exit codes of a helper program that ended by its own choice: it had
/// nothing to do for too long (0), or a driver ignored cancellation and it
/// made room for a fresh program (4).
const Set<int> _ownEndExitCodes = {0, 4};

/// The number of the request after the one numbered [last]: from 1 up, and
/// from 1 again after the largest number the helper program takes.
int nextRequestId(int last) => last >= _maxInt32 ? 1 : last + 1;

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

  final FrameDecoder _decoder = FrameDecoder();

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

  /// [onEnd] is called when the scan that [params] asks for has ended.
  ///
  /// Throws a [StateError] while a scan is running or waits to be accepted.
  Future<HostScan> startScan(StartScanParams params, void Function() onEnd) {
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
        params.output.directory,
        () {
          // Release the slot before the caller can start another scan.
          _scan = null;
          onEnd();
        },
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
    scan._handleEvent(event);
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
    _scan?._end(failure);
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
