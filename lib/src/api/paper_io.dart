import '../model/scan_exception.dart';
import '../model/scan_output.dart';
import '../model/scan_settings.dart';
import '../model/scanner_capabilities.dart';
import '../model/scanner_device.dart';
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
  PaperIo({PaperIoOptions? options}) : options = options ?? PaperIoOptions();

  final PaperIoOptions options;

  /// The scanners found on this computer.
  ///
  /// A scanner with both a TWAIN and a WIA driver is listed twice; the
  /// application chooses which one to use. A technology that fails does not
  /// hide the scanners of the other.
  ///
  /// Throws a [StateError] while a scan is running.
  Future<List<ScannerDevice>> listDevices() async {
    throw UnimplementedError();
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
    throw UnimplementedError();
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
  }) async {
    throw UnimplementedError();
  }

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
  }) async {
    throw UnimplementedError();
  }

  /// Cancels a running scan, closes the helper program and deletes the
  /// pages the application did not take.
  ///
  /// The instance cannot be used afterwards.
  Future<void> dispose() async {}
}
