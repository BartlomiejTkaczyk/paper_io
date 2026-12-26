import 'dart:async';
import 'dart:io' show pid;

import '../model/scan_exception.dart';
import '../model/scan_job.dart';
import '../model/scan_output.dart';
import '../model/scan_settings.dart';
import '../model/scanned_page.dart';
import '../model/scanner_capabilities.dart';
import '../model/scanner_device.dart';
import '../protocol/frame_codec.dart';
import '../protocol/message_codec.dart';
import '../protocol/messages.dart';
import '../protocol/protocol_version.dart';
import 'host_process.dart';

part 'host_scan.dart';
part 'host_session.dart';

/// The largest whole number the helper program takes in a request.
const int _maxInt32 = 0x7FFFFFFF;

/// [timeout] in the whole seconds that `hello` takes.
///
/// A part of a second counts as a full one, because 0 means "never" to the
/// helper program. A time too long for the protocol becomes the longest it
/// can say.
///
/// [timeout] is not below zero; `PaperIoOptions` refuses such a time.
int toIdleTimeoutSeconds(Duration timeout) {
  final part = timeout.inMicroseconds % Duration.microsecondsPerSecond;
  final seconds = timeout.inSeconds + (part == 0 ? 0 : 1);
  return seconds > _maxInt32 ? _maxInt32 : seconds;
}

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
  HostSession? _session;

  /// The helper program that runs but has not answered `hello` yet, kept
  /// for [close], which does not wait for that answer.
  HostSession? _startingSession;

  /// Not null while a helper program is being started, so that calls made
  /// at the same time share the one program.
  Future<HostSession>? _starting;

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
  /// [onEnd] is called once, when the accepted scan has ended, whether or
  /// not anyone listens to its pages. It runs before [HostScan.pages]
  /// reports the end, and the next scan can be started from within it.
  ///
  /// Throws a [StateError] while another scan is running or being started.
  Future<HostScan> startScan({
    required ScannerDevice device,
    required ScanSettings? settings,
    required ScanOutput output,
    required String directory,
    required void Function() onEnd,
    int? parentWindow,
  }) async {
    final params = StartScanParams(
      deviceId: device.id,
      useDriverUi: settings == null,
      parentWindow: parentWindow,
      settings: settings,
      output: OutputSettings(output, directory: directory),
    );
    final session = await _ensureSession();
    return session.startScan(params, onEnd);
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
  Future<T> _send<T>(Future<T> Function(HostSession session) request) async {
    final session = await _ensureSession();
    try {
      return await request(session);
    } on ScanException catch (e) {
      if (!session.canRetry(e)) rethrow;
      // The program was ending by its own choice just as the request was on
      // its way. Once more, then.
      return request(await _ensureSession());
    }
  }

  /// A helper program that has answered `hello` and is still there.
  Future<HostSession> _ensureSession() {
    if (_closing != null) throw StateError(_closedMessage);
    final session = _session;
    if (session != null && session.isUsable) return Future.value(session);
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<HostSession> _start() async {
    final session = HostSession(await _launch(), _pingInterval);
    if (_closing != null) {
      // [close] came before the program ran, and waits for this.
      await session.shutdown(_shutdownLimit);
      throw StateError(_closedMessage);
    }
    _startingSession = session;
    try {
      await _sayHello(session);
    } on ScanException {
      // [close] has ended the program.
      if (_closing != null) throw StateError(_closedMessage);
      session.abandon('did not accept this client');
      rethrow;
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

  /// Tells the program of [session] who this client is.
  ///
  /// Fails with [ScanErrorCategory.driverFailure] unless the program accepts
  /// the client and speaks its protocol.
  Future<void> _sayHello(HostSession session) async {
    final int version;
    try {
      version = await session.request(
        HelloParams(
          protocolVersion: protocolVersion,
          logFile: _logFile,
          idleTimeoutSeconds: _idleTimeoutSeconds,
          // The program ends when this process is gone, however it went.
          parentProcessId: pid,
        ),
        (result) => (result as HelloResult).protocolVersion,
      );
    } on ScanException catch (e) {
      // A program that ended or hung has said so already.
      if (e.category == ScanErrorCategory.driverFailure) rethrow;
      throw ScanException(
        ScanErrorCategory.driverFailure,
        'The helper program did not accept this client: ${e.message}',
      );
    }
    if (version != protocolVersion) {
      throw ScanException(
        ScanErrorCategory.driverFailure,
        'The helper program speaks protocol $version, this client '
        'protocol $protocolVersion.',
      );
    }
  }

  static const String _closedMessage =
      'The connection to the helper program was closed.';
}
