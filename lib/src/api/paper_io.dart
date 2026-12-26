import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';

import '../client/host_connection.dart';
import '../client/host_locator.dart';
import '../client/host_process.dart';
import '../model/scan_exception.dart';
import '../model/scan_output.dart';
import '../model/scan_settings.dart';
import '../model/scanned_page.dart';
import '../model/scanner_capabilities.dart';
import '../model/scanner_device.dart';
import 'paper_io_options.dart';
import 'scan_folder.dart';
import 'scan_job.dart';

/// Scans documents on Windows through TWAIN and WIA drivers.
///
/// The drivers run in a separate helper program, never in the application.
/// A driver that crashes or hangs therefore shows up as a [ScanException]
/// with [ScanErrorCategory.driverFailure]; the application keeps running
/// and the next call starts a fresh helper program.
///
/// Every method that talks to a scanner throws a [ScanException] when the
/// operation fails. At most one scan runs at a time.
///
/// The scanned images are files of the plugin's, in the folder `paper_io`
/// in the system's temporary folder. The application reaches each through
/// its `ScannedPage`, after which the plugin deletes the file.
///
/// One instance serves the whole application. Call [dispose] when the
/// application no longer needs it.
class PaperIo {
  /// Starts no helper program; the first call that needs one does. What
  /// a run that crashed left in the scan folder is deleted in the
  /// background.
  PaperIo({PaperIoOptions? options})
    : this._(
        options ?? PaperIoOptions(),
        null,
        null,
        ScanFolder.cleanupInterval,
      );

  /// For the plugin's own tests: [launch] starts the helper program in
  /// place of the one the options name, the scan folder is made under
  /// [scanRoot], and old pages are looked for every [cleanupInterval].
  @visibleForTesting
  PaperIo.forTesting({
    PaperIoOptions? options,
    HostLauncher? launch,
    String? scanRoot,
    Duration cleanupInterval = ScanFolder.cleanupInterval,
  }) : this._(options ?? PaperIoOptions(), launch, scanRoot, cleanupInterval);

  PaperIo._(
    this.options,
    HostLauncher? launch,
    String? scanRoot,
    this._cleanupInterval,
  ) : _connection = HostConnection(
        launch:
            launch ??
            () => startHostProcess(
              locateHost(override: options.hostExecutable),
              options.hostArguments,
            ),
        logFile: options.logFile,
        idleTimeout: options.idleTimeout,
      ),
      _folder = ScanFolder(root: scanRoot, pageLifetime: options.pageLifetime) {
    // What a run that crashed left behind. It does not wait for the first
    // scan, which an application may never make.
    _cleanUp();
  }

  final PaperIoOptions options;

  final HostConnection _connection;
  final ScanFolder _folder;
  final Duration _cleanupInterval;

  Timer? _cleanup;

  /// The cleanup of the scan folder that runs now; null when none does.
  Future<void>? _cleaning;

  /// There from the call that starts a scan; completed and gone once that
  /// scan has ended.
  Completer<void>? _scan;

  Future<void>? _disposing;

  /// The scanners found on this computer.
  ///
  /// A scanner with both a TWAIN and a WIA driver is listed twice; the
  /// application chooses which one to use. A technology that fails does not
  /// hide the scanners of the other.
  ///
  /// Throws a [StateError] while a scan is running.
  Future<List<ScannerDevice>> listDevices() async {
    _check(whileScanning: 'The scanners cannot be listed while a scan runs.');
    return _connection.listDevices();
  }

  /// What [device] reports about itself.
  ///
  /// This asks the driver, which can take several seconds.
  ///
  /// [device] comes from [listDevices] or from a stored
  /// [ScannerDevice.toJson]. A scanner that is no longer there fails with
  /// [ScanErrorCategory.deviceUnavailable].
  ///
  /// Throws a [StateError] while a scan is running.
  Future<ScannerCapabilities> getCapabilities(ScannerDevice device) async {
    _check(whileScanning: 'A scanner cannot be asked while a scan runs.');
    return _connection.getCapabilities(device);
  }

