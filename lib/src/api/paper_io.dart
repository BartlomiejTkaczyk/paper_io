import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';

import '../client/host_client.dart';
import '../client/host_locator.dart';
import '../client/host_process.dart';
import '../model/image_format.dart';
import '../model/scan_exception.dart';
import '../model/scan_settings.dart';
import '../model/scanner_device.dart';
import '../model/scanner_info.dart';
import '../storage/scan_folder.dart';
import 'host_scan_job.dart';
import 'paper_io_options.dart';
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
        ScanFolder.defaultCleanupInterval,
      );

  /// For the plugin's own tests: [launch] starts the helper program in
  /// place of the one the options name, the scan folder is made under
  /// [scanRoot], and old pages are looked for every [cleanupInterval].
  @visibleForTesting
  PaperIo.forTesting({
    PaperIoOptions? options,
    HostLauncher? launch,
    String? scanRoot,
    Duration cleanupInterval = ScanFolder.defaultCleanupInterval,
  }) : this._(options ?? PaperIoOptions(), launch, scanRoot, cleanupInterval);

  PaperIo._(
    this.options,
    HostLauncher? launch,
    String? scanRoot,
    Duration cleanupInterval,
  ) : _client = HostClient(
        launch:
            launch ??
            () => startHostProcess(
              locateHost(override: options.hostExecutable),
              options.hostArguments,
            ),
        logFile: options.logFile,
        idleTimeout: options.idleTimeout,
      ),
      _folder = ScanFolder(
        root: scanRoot,
        pageLifetime: options.pageLifetime,
        cleanupInterval: cleanupInterval,
      ) {
    // What a run that crashed left behind. It does not wait for the first
    // scan, which an application may never make.
    _folder.startCleanup();
  }

  final PaperIoOptions options;

  final HostClient _client;
  final ScanFolder _folder;

  /// There from the call that starts a scan; completed and gone once that
  /// scan has ended.
  Completer<void>? _scanInProgress;

  Future<void>? _disposing;

  /// The scanners found on this computer.
  ///
  /// A scanner with both a TWAIN and a WIA driver is listed twice; the
  /// application chooses which one to use. A technology that fails does not
  /// hide the scanners of the other.
  ///
  /// Throws a [StateError] while a scan is running.
  Future<List<ScannerDevice>> listDevices() async {
    _throwIfDisposedOrScanning(
      'The scanners cannot be listed while a scan runs.',
    );
    return _client.listDevices();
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
  Future<ScannerInfo> getScannerInfo(ScannerDevice device) async {
    _throwIfDisposedOrScanning('A scanner cannot be asked while a scan runs.');
    return _client.getScannerInfo(device);
  }

  /// Starts a scan on [device] without showing the driver's window.
  ///
  /// The future completes when the scan has been accepted, not when it is
  /// done; the returned job reports the pages and the end of the scan.
  /// The pages are saved as images in [format].
  ///
  /// A setting the scanner does not offer ends the job with
  /// [ScanErrorCategory.unsupportedSetting] before anything is scanned.
  ///
  /// Throws a [StateError] while another scan is running.
  Future<ScanJob> scan(
    ScannerDevice device, {
    required ScanSettings settings,
    required ImageFormat format,
  }) => _startScan(device, settings: settings, format: format);

  /// Starts a scan on [device] in which the user chooses the settings in
  /// the driver's own window.
  ///
  /// The pages are saved as images in [format], which the driver's window
  /// does not ask about.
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
    required ImageFormat format,
    int? parentWindow,
  }) => _startScan(
    device,
    settings: null,
    format: format,
    parentWindow: parentWindow,
  );

  /// Cancels a running scan, closes the helper program and deletes the
  /// pages the application did not take.
  ///
  /// The instance cannot be used afterwards.
  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    // Ends a running scan.
    await _client.close();
    await _scanInProgress?.future;
    await _folder.close();
  }

  Future<ScanJob> _startScan(
    ScannerDevice device, {
    required ScanSettings? settings,
    required ImageFormat format,
    int? parentWindow,
  }) async {
    _throwIfDisposedOrScanning('Another scan is running.');
    _scanInProgress = Completer();
    try {
      final directory = _beginScanInFolder();
      final scan = await _client.startScan(
        device: device,
        settings: settings,
        format: format,
        directory: directory,
        parentWindow: parentWindow,
        onEnd: _scanEnded,
      );
      return HostScanJob(scan, format);
    } on Object {
      _scanEnded();
      rethrow;
    }
  }

  /// The scan has ended, or it could not be started.
  void _scanEnded() {
    // The pages wait for the application from now on.
    _folder.endScan();
    _scanInProgress?.complete();
    _scanInProgress = null;
  }

  /// Throws a [StateError] for an instance that was disposed, and one that
  /// says [scanningMessage] while a scan runs or is being started.
  void _throwIfDisposedOrScanning(String scanningMessage) {
    if (_disposing != null) throw StateError('This PaperIo was disposed.');
    if (_scanInProgress != null) throw StateError(scanningMessage);
  }

  /// Where the helper program is to write the pages of the scan that is
  /// being started.
  String _beginScanInFolder() {
    try {
      return _folder.beginScan();
    } on FileSystemException catch (e) {
      throw ScanException(
        ScanErrorCategory.unknown,
        'The folder for the scanned pages could not be made: ${e.message} '
        '(${e.path})',
      );
    }
  }
}
