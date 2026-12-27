/// Turns the messages of `docs/protocol.md` into JSON text and back.
///
/// Every message goes both ways, as in the helper program's
/// `MessageSerializer.cs`: the client writes requests and reads responses
/// and events, its tests do the opposite to play the helper program, and
/// the examples in `protocol_fixtures/` are read and written back on both
/// sides.
///
/// A field that is absent and a field set to null mean the same. Unknown
/// fields are skipped. Anything else that does not match the protocol is a
/// [FormatException] that names the field.
library;

import 'dart:convert';
import 'dart:math' as math;

import '../model/page_size.dart';
import '../model/scan_exception.dart';
import '../model/scan_output.dart';
import '../model/scan_settings.dart';
import '../model/scanner_capabilities.dart';
import '../model/scanner_device.dart';
import 'json_fields.dart';
import 'messages.dart';
import 'protocol_names.dart';

// ---- requests ----

/// Throws an [ArgumentError] for an id, a scan id, an idle timeout or a
/// process id that does not fit in 32 bits. The helper program keeps these
/// in 32 bits and would refuse the request; with such an id it could not
/// even say which request it refused.
String encodeRequest(Request request) => jsonEncode({
  'id': _int32(request.id, 'id'),
  'method': request.params.method.wireName,
  'params': _writeParams(request.params),
});

int _int32(int value, String name) =>
    RangeError.checkValueInInterval(value, minInt32, maxInt32, name);

int? _optionalInt32(int? value, String name) =>
    value == null ? null : _int32(value, name);

/// Throws a [FormatException] if [json] is not a request.
Request decodeRequest(String json) {
  final message = JsonFields.parse(json);
  final id = message.integer('id');
  final name = message.string('method');
  final method =
      Method.parse(name) ?? (throw FormatException("Unknown method '$name'."));
  final params = message.optionalObject('params') ?? JsonFields(const {});
  return Request(id, _readParams(method, params));
}

Map<String, Object?> _writeParams(RequestParams params) => switch (params) {
  HelloParams p => {
    'protocolVersion': p.protocolVersion,
    'logFile': ?p.logFile,
    'idleTimeoutSeconds': ?_optionalInt32(
      p.idleTimeoutSeconds,
      'idleTimeoutSeconds',
    ),
    'parentProcessId': ?_optionalInt32(p.parentProcessId, 'parentProcessId'),
  },
  GetCapabilitiesParams p => {'deviceId': p.deviceId},
  StartScanParams p => {
    'deviceId': p.deviceId,
    'useDriverUi': p.useDriverUi,
    'parentWindow': ?p.parentWindow,
    if (p.settings case final settings?) 'settings': _writeSettings(settings),
    'output': _writeOutput(p.output),
  },
  CancelScanParams p => {'scanId': _int32(p.scanId, 'scanId')},
  PingParams() || ListDevicesParams() || ShutdownParams() => const {},
};

RequestParams _readParams(Method method, JsonFields p) => switch (method) {
  Method.hello => HelloParams(
    protocolVersion: p.integer('protocolVersion'),
    logFile: p.optionalString('logFile'),
    idleTimeoutSeconds: p.optionalInteger('idleTimeoutSeconds'),
    parentProcessId: p.optionalInteger('parentProcessId'),
  ),
  Method.ping => const PingParams(),
  Method.listDevices => const ListDevicesParams(),
  Method.getCapabilities => GetCapabilitiesParams(
    deviceId: p.string('deviceId'),
  ),
  Method.startScan => _readStartScan(p),
  Method.cancelScan => CancelScanParams(scanId: p.integer('scanId')),
  Method.shutdown => const ShutdownParams(),
};

StartScanParams _readStartScan(JsonFields p) {
  final useDriverUi = p.optionalBool('useDriverUi') ?? false;
  final settings = p.optionalObject('settings');
  if (settings == null && !useDriverUi) throw missingField('settings');
  return StartScanParams(
    deviceId: p.string('deviceId'),
    useDriverUi: useDriverUi,
    parentWindow: p.optionalInteger('parentWindow'),
    settings: settings == null ? null : _readSettings(settings),
    output: _readOutput(p.object('output')),
  );
}

