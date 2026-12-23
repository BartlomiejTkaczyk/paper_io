/// The messages of `docs/protocol.md`. The helper program has the same
/// set in `Messages.cs`.
library;

import '../model/scan_exception.dart';
import '../model/scan_output.dart';
import '../model/scan_settings.dart';
import '../model/scanner_capabilities.dart';
import '../model/scanner_device.dart';

/// The requests.
enum Method {
  hello('hello'),
  ping('ping'),
  listDevices('listDevices'),
  getCapabilities('getCapabilities'),
  startScan('startScan'),
  cancelScan('cancelScan'),
  shutdown('shutdown');

  const Method(this.wireName);

  /// The name in a message. Spelled out, so that renaming a value in the
  /// code cannot change the protocol.
  final String wireName;

  /// The request that messages call [wireName], or null if there is none.
  static Method? parse(String wireName) {
    for (final method in values) {
      if (method.wireName == wireName) return method;
    }
    return null;
  }
}

/// The events.
enum EventKind {
  page('page'),
  finished('finished'),
  error('error');

  const EventKind(this.wireName);

  /// The name in a message.
  final String wireName;

  /// The event that messages call [wireName], or null if there is none.
  static EventKind? parse(String wireName) {
    for (final kind in values) {
      if (kind.wireName == wireName) return kind;
    }
    return null;
  }
}

/// The error categories that exist only in responses, next to the names
/// of [ScanErrorCategory].
abstract final class ProtocolErrors {
  /// The request is malformed, out of range or not allowed right now.
  static const String invalidRequest = 'invalidRequest';

  /// The client and the helper program speak different protocol versions.
  static const String versionMismatch = 'versionMismatch';
}

// ---- requests ----

final class Request {
  const Request(this.id, this.params);

  /// Chosen by the client; the response repeats it.
  final int id;

  final RequestParams params;
}

sealed class RequestParams {
  const RequestParams();

  Method get method;
}

/// Has to be the first request.
final class HelloParams extends RequestParams {
  const HelloParams({
    required this.protocolVersion,
    this.logFile,
    this.tempDir,
    this.idleTimeoutSeconds,
    this.parentProcessId,
  });

  final int protocolVersion;
  final String? logFile;

  /// The folder for the temporary files of memory delivery.
  final String? tempDir;

  /// Zero keeps the helper program running with nothing to do; null
  /// leaves it at its default.
  final int? idleTimeoutSeconds;

  /// The helper program ends when this process is gone.
  final int? parentProcessId;

  @override
  Method get method => Method.hello;
}

final class PingParams extends RequestParams {
  const PingParams();

  @override
  Method get method => Method.ping;
}

final class ListDevicesParams extends RequestParams {
  const ListDevicesParams();

  @override
  Method get method => Method.listDevices;
}

final class GetCapabilitiesParams extends RequestParams {
  const GetCapabilitiesParams({required this.deviceId});

  final String deviceId;

  @override
  Method get method => Method.getCapabilities;
}

final class StartScanParams extends RequestParams {
  /// Throws an [ArgumentError] without [settings], unless [useDriverUi] is
  /// set.
  StartScanParams({
    required this.deviceId,
    this.useDriverUi = false,
    this.parentWindow,
    this.settings,
    required this.output,
  }) {
    if (settings == null && !useDriverUi) {
      throw ArgumentError.notNull('settings');
    }
  }

  final String deviceId;

  /// Whether the driver shows its own window, in which the user chooses
  /// the settings.
  final bool useDriverUi;

  /// The handle of the application's window, the parent of the driver's.
  final int? parentWindow;

  final ScanSettings? settings;
  final OutputSettings output;

  @override
  Method get method => Method.startScan;
}

final class CancelScanParams extends RequestParams {
  const CancelScanParams({required this.scanId});

  final int scanId;

  @override
  Method get method => Method.cancelScan;
}

final class ShutdownParams extends RequestParams {
  const ShutdownParams();

  @override
  Method get method => Method.shutdown;
}

/// How the helper program hands over the pages of a scan.
enum Delivery {
  /// As files in [OutputSettings.directory].
  file,

  /// As a binary frame after each page event.
  memory,
}

