import 'dart:async';

/// Finds out whether a helper program still reads its requests, while
/// something is waited for from it.
///
/// A response to `ping` shows that the program reads its requests. How long
/// a driver may take is the program's own business.
///
/// Every interval in which something is waited for, the program is sent a
/// `ping`, unless the one before is still unanswered. A program that leaves
/// a ping unanswered for two more intervals is reported as hung.
final class HostWatchdog {
  HostWatchdog({
    required this._interval,
    required this._hasPendingWork,
    required this._ping,
    required this._onHung,
  });

  final Duration _interval;

  /// Whether anything but a ping is waited for.
  final bool Function() _hasPendingWork;

  /// Sends a `ping`. The future completes, well or not, when the program
  /// has answered or is gone.
  final Future<void> Function() _ping;

  /// Called once, for a program that has stopped answering.
  final void Function() _onHung;

  /// Not null while a look at the program is due.
  Timer? _timer;

  bool _stopped = false;
  bool _pingPending = false;
  int _missedIntervals = 0;

  /// Makes sure the program is looked at again in an interval. Called for
  /// every request, as only a program that is waited for is looked at.
  ///
  /// Does nothing after [stop].
  void watch() {
    if (!_stopped) _timer ??= Timer(_interval, _check);
  }

  /// Ends the watch for good.
  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
  }

  void _check() {
    _timer = null;
    // Nothing is waited for, so nothing is asked: the program counts a ping
    // as work and would never find itself idle.
    if (!_hasPendingWork()) return;
    if (!_pingPending) {
      _pingPending = true;
      _ping().whenComplete(() {
        // Any answer will do, also a refusal: the program read the request.
        _pingPending = false;
        _missedIntervals = 0;
      }).ignore();
    } else if (++_missedIntervals == 2) {
      // Two looks, each a full interval after the one before, and not one
      // deadline: after this isolate was busy for long, the timer can fire
      // before the answer that has been waiting is read.
      _onHung();
      return;
    }
    watch();
  }
}
