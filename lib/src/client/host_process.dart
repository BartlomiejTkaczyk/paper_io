import 'dart:async';
import 'dart:io';

import '../model/scan_exception.dart';

/// A running helper program, reduced to what the connection needs from it.
/// Tests put a stand-in behind this.
abstract interface class HostProcess {
  /// What the helper program writes to its standard output. The stream
  /// ends when the program is gone, however it went.
  Stream<List<int>> get output;

  /// Sends [bytes] to the standard input of the helper program.
  ///
  /// Does not throw. Bytes for a program that is gone are dropped; that it
  /// is gone shows as the end of [output].
  void write(List<int> bytes);

  /// Completes with the exit code once the program has ended.
  Future<int> get exitCode;

  /// Ends the program at once. Does nothing if it has already ended.
  void kill();
}

/// Starts a helper program.
typedef HostLauncher = Future<HostProcess> Function();

/// Starts the helper program at [executable] as a child of this process.
///
/// Throws a [ScanException] with [ScanErrorCategory.driverFailure] if it
/// cannot be started, for one because the file is not there.
Future<HostProcess> startHostProcess(
  String executable,
  List<String> arguments,
) async {
  final Process process;
  try {
    process = await Process.start(executable, arguments);
  } on ProcessException catch (e) {
    throw ScanException(
      ScanErrorCategory.driverFailure,
      'The helper program could not be started ($executable): ${e.message}',
    );
  }
  return _ChildProcess(process);
}

final class _ChildProcess implements HostProcess {
  _ChildProcess(this._process) {
    // The helper program writes nothing to its standard error, but a pipe
    // nobody reads must not be what stops a library that does.
    _process.stderr.drain<void>().ignore();
    // A write to a program that is gone fails here; see [write].
    _process.stdin.done.ignore();
    // Lets go of the pipe to a program that is gone.
    _process.exitCode.then((_) => _process.stdin.close()).ignore();
  }

  final Process _process;

  @override
  Stream<List<int>> get output => _process.stdout;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  void write(List<int> bytes) {
    try {
      _process.stdin.add(bytes);
    } on StateError {
      // The input was closed after the program ended.
    }
  }

  @override
  void kill() => _process.kill();
}