/// Written field by field and not with `ScanSettings.toJson`, so that the
/// way an application stores its profiles can change without changing the
/// protocol.
Map<String, Object?> _writeSettings(ScanSettings s) => {
  'paperSource': paperSourceNames.nameOf(s.paperSource),
  'resolution': s.resolution,
  'colorMode': colorModeNames.nameOf(s.colorMode),
  'pageSize': _writeSize(s.pageSize),
  'brightness': s.brightness,
  'contrast': s.contrast,
  'unsupportedResolution': unsupportedResolutionPolicyNames.nameOf(
    s.unsupportedResolution,
  ),
  'oversizedPage': oversizedPagePolicyNames.nameOf(s.oversizedPage),
};

ScanSettings _readSettings(JsonFields o) {
  try {
    return ScanSettings(
      paperSource: o.named('paperSource', paperSourceNames),
      resolution: o.integer('resolution'),
      colorMode: o.named('colorMode', colorModeNames),
      pageSize: _readSize(o.object('pageSize')),
      brightness: o.optionalInteger('brightness') ?? 0,
      contrast: o.optionalInteger('contrast') ?? 0,
      unsupportedResolution:
          o.optionalNamed(
            'unsupportedResolution',
            unsupportedResolutionPolicyNames,
          ) ??
          UnsupportedResolutionPolicy.reject,
      oversizedPage:
          o.optionalNamed('oversizedPage', oversizedPagePolicyNames) ??
          OversizedPagePolicy.reject,
    );
  } on ArgumentError catch (e) {
    throw FormatException("Field 'settings' holds a value out of range: $e");
  }
}

Map<String, Object?> _writeOutput(OutputSettings o) => {
  'format': imageFormatNames.nameOf(o.format),
  'jpegQuality': o.jpegQuality,
  'directory': o.directory,
  'fileNamePrefix': o.fileNamePrefix,
};

OutputSettings _readOutput(JsonFields o) {
  final ScanOutput output;
  try {
    output = ScanOutput(
      format: o.named('format', imageFormatNames),
      jpegQuality:
          o.optionalInteger('jpegQuality') ?? ScanOutput.defaultJpegQuality,
    );
  } on ArgumentError catch (e) {
    throw FormatException("Field 'output' holds a value out of range: $e");
  }
  return OutputSettings(
    output,
    directory: o.string('directory'),
    fileNamePrefix:
        o.optionalString('fileNamePrefix') ??
        OutputSettings.defaultFileNamePrefix,
  );
}

Map<String, Object?> _writeSize(PageSize size) => {
  'widthMm': size.widthMm,
  'heightMm': size.heightMm,
};

/// With [clamp], a side longer than `PageSize.maxSideMm` is cut to it.
/// That is for what a scanner reports: some feeders take sheets of several
/// metres, and such a scan area must not make the scanner's capabilities
/// unreadable. No page longer than that can be asked for anyway.
PageSize _readSize(JsonFields o, {bool clamp = false}) {
  var width = o.number('widthMm');
  var height = o.number('heightMm');
  if (clamp) {
    width = math.min(width, PageSize.maxSideMm);
    height = math.min(height, PageSize.maxSideMm);
  }
  try {
    return PageSize(width, height);
  } on ArgumentError catch (e) {
    throw FormatException('A page size holds a value out of range: $e');
  }
}

// ---- responses ----

String encodeResponse(Response response) => jsonEncode({
  'id': response.id,
  if (response.error case final error?)
    'error': {'category': error.category, 'message': error.message}
  else
    'result': _writeResult(response.result ?? const EmptyResult()),
});

/// A response does not name its request, so the caller says which
/// [method] it answers.
///
/// Throws a [FormatException] if [json] is not a response to [method].
Response decodeResponse(String json, Method method) =>
    HostMessage.parse(json).toResponse(method);

/// What a failed request means in the model's terms.
///
/// A category this client does not know becomes
/// [ScanErrorCategory.unknown], with its name kept in the message. That
/// includes the two categories of [ProtocolErrors].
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

