import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io/src/protocol/message_codec.dart';
import 'package:paper_io/src/protocol/messages.dart';

void main() {
  Object? json(String text) => jsonDecode(text);

  /// A [FormatException] whose message has [text] in it.
  Matcher formatError(String text) => throwsA(
    isA<FormatException>().having((e) => e.message, 'message', contains(text)),
  );

  final settings = ScanSettings(
    paperSource: PaperSource.feeder,
    resolution: 300,
    colorMode: ColorMode.blackAndWhite,
    pageSize: PageSize.a4,
    brightness: -150,
    contrast: 200,
    unsupportedResolution: UnsupportedResolutionPolicy.nearest,
    oversizedPage: OversizedPagePolicy.clip,
  );

  final fileOutput = OutputSettings.file(
    ScanOutput(format: ImageFormat.jpeg, jpegQuality: 85),
    directory: r'C:\scans\0a1b2c3d',
  );

  group('requests', () {
    test('hello sends every field that is set', () {
      final text = encodeRequest(
        const Request(
          1,
          HelloParams(
            protocolVersion: 1,
            logFile: r'C:\logs\host.log',
            tempDir: r'C:\temp',
            idleTimeoutSeconds: 0,
            parentProcessId: 4242,
          ),
        ),
      );

      expect(json(text), {
        'id': 1,
        'method': 'hello',
        'params': {
          'protocolVersion': 1,
          'logFile': r'C:\logs\host.log',
          'tempDir': r'C:\temp',
          'idleTimeoutSeconds': 0,
          'parentProcessId': 4242,
        },
      });
    });

    test('hello leaves out what is not set', () {
      final text = encodeRequest(
        const Request(1, HelloParams(protocolVersion: 1)),
      );

      expect(json(text), {
        'id': 1,
        'method': 'hello',
        'params': {'protocolVersion': 1},
      });
    });

    test('a request without parameters sends an empty object', () {
      for (final params in const <RequestParams>[
        PingParams(),
        ListDevicesParams(),
        ShutdownParams(),
      ]) {
        expect(json(encodeRequest(Request(7, params))), {
          'id': 7,
          'method': params.method.wireName,
          'params': <String, Object?>{},
        });
      }
    });

    test('getCapabilities and cancelScan name what they are about', () {
      expect(
        json(
          encodeRequest(
            const Request(4, GetCapabilitiesParams(deviceId: 'twain:X')),
          ),
        ),
        {
          'id': 4,
          'method': 'getCapabilities',
          'params': {'deviceId': 'twain:X'},
        },
      );
      expect(
        json(encodeRequest(const Request(8, CancelScanParams(scanId: 3)))),
        {
          'id': 8,
          'method': 'cancelScan',
          'params': {'scanId': 3},
        },
      );
    });

    test('startScan sends the settings and the folder for the files', () {
      final text = encodeRequest(
        Request(
          5,
          StartScanParams(
            deviceId: 'wia:1',
            settings: settings,
            output: fileOutput,
          ),
        ),
      );

      expect(json(text), {
        'id': 5,
        'method': 'startScan',
        'params': {
          'deviceId': 'wia:1',
          'useDriverUi': false,
          'settings': {
            'paperSource': 'feeder',
            'resolution': 300,
            'colorMode': 'blackAndWhite',
            'pageSize': {'widthMm': 210.0, 'heightMm': 297.0},
            'brightness': -150,
            'contrast': 200,
            'unsupportedResolution': 'nearest',
            'oversizedPage': 'clip',
          },
          'output': {
            'delivery': 'file',
            'format': 'jpeg',
            'jpegQuality': 85,
            'directory': r'C:\scans\0a1b2c3d',
            'fileNamePrefix': 'page',
          },
        },
      });
    });

    test('startScan with the driver window sends no settings', () {
      final text = encodeRequest(
        Request(
          6,
          StartScanParams(
            deviceId: 'twain:X',
            useDriverUi: true,
            parentWindow: 1312344,
            output: OutputSettings.memory(ScanOutput(format: ImageFormat.tiff)),
          ),
        ),
      );

      expect(json(text), {
        'id': 6,
        'method': 'startScan',
        'params': {
          'deviceId': 'twain:X',
          'useDriverUi': true,
          'parentWindow': 1312344,
          // Memory delivery writes no files, so it has no file name prefix.
          'output': {'delivery': 'memory', 'format': 'tiff', 'jpegQuality': 90},
        },
      });
    });

    test('startScan needs settings unless the driver window is used', () {
      expect(
        () => StartScanParams(deviceId: 'twain:X', output: fileOutput),
        throwsArgumentError,
      );
    });

    test('a number the helper program keeps in 32 bits has to fit', () {
      const max = 0x7FFFFFFF;
      const min = -0x80000000;
      Matcher outOfRange(String name) =>
          throwsA(isA<RangeError>().having((e) => e.name, 'name', name));

      expect(json(encodeRequest(const Request(max, PingParams()))), {
        'id': max,
        'method': 'ping',
        'params': <String, Object?>{},
      });
      expect(
        (json(encodeRequest(const Request(min, PingParams()))) as Map)['id'],
        min,
      );
      expect(
        () => encodeRequest(const Request(max + 1, PingParams())),
        outOfRange('id'),
      );
      expect(
        () => encodeRequest(const Request(min - 1, PingParams())),
        outOfRange('id'),
      );
      expect(
        () => encodeRequest(
          const Request(
            1,
            HelloParams(protocolVersion: 1, idleTimeoutSeconds: max + 1),
          ),
        ),
        outOfRange('idleTimeoutSeconds'),
      );
      expect(
        () => encodeRequest(
          const Request(
            1,
            HelloParams(protocolVersion: 1, parentProcessId: max + 1),
          ),
        ),
        outOfRange('parentProcessId'),
      );
      expect(
        () =>
            encodeRequest(const Request(1, CancelScanParams(scanId: max + 1))),
        outOfRange('scanId'),
      );
    });

    test('a window handle may take more than 32 bits', () {
      const handle = 0x100000000;
      final text = encodeRequest(
        Request(
          1,
          StartScanParams(
            deviceId: 'twain:X',
            useDriverUi: true,
            parentWindow: handle,
            output: fileOutput,
          ),
        ),
      );

      final params = (json(text) as Map)['params'] as Map;
      expect(params['parentWindow'], handle);
    });

    test('a request that was written is read back the same', () {
      final written = Request(
        5,
        StartScanParams(
          deviceId: 'wia:1',
          parentWindow: 77,
          settings: settings,
          output: fileOutput,
        ),
      );

      final read = decodeRequest(encodeRequest(written));

      final params = read.params as StartScanParams;
      expect(read.id, 5);
      expect(params.deviceId, 'wia:1');
      expect(params.useDriverUi, isFalse);
      expect(params.parentWindow, 77);
      expect(params.settings, settings);
      expect(params.output.delivery, Delivery.file);
      expect(params.output.format, ImageFormat.jpeg);
      expect(params.output.jpegQuality, 85);
      expect(params.output.directory, r'C:\scans\0a1b2c3d');
      expect(params.output.fileNamePrefix, 'page');
    });

    test('hello is read with what it leaves out as null', () {
      final read = decodeRequest(
        '{"id":1,"method":"hello","params":{"protocolVersion":2,'
        '"logFile":null,"idleTimeoutSeconds":30}}',
      );

      final params = read.params as HelloParams;
      expect(params.protocolVersion, 2);
      expect(params.logFile, isNull);
      expect(params.tempDir, isNull);
      expect(params.idleTimeoutSeconds, 30);
      expect(params.parentProcessId, isNull);
    });

    test('a request may leave out empty params', () {
      expect(
        decodeRequest('{"id":2,"method":"ping"}').params,
        isA<PingParams>(),
      );
      expect(
        decodeRequest('{"id":2,"method":"shutdown","params":null}').params,
        isA<ShutdownParams>(),
      );
    });

    test('optional settings take their defaults', () {
      final read = decodeRequest(
        '{"id":5,"method":"startScan","params":{"deviceId":"d","settings":'
        '{"paperSource":"flatbed","resolution":200,"colorMode":"color",'
        '"pageSize":{"widthMm":148,"heightMm":210}},'
        '"output":{"delivery":"memory","format":"png"}}}',
      );

      final params = read.params as StartScanParams;
      expect(params.useDriverUi, isFalse);
      expect(params.settings!.brightness, 0);
      expect(params.settings!.contrast, 0);
      expect(
        params.settings!.unsupportedResolution,
        UnsupportedResolutionPolicy.reject,
      );
      expect(params.settings!.oversizedPage, OversizedPagePolicy.reject);
      expect(params.settings!.pageSize, PageSize(148, 210));
      expect(params.output.jpegQuality, 90);
      expect(params.output.fileNamePrefix, 'page');
      expect(params.output.directory, isNull);
    });

    test('refuses a request that does not match the protocol', () {
      expect(
        () => decodeRequest('{"id":1,"method":"scan","params":{}}'),
        formatError("Unknown method 'scan'"),
      );
      expect(
        () => decodeRequest('{"method":"ping"}'),
        formatError("Missing field 'id'"),
      );
      expect(
        () => decodeRequest('{"id":"1","method":"ping"}'),
        formatError("Field 'id' must be an integer"),
      );
      expect(
        () => decodeRequest('{"id":1,"method":"ping","params":[]}'),
        formatError("Field 'params' must be an object"),
      );
      expect(
        () => decodeRequest(
          '{"id":5,"method":"startScan","params":{"deviceId":"d",'
          '"output":{"delivery":"memory","format":"png"}}}',
        ),
        formatError("Missing field 'settings'"),
      );
      expect(
        () => decodeRequest(
          '{"id":5,"method":"startScan","params":{"deviceId":"d","settings":'
          '{"paperSource":"flatbed","resolution":0,"colorMode":"color",'
          '"pageSize":{"widthMm":148,"heightMm":210}},'
          '"output":{"delivery":"memory","format":"png"}}}',
        ),
        formatError("Field 'settings' holds a value out of range"),
      );
      expect(
        () => decodeRequest(
          '{"id":5,"method":"startScan","params":{"deviceId":"d",'
          '"useDriverUi":true,"output":{"delivery":"post","format":"png"}}}',
        ),
        formatError(
          "Field 'delivery' has an unknown value 'post'. "
          'Allowed: file, memory.',
        ),
      );
    });

    test('refuses an output the helper program would refuse', () {
      String withOutput(String output) =>
          '{"id":5,"method":"startScan","params":{"deviceId":"d",'
          '"useDriverUi":true,"output":{$output}}}';

      expect(
        () => decodeRequest(withOutput('"delivery":"file","format":"png"')),
        formatError("Missing field 'directory'"),
      );
      for (final quality in [0, 101]) {
        expect(
          () => decodeRequest(
            withOutput(
              '"delivery":"memory","format":"jpeg","jpegQuality":$quality',
            ),
          ),
          formatError("Field 'output' holds a value out of range"),
        );
      }
    });

    test('memory delivery has no folder, whatever the request says', () {
      final read = decodeRequest(
        '{"id":5,"method":"startScan","params":{"deviceId":"d",'
        '"useDriverUi":true,"output":{"delivery":"memory","format":"png",'
        '"directory":"C:\\\\scans","fileNamePrefix":"scan"}}}',
      );

      final output = (read.params as StartScanParams).output;
      expect(output.delivery, Delivery.memory);
      expect(output.directory, isNull);
      expect(output.fileNamePrefix, 'page');
    });
  });

  group('responses', () {
    test('hello', () {
      final response = decodeResponse(
        '{"id":1,"result":{"protocolVersion":1,"hostVersion":"0.1.0"}}',
        Method.hello,
      );

      final result = response.result as HelloResult;
      expect(response.id, 1);
      expect(response.error, isNull);
      expect(result.protocolVersion, 1);
      expect(result.hostVersion, '0.1.0');
    });

    test('listDevices gives devices of the model', () {
      final response = decodeResponse(
        '{"id":3,"result":{"devices":['
        '{"id":"twain:A","name":"A","technology":"twain"},'
        '{"id":"wia:B","name":"B","technology":"wia","port":"usb"}]}}',
        Method.listDevices,
      );

      expect((response.result as ListDevicesResult).devices, [
        ScannerDevice(
          id: 'twain:A',
          name: 'A',
          technology: ScannerTechnology.twain,
        ),
        ScannerDevice(
          id: 'wia:B',
          name: 'B',
          technology: ScannerTechnology.wia,
        ),
      ]);
    });

    test('listDevices refuses a device it cannot use', () {
      String devices(String device) =>
          '{"id":3,"result":{"devices":[$device]}}';

      expect(
        () => decodeResponse(
          devices('{"id":" ","name":"A","technology":"twain"}'),
          Method.listDevices,
        ),
        formatError("Field 'id' must not be blank"),
      );
      expect(
        () => decodeResponse(
          devices('{"id":"a","name":"A","technology":"sane"}'),
          Method.listDevices,
        ),
        formatError("Field 'technology' has an unknown value 'sane'"),
      );
      expect(
        () => decodeResponse(devices('"twain:A"'), Method.listDevices),
        formatError("Field 'devices' must contain objects"),
      );
      expect(
        () => decodeResponse('{"id":3,"result":{}}', Method.listDevices),
        formatError("Missing field 'devices'"),
      );
    });

    test('getCapabilities gives capabilities of the model', () {
      final response = decodeResponse(
        '{"id":4,"result":{"manufacturer":"Example","model":"X",'
        '"serialNumber":"AB1","paperSources":["flatbed","feeder","duplex"],'
        '"flatbed":{"resolutions":[100,300],"colorModes":["color","grayscale"],'
        '"maxScanArea":{"widthMm":215.9,"heightMm":297.18}},'
        '"feeder":{"resolutions":[300],"colorModes":["blackAndWhite"],'
        '"maxScanArea":{"widthMm":215.9,"heightMm":355.6}},"duplex":null}}',
        Method.getCapabilities,
      );

      expect(
        (response.result as CapabilitiesResult).capabilities,
        ScannerCapabilities(
          manufacturer: 'Example',
          model: 'X',
          serialNumber: 'AB1',
          paperSources: PaperSource.values.toSet(),
          flatbed: SourceCapabilities(
            resolutions: [100, 300],
            colorModes: {ColorMode.color, ColorMode.grayscale},
            maxScanArea: PageSize(215.9, 297.18),
          ),
          feeder: SourceCapabilities(
            resolutions: [300],
            colorModes: {ColorMode.blackAndWhite},
            maxScanArea: PageSize(215.9, 355.6),
          ),
        ),
      );
    });

    test('capabilities the scanner did not report stay unknown', () {
      final nothing = decodeResponse(
        '{"id":4,"result":{}}',
        Method.getCapabilities,
      );
      final partial = decodeResponse(
        '{"id":4,"result":{"model":"Old","paperSources":["flatbed"],'
        '"flatbed":{"resolutions":null,"colorModes":null,"maxScanArea":null},'
        '"feeder":null}}',
        Method.getCapabilities,
      );

      expect(
        (nothing.result as CapabilitiesResult).capabilities,
        ScannerCapabilities(),
      );
      expect(
        (partial.result as CapabilitiesResult).capabilities,
        ScannerCapabilities(
          model: 'Old',
          paperSources: {PaperSource.flatbed},
          flatbed: SourceCapabilities(),
        ),
      );
    });

    test('a scan area longer than a page can be is cut, not refused', () {
      final response = decodeResponse(
        '{"id":4,"result":{"feeder":{"maxScanArea":'
        '{"widthMm":215.9,"heightMm":6096}},"flatbed":{"maxScanArea":'
        '{"widthMm":5000.5,"heightMm":297}}}}',
        Method.getCapabilities,
      );

      final capabilities = (response.result as CapabilitiesResult).capabilities;
      expect(
        capabilities.feeder!.maxScanArea,
        PageSize(215.9, PageSize.maxSideMm),
      );
      expect(
        capabilities.flatbed!.maxScanArea,
        PageSize(PageSize.maxSideMm, 297),
      );
    });

    test('resolutions no scan can ask for are left out, not refused', () {
      final response = decodeResponse(
        '{"id":4,"result":{'
        '"flatbed":{"resolutions":[0,1,600,9600,9601,19200]},'
        '"feeder":{"resolutions":[12800,19200]},'
        '"duplex":{"resolutions":[]}}}',
        Method.getCapabilities,
      );

      final capabilities = (response.result as CapabilitiesResult).capabilities;
      expect(capabilities.flatbed!.resolutions, [
        ScanSettings.minResolution,
        600,
        ScanSettings.maxResolution,
      ]);
      // A list that offers nothing says nothing: the resolutions are
      // unknown.
      expect(capabilities.feeder!.resolutions, isNull);
      expect(capabilities.duplex!.resolutions, isNull);
    });

    test('getCapabilities refuses values it cannot read', () {
      String source(String fields) => '{"id":4,"result":{"flatbed":{$fields}}}';

      expect(
        () => decodeResponse(
          source('"maxScanArea":{"widthMm":0,"heightMm":297}'),
          Method.getCapabilities,
        ),
        formatError('A page size holds a value out of range'),
      );
      expect(
        () => decodeResponse(
          source('"resolutions":[300,"600"]'),
          Method.getCapabilities,
        ),
        formatError("Field 'resolutions' must contain integers"),
      );
      expect(
        () => decodeResponse(
          source('"colorModes":["color","sepia"]'),
          Method.getCapabilities,
        ),
        formatError("Field 'colorModes' has an unknown value 'sepia'"),
      );
      expect(
        () => decodeResponse(
          '{"id":4,"result":{"paperSources":"flatbed"}}',
          Method.getCapabilities,
        ),
        formatError("Field 'paperSources' must be an array"),
      );
    });

    test('startScan gives the id of the scan', () {
      final response = decodeResponse(
        '{"id":5,"result":{"scanId":12}}',
        Method.startScan,
      );

      expect((response.result as StartScanResult).scanId, 12);
    });

    test('ping, cancelScan and shutdown have an empty result', () {
      for (final method in [Method.ping, Method.cancelScan, Method.shutdown]) {
        final response = decodeResponse('{"id":2,"result":{}}', method);

        expect(response.result, isA<EmptyResult>());
      }
    });

    test('an error has a category and a message and no result', () {
      final response = decodeResponse(
        '{"id":4,"error":{"category":"deviceUnavailable",'
        '"message":"The scanner is offline."}}',
        Method.getCapabilities,
      );

      expect(response.id, 4);
      expect(response.result, isNull);
      expect(response.error!.category, 'deviceUnavailable');
      expect(response.error!.message, 'The scanner is offline.');
    });

    test('an error may answer a request whose id could not be read', () {
      final response = decodeResponse(
        '{"id":null,"error":{"category":"invalidRequest","message":"m"}}',
        Method.ping,
      );

      expect(response.id, isNull);
      expect(response.error!.category, ProtocolErrors.invalidRequest);
    });

    test('refuses a response that does not match the protocol', () {
      expect(
        () => decodeResponse('{"result":{}}', Method.ping),
        formatError("Missing field 'id'"),
      );
      expect(
        () => decodeResponse('{"id":2}', Method.ping),
        formatError("Missing field 'result'"),
      );
      expect(
        () => decodeResponse('{"id":2,"result":[]}', Method.ping),
        formatError("Field 'result' must be an object"),
      );
      expect(
        () => decodeResponse(
          '{"id":2,"error":{"category":"unknown"}}',
          Method.ping,
        ),
        formatError("Missing field 'message'"),
      );
      expect(
        () => decodeResponse(
          '{"id":5,"result":{"scanId":1.5}}',
          Method.startScan,
        ),
        formatError("Field 'scanId' must be an integer"),
      );
    });

    test('are written with a result or an error', () {
      expect(json(encodeResponse(const Response.ok(2, EmptyResult()))), {
        'id': 2,
        'result': <String, Object?>{},
      });
      expect(
        json(
          encodeResponse(
            const Response.ok(
              1,
              HelloResult(protocolVersion: 1, hostVersion: '0.1.0'),
            ),
          ),
        ),
        {
          'id': 1,
          'result': {'protocolVersion': 1, 'hostVersion': '0.1.0'},
        },
      );
      expect(
        json(
          encodeResponse(
            const Response.fail(null, ErrorInfo('invalidRequest', 'm')),
          ),
        ),
        {
          'id': null,
          'error': {'category': 'invalidRequest', 'message': 'm'},
        },
      );
    });

    test('capabilities are written with every field, known or not', () {
      final text = encodeResponse(
        Response.ok(
          4,
          CapabilitiesResult(
            ScannerCapabilities(
              model: 'Old',
              paperSources: {PaperSource.flatbed},
              flatbed: SourceCapabilities(resolutions: [300]),
            ),
          ),
        ),
      );

      expect(json(text), {
        'id': 4,
        'result': {
          'manufacturer': null,
          'model': 'Old',
          'serialNumber': null,
          'paperSources': ['flatbed'],
          'flatbed': {
            'resolutions': [300],
            'colorModes': null,
            'maxScanArea': null,
          },
          'feeder': null,
          'duplex': null,
        },
      });
    });
  });

  group('events', () {
    const page =
        '"event":"page","scanId":1,"index":0,"width":2480,"height":3508,'
        '"dpiX":300,"dpiY":299.5,"colorMode":"grayscale","format":"png"';

    test('a page delivered as a file', () {
      final event = decodeEvent(
        '{$page,"path":"C:\\\\scans\\\\page-0001.png"}',
      ) as PageEvent;

      expect(event.scanId, 1);
      expect(event.index, 0);
      expect(event.width, 2480);
      expect(event.height, 3508);
      expect(event.dpiX, 300.0);
      expect(event.dpiY, 299.5);
      expect(event.colorMode, ColorMode.grayscale);
      expect(event.format, ImageFormat.png);
      expect(event.path, r'C:\scans\page-0001.png');
      expect(event.byteLength, isNull);
    });

    test('a page delivered in memory', () {
      final event = decodeEvent('{$page,"byteLength":184211}') as PageEvent;

      expect(event.path, isNull);
      expect(event.byteLength, 184211);
    });

    test('a page that cannot be true is refused', () {
      String with_(String field, String value) {
        final fields = '$page,"path":"C:\\\\p.png"'.replaceFirst(
          RegExp('"$field":[^,]+'),
          '"$field":$value',
        );
        return '{$fields}';
      }

      expect(
        () => decodeEvent(with_('index', '-1')),
        formatError("Field 'index' must be zero or more"),
      );
      expect(
        () => decodeEvent(with_('width', '0')),
        formatError("Field 'width' must be more than zero"),
      );
      expect(
        () => decodeEvent(with_('height', '-3508')),
        formatError("Field 'height' must be more than zero"),
      );
      expect(
        () => decodeEvent(with_('width', '2480.5')),
        formatError("Field 'width' must be an integer"),
      );
      expect(
        () => decodeEvent(with_('dpiX', '0')),
        formatError("Field 'dpiX' must be more than zero"),
      );
      expect(
        () => decodeEvent(with_('dpiY', '1e999')),
        formatError("Field 'dpiY' must be a finite number"),
      );
      expect(
        () => decodeEvent(with_('dpiY', '"300"')),
        formatError("Field 'dpiY' must be a number"),
      );
      expect(
        () => decodeEvent(with_('colorMode', '"sepia"')),
        formatError("Field 'colorMode' has an unknown value 'sepia'"),
      );
      expect(
        () => decodeEvent(with_('format', '"gif"')),
        formatError("Field 'format' has an unknown value 'gif'"),
      );
      expect(
        () => decodeEvent(with_('path', '"  "')),
        formatError("Field 'path' must not be blank"),
      );
    });

    test('a page has a file or a length, never both and never neither', () {
      const message = "exactly one of the fields 'path' and 'byteLength'";

      expect(() => decodeEvent('{$page}'), formatError(message));
      expect(
        () => decodeEvent('{$page,"path":"C:\\\\p.png","byteLength":10}'),
        formatError(message),
      );
      expect(
        () => decodeEvent('{$page,"byteLength":-1}'),
        formatError("Field 'byteLength' must not be negative"),
      );
    });

    test('finished and error', () {
      final finished = decodeEvent(
        '{"event":"finished","scanId":2,"pageCount":200}',
      ) as FinishedEvent;
      final error = decodeEvent(
        '{"event":"error","scanId":2,"category":"paperJam",'
        '"message":"Paper is jammed.","pageCount":37}',
      ) as ErrorEvent;

      expect(finished.scanId, 2);
      expect(finished.pageCount, 200);
      expect(error.category, ScanErrorCategory.paperJam);
      expect(error.message, 'Paper is jammed.');
      expect(error.pageCount, 37);
    });

    test('an error with a category this client does not know is kept', () {
      final error = decodeEvent(
        '{"event":"error","scanId":2,"category":"lampFailure",'
        '"message":"The lamp is broken.","pageCount":0}',
      ) as ErrorEvent;

      expect(error.category, ScanErrorCategory.unknown);
      expect(error.message, 'The lamp is broken. (category: lampFailure)');
    });

    test('refuses an event that does not match the protocol', () {
      expect(
        () => decodeEvent('{"event":"paused","scanId":1}'),
        formatError("Unknown event 'paused'"),
      );
      // The helper program keeps the progress of a page to itself.
      expect(
        () => decodeEvent(
          '{"event":"progress","scanId":1,"pageIndex":0,"fraction":0.5}',
        ),
        formatError("Unknown event 'progress'"),
      );
      expect(
        () => decodeEvent('{"event":"finished","pageCount":1}'),
        formatError("Missing field 'scanId'"),
      );
      expect(
        () => decodeEvent('{"event":"finished","scanId":1,"pageCount":-1}'),
        formatError("Field 'pageCount' must be zero or more"),
      );
      expect(
        () => decodeEvent('{"id":2,"result":{}}'),
        formatError("Missing field 'event'"),
      );
    });

    test('are written with their name and the id of the scan', () {
      expect(
        json(
          encodeEvent(
            const PageEvent.file(
              scanId: 1,
              index: 4,
              width: 100,
              height: 200,
              dpiX: 300,
              dpiY: 300,
              colorMode: ColorMode.color,
              format: ImageFormat.bmp,
              path: r'C:\scans\page-0005.bmp',
            ),
          ),
        ),
        {
          'event': 'page',
          'scanId': 1,
          'index': 4,
          'width': 100,
          'height': 200,
          'dpiX': 300.0,
          'dpiY': 300.0,
          'colorMode': 'color',
          'format': 'bmp',
          'path': r'C:\scans\page-0005.bmp',
        },
      );
      expect(json(encodeEvent(const FinishedEvent(scanId: 1, pageCount: 5))), {
        'event': 'finished',
        'scanId': 1,
        'pageCount': 5,
      });
    });
  });

  group('any message', () {
    test('has to be one JSON object and nothing more', () {
      expect(
        () => decodeEvent('{"event":'),
        formatError('The message is not valid JSON'),
      );
      expect(
        () => decodeEvent('[1,2]'),
        formatError('The message is not a JSON object'),
      );
      expect(
        () => decodeRequest('7'),
        formatError('The message is not a JSON object'),
      );
      expect(
        () => decodeResponse('{"id":2,"result":{}} {"id":3}', Method.ping),
        formatError('The message is not valid JSON'),
      );
    });

    test('may hold fields this client does not know', () {
      final response = decodeResponse(
        '{"id":5,"took":12,"result":{"scanId":1,"queue":[]}}',
        Method.startScan,
      );

      expect((response.result as StartScanResult).scanId, 1);
    });

    test('says the same with a field left out and a field set to null', () {
      final read = decodeRequest(
        '{"id":7,"method":"startScan","params":{"deviceId":"d",'
        '"useDriverUi":true,"parentWindow":null,"settings":null,'
        '"output":{"delivery":"memory","format":"png","jpegQuality":null,'
        '"directory":null}}}',
      );

      final params = read.params as StartScanParams;
      expect(params.parentWindow, isNull);
      expect(params.settings, isNull);
      expect(params.output.jpegQuality, 90);
      expect(params.output.directory, isNull);
    });
  });

  group('HostMessage', () {
    test('tells an event from a response', () {
      final event = HostMessage.parse(
        '{"event":"finished","scanId":1,"pageCount":2}',
      );
      final response = HostMessage.parse('{"id":9,"result":{}}');

      expect(event.isEvent, isTrue);
      expect(event.responseId, isNull);
      expect(event.toEvent(), isA<FinishedEvent>());
      expect(response.isEvent, isFalse);
      expect(response.responseId, 9);
      expect(response.toResponse(Method.shutdown).id, 9);
    });

    test('has no id for an error to a request that could not be read', () {
      final message = HostMessage.parse(
        '{"id":null,"error":{"category":"invalidRequest","message":"m"}}',
      );

      expect(message.isEvent, isFalse);
      expect(message.responseId, isNull);
      expect(message.toResponse(Method.ping).error!.message, 'm');
    });

    test('takes an event field set to null for no event', () {
      final message = HostMessage.parse('{"event":null,"id":3,"result":{}}');

      expect(message.isEvent, isFalse);
      expect(message.responseId, 3);
    });

    test('refuses text that is not one JSON object', () {
      expect(
        () => HostMessage.parse('finished'),
        formatError('The message is not valid JSON'),
      );
      expect(
        () => HostMessage.parse('{"id":"9","result":{}}').responseId,
        formatError("Field 'id' must be an integer"),
      );
    });
  });

  group('scanExceptionOf', () {
    test('keeps a category of the model', () {
      final failure = scanExceptionOf(
        const ErrorInfo('deviceBusy', 'Another program is scanning.'),
      );

      expect(failure.category, ScanErrorCategory.deviceBusy);
      expect(failure.message, 'Another program is scanning.');
    });

    test('turns any other category into unknown and keeps its name', () {
      final protocol = scanExceptionOf(
        const ErrorInfo(ProtocolErrors.invalidRequest, 'A scan is running.'),
      );
      final unheardOf = scanExceptionOf(
        const ErrorInfo('lampFailure', 'Dark.'),
      );

      expect(protocol.category, ScanErrorCategory.unknown);
      expect(protocol.message, 'A scan is running. (category: invalidRequest)');
      expect(unheardOf.category, ScanErrorCategory.unknown);
      expect(unheardOf.message, 'Dark. (category: lampFailure)');
    });
  });

  group('names in messages', () {
    /// The names as `Names.cs` of the helper program has them.
    test('are those of the protocol, whatever the values are called here', () {
      String settingsField(ScanSettings settings, String field) {
        final request = json(
          encodeRequest(
            Request(
              1,
              StartScanParams(
                deviceId: 'd',
                settings: settings,
                output: fileOutput,
              ),
            ),
          ),
        );
        return ((request as Map)['params'] as Map)['settings'][field] as String;
      }

      String outputField(OutputSettings output, String field) {
        final request = json(
          encodeRequest(
            Request(
              1,
              StartScanParams(deviceId: 'd', useDriverUi: true, output: output),
            ),
          ),
        );
        return ((request as Map)['params'] as Map)['output'][field] as String;
      }

      expect(
        [
          for (final value in PaperSource.values)
            settingsField(settings.copyWith(paperSource: value), 'paperSource'),
        ],
        ['flatbed', 'feeder', 'duplex'],
      );
      expect(
        [
          for (final value in ColorMode.values)
            settingsField(settings.copyWith(colorMode: value), 'colorMode'),
        ],
        ['color', 'grayscale', 'blackAndWhite'],
      );
      expect(
        [
          for (final value in UnsupportedResolutionPolicy.values)
            settingsField(
              settings.copyWith(unsupportedResolution: value),
              'unsupportedResolution',
            ),
        ],
        ['reject', 'nearest'],
      );
      expect(
        [
          for (final value in OversizedPagePolicy.values)
            settingsField(
              settings.copyWith(oversizedPage: value),
              'oversizedPage',
            ),
        ],
        ['reject', 'clip'],
      );
      expect(
        [
          for (final value in ImageFormat.values)
            outputField(
              OutputSettings.memory(ScanOutput(format: value)),
              'format',
            ),
        ],
        ['png', 'jpeg', 'tiff', 'bmp'],
      );
      final png = ScanOutput(format: ImageFormat.png);
      expect(
        [
          for (final output in [
            OutputSettings.file(png, directory: r'C:\scans'),
            OutputSettings.memory(png),
          ])
            outputField(output, 'delivery'),
        ],
        ['file', 'memory'],
      );
    });

    test('of the error categories', () {
      final names = [
        for (final category in ScanErrorCategory.values)
          (json(
            encodeEvent(
              ErrorEvent(
                scanId: 1,
                category: category,
                message: 'm',
                pageCount: 0,
              ),
            ),
          ) as Map)['category'],
      ];

      expect(names, [
        'noPaper',
        'paperJam',
        'deviceUnavailable',
        'deviceBusy',
        'coverOpen',
        'warmingUp',
        'communication',
        'unsupportedSetting',
        'driverFailure',
        'outOfResources',
        'cancelled',
        'unknown',
      ]);
    });

    test('of the requests and the events', () {
      expect(Method.values.map((method) => method.wireName), [
        'hello',
        'ping',
        'listDevices',
        'getCapabilities',
        'startScan',
        'cancelScan',
        'shutdown',
      ]);
      expect(EventKind.values.map((kind) => kind.wireName), [
        'page',
        'finished',
        'error',
      ]);
      for (final method in Method.values) {
        expect(Method.parse(method.wireName), method);
      }
      for (final kind in EventKind.values) {
        expect(EventKind.parse(kind.wireName), kind);
      }
      expect(Method.parse('scan'), isNull);
      expect(EventKind.parse('paused'), isNull);
    });

    test('of the technologies', () {
      final devices = [
        for (final technology in ScannerTechnology.values)
          ScannerDevice(id: 'x', name: 'X', technology: technology),
      ];

      final written = json(
        encodeResponse(Response.ok(3, ListDevicesResult(devices))),
      ) as Map;

      expect(
        [
          for (final device in (written['result'] as Map)['devices'] as List)
            (device as Map)['technology'],
        ],
        ['twain', 'wia'],
      );
    });

    test('are read back to the same values', () {
      for (final category in ScanErrorCategory.values) {
        final event = ErrorEvent(
          scanId: 1,
          category: category,
          message: 'm',
          pageCount: 0,
        );

        final read = decodeEvent(encodeEvent(event)) as ErrorEvent;

        expect(read.category, category);
        expect(read.message, 'm');
      }
      for (final source in PaperSource.values) {
        for (final mode in ColorMode.values) {
          final written = settings.copyWith(
            paperSource: source,
            colorMode: mode,
          );

          final read = decodeRequest(
            encodeRequest(
              Request(
                1,
                StartScanParams(
                  deviceId: 'd',
                  settings: written,
                  output: fileOutput,
                ),
              ),
            ),
          );

          expect((read.params as StartScanParams).settings, written);
        }
      }
    });
  });
}