/// The image format of a scan and the way its pages are delivered.
///
/// The format and the JPEG quality come from a [ScanOutput], which has
/// already checked them.
final class OutputSettings {
  /// The pages are saved as files in [directory].
  OutputSettings.file(
    ScanOutput output, {
    required String this.directory,
    this.fileNamePrefix = defaultFileNamePrefix,
  }) : delivery = Delivery.file,
       format = output.format,
       jpegQuality = output.jpegQuality;

  /// Each page follows its event as a binary frame.
  OutputSettings.memory(ScanOutput output)
    : delivery = Delivery.memory,
      format = output.format,
      jpegQuality = output.jpegQuality,
      directory = null,
      fileNamePrefix = defaultFileNamePrefix;

  static const String defaultFileNamePrefix = 'page';

  final Delivery delivery;
  final ImageFormat format;
  final int jpegQuality;

  /// The absolute path of the folder for the files. Null for
  /// [Delivery.memory].
  final String? directory;

  /// What the file names start with. Used only for [Delivery.file].
  final String fileNamePrefix;
}

// ---- responses ----

/// The answer to one request: a [result] or an [error], never both.
final class Response {
  const Response.ok(int this.id, ResultBody this.result) : error = null;

  const Response.fail(this.id, ErrorInfo this.error) : result = null;

  /// Null only when the helper program could not read the request's id.
  final int? id;

  final ResultBody? result;
  final ErrorInfo? error;
}

sealed class ResultBody {
  const ResultBody();
}

/// The result of `ping`, `cancelScan` and `shutdown`.
final class EmptyResult extends ResultBody {
  const EmptyResult();
}

final class HelloResult extends ResultBody {
  const HelloResult({required this.protocolVersion, required this.hostVersion});

  final int protocolVersion;
  final String hostVersion;
}

final class ListDevicesResult extends ResultBody {
  ListDevicesResult(List<ScannerDevice> devices)
    : devices = List.unmodifiable(devices);

  final List<ScannerDevice> devices;
}

final class CapabilitiesResult extends ResultBody {
  const CapabilitiesResult(this.capabilities);

  final ScannerCapabilities capabilities;
}

final class StartScanResult extends ResultBody {
  const StartScanResult({required this.scanId});

  final int scanId;
}

/// Why a request failed.
final class ErrorInfo {
  const ErrorInfo(this.category, this.message);

  /// The category as the protocol names it: the name of a
  /// [ScanErrorCategory] or one of [ProtocolErrors].
  final String category;

  /// A description in English, for diagnostics.
  final String message;
}

// ---- events ----

/// What the helper program reports about a running scan.
sealed class EventMessage {
  const EventMessage({required this.scanId});

  final int scanId;

  EventKind get kind;
}

/// A page is ready: as a file at [path] or as [byteLength] bytes that
/// follow, never both. Its numbers describe the image itself, not what was
/// asked for.
final class PageEvent extends EventMessage {
  /// A page saved as a file, for [Delivery.file].
  const PageEvent.file({
    required super.scanId,
    required this.index,
    required this.width,
    required this.height,
    required this.dpiX,
    required this.dpiY,
    required this.colorMode,
    required this.format,
    required String this.path,
  }) : byteLength = null;

  /// A page sent in the binary frame that follows, for [Delivery.memory].
  const PageEvent.memory({
    required super.scanId,
    required this.index,
    required this.width,
    required this.height,
    required this.dpiX,
    required this.dpiY,
    required this.colorMode,
    required this.format,
    required int this.byteLength,
  }) : path = null;

  /// The position in scan order, from zero.
  final int index;

  final int width;
  final int height;
  final double dpiX;
  final double dpiY;
  final ColorMode colorMode;
  final ImageFormat format;

  /// The finished file. Null for a page sent in memory.
  final String? path;

  /// The size of the binary frame that follows. Null for a page saved as
  /// a file.
  final int? byteLength;

  @override
  EventKind get kind => EventKind.page;
}

/// The scan ended well.
final class FinishedEvent extends EventMessage {
  const FinishedEvent({required super.scanId, required this.pageCount});

  final int pageCount;

  @override
  EventKind get kind => EventKind.finished;
}

/// The scan was broken off.
final class ErrorEvent extends EventMessage {
  const ErrorEvent({
    required super.scanId,
    required this.category,
    required this.message,
    required this.pageCount,
  });

  final ScanErrorCategory category;
  final String message;

  /// The pages delivered before the error. They stay valid.
  final int pageCount;

  @override
  EventKind get kind => EventKind.error;
}
