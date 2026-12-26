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

import '../model/scan_exception.dart';
import '../model/scan_output.dart';
import '../model/scan_settings.dart';
import '../model/scanner_capabilities.dart';
import '../model/scanner_device.dart';
import 'messages.dart';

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
    RangeError.checkValueInInterval(value, -0x80000000, 0x7FFFFFFF, name);

int? _optionalInt32(int? value, String name) =>
    value == null ? null : _int32(value, name);

/// Throws a [FormatException] if [json] is not a request.
Request decodeRequest(String json) {
  final message = _parse(json);
  final id = message.integer('id');
  final name = message.string('method');
  final method =
      Method.parse(name) ?? (throw FormatException("Unknown method '$name'."));
  final params = message.optionalObject('params') ?? _Fields(const {});
  return Request(id, _readParams(method, params));
}

Map<String, Object?> _writeParams(RequestParams params) => switch (params) {
  HelloParams p => {
    'protocolVersion': p.protocolVersion,
    'logFile': ?p.logFile,
    'tempDir': ?p.tempDir,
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

RequestParams _readParams(Method method, _Fields p) => switch (method) {
  Method.hello => HelloParams(
    protocolVersion: p.integer('protocolVersion'),
    logFile: p.optionalString('logFile'),
    tempDir: p.optionalString('tempDir'),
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

StartScanParams _readStartScan(_Fields p) {
  final useDriverUi = p.optionalBool('useDriverUi') ?? false;
  final settings = p.optionalObject('settings');
  if (settings == null && !useDriverUi) throw _missing('settings');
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
  'paperSource': _paperSources.nameOf(s.paperSource),
  'resolution': s.resolution,
  'colorMode': _colorModes.nameOf(s.colorMode),
  'pageSize': _writeSize(s.pageSize),
  'brightness': s.brightness,
  'contrast': s.contrast,
  'unsupportedResolution': _resolutionPolicies.nameOf(s.unsupportedResolution),
  'oversizedPage': _pagePolicies.nameOf(s.oversizedPage),
};

ScanSettings _readSettings(_Fields o) {
  try {
    return ScanSettings(
      paperSource: o.named('paperSource', _paperSources),
      resolution: o.integer('resolution'),
      colorMode: o.named('colorMode', _colorModes),
      pageSize: _readSize(o.object('pageSize')),
      brightness: o.optionalInteger('brightness') ?? 0,
      contrast: o.optionalInteger('contrast') ?? 0,
      unsupportedResolution:
          o.optionalNamed('unsupportedResolution', _resolutionPolicies) ??
          UnsupportedResolutionPolicy.reject,
      oversizedPage:
          o.optionalNamed('oversizedPage', _pagePolicies) ??
          OversizedPagePolicy.reject,
    );
  } on ArgumentError catch (e) {
    throw FormatException("Field 'settings' holds a value out of range: $e");
  }
}

Map<String, Object?> _writeOutput(OutputSettings o) => {
  'delivery': _deliveries.nameOf(o.delivery),
  'format': _formats.nameOf(o.format),
  'jpegQuality': o.jpegQuality,
  'directory': ?o.directory,
  if (o.delivery == Delivery.file) 'fileNamePrefix': o.fileNamePrefix,
};

OutputSettings _readOutput(_Fields o) {
  final delivery = o.named('delivery', _deliveries);
  final ScanOutput output;
  try {
    output = ScanOutput(
      format: o.named('format', _formats),
      jpegQuality:
          o.optionalInteger('jpegQuality') ?? ScanOutput.defaultJpegQuality,
    );
  } on ArgumentError catch (e) {
    throw FormatException("Field 'output' holds a value out of range: $e");
  }
  return switch (delivery) {
    Delivery.file => OutputSettings.file(
      output,
      directory: o.string('directory'),
      fileNamePrefix:
          o.optionalString('fileNamePrefix') ??
          OutputSettings.defaultFileNamePrefix,
    ),
    Delivery.memory => OutputSettings.memory(output),
  };
}

Map<String, Object?> _writeSize(PageSize size) => {
  'widthMm': size.widthMm,
  'heightMm': size.heightMm,
};

/// With [clamp], a side longer than `PageSize.maxSideMm` is cut to it.
/// That is for what a scanner reports: some feeders take sheets of several
/// metres, and such a scan area must not make the scanner's capabilities
/// unreadable. No page longer than that can be asked for anyway.
PageSize _readSize(_Fields o, {bool clamp = false}) {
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
  final known = _categories.parse(category);
  if (known != null) return ScanException(known, message);
  return ScanException(
    ScanErrorCategory.unknown,
    '$message (category: $category)',
  );
}

Response _readResponse(_Fields o, Method method) {
  final id = o.optionalInteger('id');
  final error = o.optionalObject('error');
  if (error != null) {
    return Response.fail(
      id,
      ErrorInfo(error.string('category'), error.string('message')),
    );
  }
  if (id == null) throw _missing('id');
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
          'technology': _technologies.nameOf(device.technology),
        },
    ],
  },
  CapabilitiesResult r => _writeCapabilities(r.capabilities),
  StartScanResult r => {'scanId': r.scanId},
  EmptyResult() => const {},
};

ResultBody _readResult(Method method, _Fields o) => switch (method) {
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
  final o = _Fields(item);
  final id = o.string('id');
  if (id.trim().isEmpty) {
    throw const FormatException("Field 'id' must not be blank.");
  }
  return ScannerDevice(
    id: id,
    name: o.string('name'),
    technology: o.named('technology', _technologies),
  );
}

Map<String, Object?> _writeCapabilities(ScannerCapabilities c) => {
  'manufacturer': c.manufacturer,
  'model': c.model,
  'serialNumber': c.serialNumber,
  'paperSources': c.paperSources?.map(_paperSources.nameOf).toList(),
  'flatbed': _writeSource(c.flatbed),
  'feeder': _writeSource(c.feeder),
  'duplex': _writeSource(c.duplex),
};

Map<String, Object?>? _writeSource(SourceCapabilities? c) => c == null
    ? null
    : {
        'resolutions': c.resolutions,
        'colorModes': c.colorModes?.map(_colorModes.nameOf).toList(),
        'maxScanArea': c.maxScanArea == null
            ? null
            : _writeSize(c.maxScanArea!),
      };

ScannerCapabilities _readCapabilities(_Fields o) => ScannerCapabilities(
  manufacturer: o.optionalString('manufacturer'),
  model: o.optionalString('model'),
  serialNumber: o.optionalString('serialNumber'),
  paperSources: o.optionalArray('paperSources')?.map((item) {
    return _paperSources.item(item, 'paperSources');
  }).toSet(),
  flatbed: _readSource(o.optionalObject('flatbed')),
  feeder: _readSource(o.optionalObject('feeder')),
  duplex: _readSource(o.optionalObject('duplex')),
);

SourceCapabilities? _readSource(_Fields? o) {
  if (o == null) return null;
  final area = o.optionalObject('maxScanArea');
  return SourceCapabilities(
    resolutions: _readResolutions(o.optionalArray('resolutions')),
    colorModes: o.optionalArray('colorModes')?.map((item) {
      return _colorModes.item(item, 'colorModes');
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
      'colorMode': _colorModes.nameOf(e.colorMode),
      'format': _formats.nameOf(e.format),
      'path': ?e.path,
      'byteLength': ?e.byteLength,
    },
    FinishedEvent e => {'pageCount': e.pageCount},
    ErrorEvent e => {
      'category': _categories.nameOf(e.category),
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

EventMessage _readEvent(_Fields o) {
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
PageEvent _readPage(_Fields o, int scanId) {
  final path = o.optionalString('path');
  final byteLength = o.optionalInteger('byteLength');
  if (path != null && path.trim().isEmpty) {
    throw const FormatException("Field 'path' must not be blank.");
  }
  if (byteLength != null && byteLength < 0) {
    throw const FormatException("Field 'byteLength' must not be negative.");
  }
  final index = o.notNegative('index');
  final width = o.positive('width');
  final height = o.positive('height');
  final dpiX = o.positiveNumber('dpiX');
  final dpiY = o.positiveNumber('dpiY');
  final colorMode = o.named('colorMode', _colorModes);
  final format = o.named('format', _formats);
  return switch ((path, byteLength)) {
    (final path?, null) => PageEvent.file(
      scanId: scanId,
      index: index,
      width: width,
      height: height,
      dpiX: dpiX,
      dpiY: dpiY,
      colorMode: colorMode,
      format: format,
      path: path,
    ),
    (null, final byteLength?) => PageEvent.memory(
      scanId: scanId,
      index: index,
      width: width,
      height: height,
      dpiX: dpiX,
      dpiY: dpiY,
      colorMode: colorMode,
      format: format,
      byteLength: byteLength,
    ),
    _ => throw const FormatException(
      "A page needs exactly one of the fields 'path' and 'byteLength'.",
    ),
  };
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
  factory HostMessage.parse(String json) => HostMessage._(_parse(json));

  final _Fields _fields;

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

// ---- names on the wire ----

/// The names of an enum's values in messages. The names are spelled out
/// here and not taken from the Dart identifiers, so that renaming a value
/// in the code cannot change the protocol.
final class _Names<T extends Enum> {
  _Names(this._values, this.nameOf);

  final List<T> _values;
  final String Function(T value) nameOf;

  T? parse(Object? name) {
    for (final value in _values) {
      if (nameOf(value) == name) return value;
    }
    return null;
  }

  /// Reads one entry of the array in [field].
  T item(Object? name, String field) =>
      parse(name) ??
      (throw FormatException("Field '$field' has an unknown value '$name'."));

  String get allowed => _values.map(nameOf).join(', ');
}

final _technologies = _Names<ScannerTechnology>(
  ScannerTechnology.values,
  (value) => switch (value) {
    ScannerTechnology.twain => 'twain',
    ScannerTechnology.wia => 'wia',
  },
);

final _paperSources = _Names<PaperSource>(
  PaperSource.values,
  (value) => switch (value) {
    PaperSource.flatbed => 'flatbed',
    PaperSource.feeder => 'feeder',
    PaperSource.duplex => 'duplex',
  },
);

final _colorModes = _Names<ColorMode>(
  ColorMode.values,
  (value) => switch (value) {
    ColorMode.color => 'color',
    ColorMode.grayscale => 'grayscale',
    ColorMode.blackAndWhite => 'blackAndWhite',
  },
);

final _resolutionPolicies = _Names<UnsupportedResolutionPolicy>(
  UnsupportedResolutionPolicy.values,
  (value) => switch (value) {
    UnsupportedResolutionPolicy.reject => 'reject',
    UnsupportedResolutionPolicy.nearest => 'nearest',
  },
);

final _pagePolicies = _Names<OversizedPagePolicy>(
  OversizedPagePolicy.values,
  (value) => switch (value) {
    OversizedPagePolicy.reject => 'reject',
    OversizedPagePolicy.clip => 'clip',
  },
);

final _deliveries = _Names<Delivery>(
  Delivery.values,
  (value) => switch (value) {
    Delivery.file => 'file',
    Delivery.memory => 'memory',
  },
);

final _formats = _Names<ImageFormat>(
  ImageFormat.values,
  (value) => switch (value) {
    ImageFormat.png => 'png',
    ImageFormat.jpeg => 'jpeg',
    ImageFormat.tiff => 'tiff',
    ImageFormat.bmp => 'bmp',
  },
);

final _categories = _Names<ScanErrorCategory>(
  ScanErrorCategory.values,
  (value) => switch (value) {
    ScanErrorCategory.noPaper => 'noPaper',
    ScanErrorCategory.paperJam => 'paperJam',
    ScanErrorCategory.deviceUnavailable => 'deviceUnavailable',
    ScanErrorCategory.deviceBusy => 'deviceBusy',
    ScanErrorCategory.coverOpen => 'coverOpen',
    ScanErrorCategory.warmingUp => 'warmingUp',
    ScanErrorCategory.communication => 'communication',
    ScanErrorCategory.unsupportedSetting => 'unsupportedSetting',
    ScanErrorCategory.driverFailure => 'driverFailure',
    ScanErrorCategory.outOfResources => 'outOfResources',
    ScanErrorCategory.cancelled => 'cancelled',
    ScanErrorCategory.unknown => 'unknown',
  },
);

// ---- reading JSON ----

_Fields _parse(String json) {
  final Object? value;
  try {
    value = jsonDecode(json);
  } on FormatException catch (e) {
    throw FormatException('The message is not valid JSON: ${e.message}');
  }
  if (value is Map<String, Object?>) return _Fields(value);
  throw const FormatException('The message is not a JSON object.');
}

FormatException _missing(String name) =>
    FormatException("Missing field '$name'.");

FormatException _wrong(String name, String expected) =>
    FormatException("Field '$name' must be $expected.");

/// The fields of a JSON object, read by type.
extension type _Fields(Map<String, Object?> _map) {
  /// A field set to null counts as absent.
  bool has(String name) => _map[name] != null;

  int integer(String name) => optionalInteger(name) ?? (throw _missing(name));

  int? optionalInteger(String name) {
    final value = _map[name];
    if (value == null) return null;
    if (value is int) return value;
    throw _wrong(name, 'an integer');
  }

  int notNegative(String name) {
    final value = integer(name);
    if (value < 0) throw _wrong(name, 'zero or more');
    return value;
  }

  int positive(String name) {
    final value = integer(name);
    if (value <= 0) throw _wrong(name, 'more than zero');
    return value;
  }

  double number(String name) {
    final value = _map[name];
    if (value == null) throw _missing(name);
    if (value is! num) throw _wrong(name, 'a number');
    // JSON text can hold a number too large for a double, which is then
    // read as infinity.
    if (!value.isFinite) throw _wrong(name, 'a finite number');
    return value.toDouble();
  }

  double positiveNumber(String name) {
    final value = number(name);
    if (value <= 0) throw _wrong(name, 'more than zero');
    return value;
  }

  String string(String name) => optionalString(name) ?? (throw _missing(name));

  String? optionalString(String name) {
    final value = _map[name];
    if (value == null) return null;
    if (value is String) return value;
    throw _wrong(name, 'a string');
  }

  bool? optionalBool(String name) {
    final value = _map[name];
    if (value == null) return null;
    if (value is bool) return value;
    throw _wrong(name, 'true or false');
  }

  _Fields object(String name) => optionalObject(name) ?? (throw _missing(name));

  _Fields? optionalObject(String name) {
    final value = _map[name];
    if (value == null) return null;
    if (value is Map<String, Object?>) return _Fields(value);
    throw _wrong(name, 'an object');
  }

  List<Object?> array(String name) =>
      optionalArray(name) ?? (throw _missing(name));

  List<Object?>? optionalArray(String name) {
    final value = _map[name];
    if (value == null) return null;
    if (value is List<Object?>) return value;
    throw _wrong(name, 'an array');
  }

  T named<T extends Enum>(String name, _Names<T> names) =>
      optionalNamed(name, names) ?? (throw _missing(name));

  T? optionalNamed<T extends Enum>(String name, _Names<T> names) {
    final text = optionalString(name);
    if (text == null) return null;
    return names.parse(text) ??
        (throw FormatException(
          "Field '$name' has an unknown value '$text'. "
          'Allowed: ${names.allowed}.',
        ));
  }
}