Map<String, Object?> _writeResult(ResultBody result) => switch (result) {
  HelloResult r => {
    'protocolVersion': r.protocolVersion,
    'hostVersion': r.hostVersion,
  },
  ListDevicesResult r => {
    'devices': [
      for (final device in r.devices)
        {
          'id': device.id,
          'name': device.name,
          'technology': technologyNames.nameOf(device.technology),
        },
    ],
  },
  CapabilitiesResult r => _writeCapabilities(r.capabilities),
  StartScanResult r => {'scanId': r.scanId},
  EmptyResult() => const {},
};

ResultBody _readResult(Method method, JsonFields o) => switch (method) {
  Method.hello => HelloResult(
    protocolVersion: o.integer('protocolVersion'),
    hostVersion: o.string('hostVersion'),
  ),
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
    technology: o.named('technology', technologyNames),
  );
}

Map<String, Object?> _writeCapabilities(ScannerCapabilities c) => {
  'manufacturer': c.manufacturer,
  'model': c.model,
  'serialNumber': c.serialNumber,
  'paperSources': c.paperSources?.map(paperSourceNames.nameOf).toList(),
  'flatbed': _writeSource(c.flatbed),
  'feeder': _writeSource(c.feeder),
  'duplex': _writeSource(c.duplex),
};

Map<String, Object?>? _writeSource(SourceCapabilities? c) => c == null
    ? null
    : {
        'resolutions': c.resolutions,
        'colorModes': c.colorModes?.map(colorModeNames.nameOf).toList(),
        'maxScanArea': c.maxScanArea == null
            ? null
            : _writeSize(c.maxScanArea!),
      };

ScannerCapabilities _readCapabilities(JsonFields o) => ScannerCapabilities(
  manufacturer: o.optionalString('manufacturer'),
  model: o.optionalString('model'),
  serialNumber: o.optionalString('serialNumber'),
  paperSources: o.optionalArray('paperSources')?.map((item) {
    return paperSourceNames.item(item, 'paperSources');
  }).toSet(),
  flatbed: _readSource(o.optionalObject('flatbed')),
  feeder: _readSource(o.optionalObject('feeder')),
  duplex: _readSource(o.optionalObject('duplex')),
);

SourceCapabilities? _readSource(JsonFields? o) {
  if (o == null) return null;
  final area = o.optionalObject('maxScanArea');
  return SourceCapabilities(
    resolutions: _readResolutions(o.optionalArray('resolutions')),
    colorModes: o.optionalArray('colorModes')?.map((item) {
      return colorModeNames.item(item, 'colorModes');
    }).toSet(),
    maxScanArea: area == null ? null : _readSize(area, clamp: true),
  );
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

String encodeEvent(EventMessage event) {
  final Map<String, Object?> fields = switch (event) {
    PageEvent e => {
      'index': e.index,
      'width': e.width,
      'height': e.height,
      'dpiX': e.dpiX,
      'dpiY': e.dpiY,
      'colorMode': colorModeNames.nameOf(e.colorMode),
      'format': imageFormatNames.nameOf(e.format),
      'path': e.path,
    },
    FinishedEvent e => {'pageCount': e.pageCount},
    ErrorEvent e => {
      'category': errorCategoryNames.nameOf(e.category),
      'message': e.message,
      'pageCount': e.pageCount,
    },
  };
  return jsonEncode({
    'event': event.kind.wireName,
    'scanId': event.scanId,
    ...fields,
  });
}

/// Throws a [FormatException] if [json] is not an event.
EventMessage decodeEvent(String json) => HostMessage.parse(json).toEvent();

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
        pageCount: o.notNegative('pageCount'),
      );
    case EventKind.error:
      // An error that cannot be named is still an error to report.
      final failure = _scanException(o.string('category'), o.string('message'));
      return ErrorEvent(
        scanId: scanId,
        category: failure.category,
        message: failure.message,
        pageCount: o.notNegative('pageCount'),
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
    index: o.notNegative('index'),
    width: o.positive('width'),
    height: o.positive('height'),
    dpiX: o.positiveNumber('dpiX'),
    dpiY: o.positiveNumber('dpiY'),
    colorMode: o.named('colorMode', colorModeNames),
    format: o.named('format', imageFormatNames),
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
