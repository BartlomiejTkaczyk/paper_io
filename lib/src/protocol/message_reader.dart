/// Reads the responses and events of `docs/protocol.md` from JSON text.
///
/// The helper program writes them in `MessageCodec.cs`. The requests it
/// answers are written in `request_writer.dart`.
///
/// A field that is absent and a field set to null mean the same. Unknown
/// fields are skipped. Anything else that does not match the protocol is a
/// [FormatException] that names the field.
library;

import 'dart:math' as math;

import '../model/page_size.dart';
import '../model/scan_exception.dart';
import '../model/scan_settings.dart';
import '../model/scanner_device.dart';
import '../model/scanner_info.dart';
import 'json_fields.dart';
import 'messages.dart';
import 'protocol_names.dart';

// ---- responses ----

/// What a failed request means in the model's terms.
///
/// A category this client does not know becomes
/// [ScanErrorCategory.unknown], with its name kept in the message. That
/// includes the two that exist only in responses, `invalidRequest` and
/// `versionMismatch`.
ScanException scanExceptionOf(ErrorInfo error) =>
    _scanException(error.category, error.message);

ScanException _scanException(String category, String message) {
  final known = errorCategoryNames.parse(category);
  if (known != null) return ScanException(known, message);
  return ScanException(
    ScanErrorCategory.unknown,
    '$message (category: $category)',
  );
}

Response _readResponse(JsonFields o, Method method) {
  final id = o.optionalInteger('id');
  final error = o.optionalObject('error');
  if (error != null) {
    return Response.fail(
      id,
      ErrorInfo(error.string('category'), error.string('message')),
    );
  }
  if (id == null) throw missingField('id');
  return Response.ok(id, _readResult(method, o.object('result')));
}

ResultBody _readResult(Method method, JsonFields o) => switch (method) {
  Method.hello => HelloResult(protocolVersion: o.integer('protocolVersion')),
  Method.listDevices => ListDevicesResult([
    for (final item in o.array('devices')) _readDevice(item),
  ]),
  Method.getCapabilities => CapabilitiesResult(_readCapabilities(o)),
  Method.startScan => StartScanResult(scanId: o.integer('scanId')),
  Method.ping || Method.cancelScan || Method.shutdown => const EmptyResult(),
};

ScannerDevice _readDevice(Object? item) {
  if (item is! Map<String, Object?>) {
    throw const FormatException("Field 'devices' must contain objects.");
  }
  final o = JsonFields(item);
  final id = o.string('id');
  if (id.trim().isEmpty) {
    throw const FormatException("Field 'id' must not be blank.");
  }
  return ScannerDevice(
    id: id,
    name: o.string('name'),
    technology: o.enumValue('technology', technologyNames),
  );
}

ScannerInfo _readCapabilities(JsonFields o) => ScannerInfo(
  manufacturer: o.optionalString('manufacturer'),
  model: o.optionalString('model'),
  serialNumber: o.optionalString('serialNumber'),
  methods: o.optionalArray('paperSources')?.map((item) {
    return scanMethodNames.item(item, 'paperSources');
  }).toSet(),
  flatbed: _readSource(o.optionalObject('flatbed')),
  feeder: _readSource(o.optionalObject('feeder')),
  duplex: _readSource(o.optionalObject('duplex')),
);

ScanCapabilities? _readSource(JsonFields? o) {
  if (o == null) return null;
  final area = o.optionalObject('maxScanArea');
  return ScanCapabilities(
    resolutions: _readResolutions(o.optionalArray('resolutions')),
    colorModes: o.optionalArray('colorModes')?.map((item) {
      return colorModeNames.item(item, 'colorModes');
    }).toSet(),
    maxScanArea: area == null ? null : _readScanArea(area),
  );
}

/// The largest area a scan method covers.
///
/// A side longer than `PageSize.maxSideMm` is cut to it. Some feeders take
/// sheets of several metres, and such a scan area must not make the
/// scanner's capabilities unreadable. No page longer than that can be
/// asked for anyway.
PageSize _readScanArea(JsonFields o) {
  final width = math.min(o.number('widthMm'), PageSize.maxSideMm);
  final height = math.min(o.number('heightMm'), PageSize.maxSideMm);
  try {
    return PageSize(width, height);
  } on ArgumentError catch (e) {
    throw FormatException('A page size holds a value out of range: $e');
  }
}

/// The resolutions of [items] that a scan can ask for.
///
/// A scanner can report more than `ScanSettings.maxResolution`. Such
/// a value is left out: a list of what the scanner offers must not hold
/// what no scan can ask for. A list with nothing left says nothing, which
/// is "unknown".
List<int>? _readResolutions(List<Object?>? items) {
  if (items == null) return null;
  final resolutions = <int>[];
  for (final item in items) {
    if (item is! int) {
      throw const FormatException("Field 'resolutions' must contain integers.");
    }
    if (item >= ScanSettings.minResolution &&
        item <= ScanSettings.maxResolution) {
      resolutions.add(item);
    }
  }
  return resolutions.isEmpty ? null : resolutions;
}

// ---- events ----

EventMessage _readEvent(JsonFields o) {
  final name = o.string('event');
  final kind =
      EventKind.parse(name) ??
      (throw FormatException("Unknown event '$name'."));
  final scanId = o.integer('scanId');
  switch (kind) {
    case EventKind.page:
      return _readPage(o, scanId);
    case EventKind.finished:
      return FinishedEvent(
        scanId: scanId,
        pageCount: o.nonNegativeInteger('pageCount'),
      );
    case EventKind.error:
      // An error that cannot be named is still an error to report.
      final failure = _scanException(o.string('category'), o.string('message'));
      return ErrorEvent(
        scanId: scanId,
        category: failure.category,
        message: failure.message,
        pageCount: o.nonNegativeInteger('pageCount'),
      );
  }
}

/// A page event is checked in full: what it says becomes a page the
/// application works with.
PageEvent _readPage(JsonFields o, int scanId) {
  final path = o.string('path');
  if (path.trim().isEmpty) {
    throw const FormatException("Field 'path' must not be blank.");
  }
  return PageEvent(
    scanId: scanId,
    index: o.nonNegativeInteger('index'),
    width: o.positiveInteger('width'),
    height: o.positiveInteger('height'),
    dpiX: o.positiveNumber('dpiX'),
    dpiY: o.positiveNumber('dpiY'),
    colorMode: o.enumValue('colorMode', colorModeNames),
    path: path,
  );
}

// ---- messages from the helper program ----

/// A message from the helper program, read as JSON but not yet as a
/// response or an event.
///
/// The client first has to know which of the two it is, and for a
/// response, which request it answers.
final class HostMessage {
  HostMessage._(this._fields);

  /// Throws a [FormatException] if [json] is not one JSON object.
  factory HostMessage.parse(String json) =>
      HostMessage._(JsonFields.parse(json));

  final JsonFields _fields;

  bool get isEvent => _fields.has('event');

  /// The id of the request a response answers. Null for an event, and for
  /// the error response to a request the helper program could not read.
  int? get responseId => isEvent ? null : _fields.optionalInteger('id');

  /// Throws a [FormatException] if the message is not an event.
  EventMessage toEvent() => _readEvent(_fields);

  /// Throws a [FormatException] if the message is not a response to
  /// [method].
  Response toResponse(Method method) => _readResponse(_fields, method);
}