  /// Starts a scan on [device] without showing the driver's window.
  ///
  /// The future completes when the scan has been accepted, not when it is
  /// done; the returned job reports the pages and the end of the scan.
  /// A setting the scanner does not offer ends the job with
  /// [ScanErrorCategory.unsupportedSetting] before anything is scanned.
  ///
  /// Throws a [StateError] while another scan is running.
  Future<ScanJob> scan(
    ScannerDevice device, {
    required ScanSettings settings,
    required ScanOutput output,
  }) => _startScan(device, settings: settings, output: output);

  /// Starts a scan on [device] in which the user chooses the settings in
  /// the driver's own window.
  ///
  /// [parentWindow] is the handle of the application's window, which the
  /// driver's window then stays in front of.
  ///
  /// Closing the driver's window without scanning ends the job with no
  /// pages and no error.
  ///
  /// Throws a [StateError] while another scan is running.
  Future<ScanJob> scanWithDriverUi(
    ScannerDevice device, {
    required ScanOutput output,
    int? parentWindow,
  }) => _startScan(
    device,
    settings: null,
    output: output,
    parentWindow: parentWindow,
  );

  /// Cancels a running scan, closes the helper program and deletes the
  /// pages the application did not take.
  ///
  /// The instance cannot be used afterwards.
  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    _cleanup?.cancel();
    // Ends a running scan.
    await _connection.close();
    await _scan?.future;
    // A cleanup that has read the scan folder before it is closed would
    // take this session for one that is gone. Besides, nothing of the
    // plugin's touches the disk once this method has returned.
    await _cleaning;
    await _folder.close();
  }

  Future<ScanJob> _startScan(
    ScannerDevice device, {
    required ScanSettings? settings,
    required ScanOutput output,
    int? parentWindow,
  }) async {
    _check(whileScanning: 'Another scan is running.');
    _scan = Completer();
    try {
      _openFolder();
      final scan = await _connection.startScan(
        device: device,
        settings: settings,
        output: output,
        directory: _folder.directory,
        parentWindow: parentWindow,
        onEnd: () {
          // The pages wait for the application from now on.
          _folder.scanEnded();
          _scanEnded();
        },
      );
      return _HostScanJob(scan);
    } on Object {
      _scanEnded();
      rethrow;
    }
  }

  void _scanEnded() {
    _scan?.complete();
    _scan = null;
  }

  void _check({required String whileScanning}) {
    if (_disposing != null) throw StateError('This PaperIo was disposed.');
    if (_scan != null) throw StateError(whileScanning);
  }

  /// Makes the folder for the pages when the first scan needs it, and
  /// starts the cleanup that runs as long as the folder is there.
  void _openFolder() {
    if (_folder.isOpen) return;
    try {
      _folder.open();
    } on FileSystemException catch (e) {
      throw ScanException(
        ScanErrorCategory.unknown,
        'The folder for the scanned pages could not be made: ${e.message} '
        '(${e.path})',
      );
    }
    _cleanup = Timer.periodic(_cleanupInterval, (_) => _cleanUp());
  }

  /// Starts a cleanup of the scan folder, unless one is still running.
  void _cleanUp() {
    _cleaning ??= _clean().whenComplete(() => _cleaning = null);
  }

  Future<void> _clean() async {
    await _folder.removeDeadSessions();
    // Before the first scan this session has no folder. The pages of
    // a running scan have no end to count their age from yet.
    if (_folder.isOpen && _scan == null) await _folder.removeExpired();
  }
}

/// A scan of the helper program, as the application sees it.
final class _HostScanJob implements ScanJob {
  _HostScanJob(this._scan);

  final HostScan _scan;

  @override
  Stream<ScannedPage> get pages => _scan.pages;

  @override
  Future<ScanResult> collect() async {
    final pages = <ScannedPage>[];
    ScanException? error;
    final result = Completer<ScanResult>();
    // Throws a [StateError] if the pages already have a listener.
    _scan.pages.listen(
      pages.add,
      onError: (Object e, StackTrace trace) {
        // Only a [ScanException] is an end of the scan that a result can
        // hold. Anything else is a fault, and the caller gets it as one.
        if (e is ScanException) {
          error = e;
        } else {
          result.completeError(e, trace);
        }
      },
      onDone: () {
        if (result.isCompleted) return;
        result.complete(ScanResult(pages: pages, error: error));
      },
    );
    return result.future;
  }

  @override
  Future<void> cancel() => _scan.cancel();
}
