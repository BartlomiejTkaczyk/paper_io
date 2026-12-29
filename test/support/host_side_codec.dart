/// The helper program's half of the messages of `docs/protocol.md`: it
/// reads requests and writes responses and events, as `MessageCodec.cs`
/// does. The client does neither, so this is not in `lib/`.
///
/// The tests play the helper program with it, and read the examples in
/// `protocol_fixtures/` and write them back.
library;

import 'dart:convert';

import 'package:paper_io/paper_io.dart';
import 'package:paper_io/src/protocol/json_fields.dart';
import 'package:paper_io/src/protocol/message_reader.dart';
import 'package:paper_io/src/protocol/messages.dart';
import 'package:paper_io/src/protocol/protocol_names.dart';

/// The error categories that exist only in responses, next to the names
/// of [ScanErrorCategory].
abstract final class ProtocolErrors {
  /// The request is malformed, out of range or not allowed right now.
  static const String invalidRequest = 'invalidRequest';

  /// The client and the helper program speak different protocol versions.
  static const String versionMismatch = 'versionMismatch';
}

// ---- requests ----

/// Throws a [FormatException] if messages call no request [name].
Method methodNamed(String name) => Method.values.firstWhere(
  (method) => method.wireName == name,
  orElse: () => throw FormatException("Unknown method '$name'."),
);

/// Throws a [FormatException] if [json] is not a request.
Request decodeRequest(String json) {
  final message = JsonFields.parse(json);
  final id = message.integer('id');
  final method = methodNamed(message.string('method'));
  final params = message.optionalObject('params') ?? JsonFields(const {});
  return Request(id, _readParams(method, params));
}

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
  final settings = p.optionalObject('settings');
  return StartScanParams(
    deviceId: p.string('deviceId'),
    parentWindow: p.optionalInteger('parentWindow'),
    settings: settings == null ? null : _readSettings(settings),
    output: _readOutput(p.object('output')),
  );
}

ScanSettings _readSettings(JsonFields o) => ScanSettings(
  method: o.enumValue('paperSource', scanMethodNames),
  resolution: o.integer('resolution'),
  colorMode: o.enumValue('colorMode', colorModeNames),
  pageSize: _readSize(o.object('pageSize')),
  brightness: o.optionalInteger('brightness') ?? 0,
  contrast: o.optionalInteger('contrast') ?? 0,
  unsupportedResolution:
      o.optionalEnumValue(
        'unsupportedResolution',
        unsupportedResolutionPolicyNames,
      ) ??
      UnsupportedResolutionPolicy.reject,
  oversizedPage:
      o.optionalEnumValue('oversizedPage', oversizedPagePolicyNames) ??
      OversizedPagePolicy.reject,
);

OutputSettings _readOutput(JsonFields o) => OutputSettings(
  format: switch (o.string('format')) {
    'png' => ImageFormat.png,
    'jpeg' => ImageFormat.jpeg(
      quality: o.optionalInteger('jpegQuality') ?? JpegFormat.defaultQuality,
    ),
    'tiff' => ImageFormat.tiff,
    'bmp' => ImageFormat.bmp,
    final name => throw FormatException("Unknown format '$name'."),
  },
  directory: o.string('directory'),
);

PageSize _readSize(JsonFields o) =>
    PageSize(o.number('widthMm'), o.number('heightMm'));

// ---- responses ----

String encodeResponse(Response response) => jsonEncode({
  'id': response.id,
  if (response.error case final error?)
    'error': {'category': error.category, 'message': error.message}
  else
    'result': _writeResult(response.result ?? const EmptyResult()),
});

Map<String, Object?> _writeResult(ResultBody result) => switch (result) {
  HelloResult r => {
    'protocolVersion': r.protocolVersion,
    // The client does not read it, so [HelloResult] does not have it.
    'hostVersion': '0.1.0',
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

Map<String, Object?> _writeCapabilities(ScannerInfo c) => {
  'manufacturer': c.manufacturer,
  'model': c.model,
  'serialNumber': c.serialNumber,
  'paperSources': c.methods?.map(scanMethodNames.nameOf).toList(),
  'flatbed': _writeSource(c.flatbed),
  'feeder': _writeSource(c.feeder),
  'duplex': _writeSource(c.duplex),
};

Map<String, Object?>? _writeSource(ScanCapabilities? c) => c == null
    ? null
    : {
        'resolutions': c.resolutions,
        'colorModes': c.colorModes?.map(colorModeNames.nameOf).toList(),
        'maxScanArea': c.maxScanArea == null
            ? null
            : _writeSize(c.maxScanArea!),
      };

Map<String, Object?> _writeSize(PageSize size) => {
  'widthMm': size.widthMm,
  'heightMm': size.heightMm,
};

// ---- events ----

EventKind kindOf(EventMessage event) => switch (event) {
  PageEvent() => EventKind.page,
  FinishedEvent() => EventKind.finished,
  ErrorEvent() => EventKind.error,
};

String encodeEvent(EventMessage event) {
  final Map<String, Object?> fields = switch (event) {
    PageEvent e => {
      'index': e.index,
      'width': e.width,
      'height': e.height,
      'dpiX': e.dpiX,
      'dpiY': e.dpiY,
      'colorMode': colorModeNames.nameOf(e.colorMode),
      // The client does not read it, so [PageEvent] does not have it.
      'format': 'png',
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
    'event': kindOf(event).wireName,
    'scanId': event.scanId,
    ...fields,
  });
}

// ---- what the client makes of a message ----

/// Reads [json] as the client does. A response does not name its request,
/// so the caller says which [method] it answers.
///
/// Throws a [FormatException] if [json] is not a response to [method].
Response decodeResponse(String json, Method method) =>
    HostMessage.parse(json).toResponse(method);

/// Reads [json] as the client does.
///
/// Throws a [FormatException] if [json] is not an event.
EventMessage decodeEvent(String json) => HostMessage.parse(json).toEvent();
