/// Turns the requests of `docs/protocol.md` into JSON text.
///
/// The helper program reads them in `MessageCodec.cs`. What it sends back
/// is read in `message_reader.dart`.
///
/// A field without a value is left out.
library;

import 'dart:convert';

import '../model/image_format.dart';
import '../model/page_size.dart';
import '../model/scan_settings.dart';
import 'messages.dart';
import 'protocol_names.dart';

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

/// Written field by field and not with `ScanSettings.toJson`, so that the
/// way an application stores its profiles can change without changing the
/// protocol.
Map<String, Object?> _writeSettings(ScanSettings s) => {
  'paperSource': scanMethodNames.nameOf(s.method),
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

Map<String, Object?> _writeOutput(OutputSettings o) => {
  'format': imageFormatName(o.format),
  if (o.format case JpegFormat(:final quality)) 'jpegQuality': quality,
  'directory': o.directory,
};

Map<String, Object?> _writeSize(PageSize size) => {
  'widthMm': size.widthMm,
  'heightMm': size.heightMm,
};
