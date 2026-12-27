import 'dart:async';
import 'dart:io' show pid;

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io/src/client/host_connection.dart';
import 'package:paper_io/src/client/host_scan.dart';
import 'package:paper_io/src/client/host_session.dart';
import 'package:paper_io/src/protocol/frame_codec.dart';
import 'package:paper_io/src/protocol/message_codec.dart';
import 'package:paper_io/src/protocol/messages.dart';

import '../matchers.dart';
import 'fake_host_process.dart';

void main() {
  /// Short enough for a test to wait until a program is taken for hung.
  const pingInterval = Duration(milliseconds: 20);

  const directory = r'C:\scans\0a1b2c3d';

  late FakeHostLauncher launcher;
  late HostConnection connection;

  /// Replaces [connection]; for a test that needs other time limits.
  void connect({
    Duration pingInterval = const Duration(minutes: 1),
    Duration shutdownLimit = const Duration(seconds: 5),
  }) {
    connection = HostConnection(
      launch: launcher.launch,
      pingInterval: pingInterval,
      shutdownLimit: shutdownLimit,
    );
  }

  setUp(() {
    launcher = FakeHostLauncher(withScanner);
    connect();
  });

  tearDown(() => connection.close());

  Future<HostScan> startScan({void Function()? onEnd}) => connection.startScan(
    device: device,
    settings: settings,
    output: output,
    directory: directory,
    onEnd: onEnd ?? () {},
  );

  /// A page in the folder of the scan, unless [path] names another file.
  PageEvent page(int index, {int scanId = 1, String? path}) =>
      pageEvent(index, path ?? '$directory\\page-$index.png', scanId: scanId);

  /// What [scan] reported until its stream closed: the index of each page
  /// and each error, in order.
  Future<List<Object>> reported(HostScan scan) {
    final seen = <Object>[];
    final closed = Completer<List<Object>>();
    scan.pages.listen(
      (page) => seen.add(page.index),
      onError: seen.add,
      onDone: () => closed.complete(seen),
    );
    return closed.future;
  }

  const driverFailure = ScanErrorCategory.driverFailure;
  const cancelled = ScanErrorCategory.cancelled;

  group('starting the helper program', () {
    test('waits for the first call', () async {
      expect(launcher.started, isEmpty);

      await connection.listDevices();

      expect(launcher.started, hasLength(1));
    });

    test('says hello before anything else', () async {
      connection = HostConnection(
        launch: launcher.launch,
        logFile: r'C:\logs\host.log',
        idleTimeout: const Duration(milliseconds: 1500),
      );

      await connection.listDevices();

      final requests = launcher.last.requests;
      expect(requests.map((request) => request.params.method), [
        Method.hello,
        Method.listDevices,
      ]);
      final hello = requests.first.params as HelloParams;
      expect(hello.protocolVersion, 1);
      expect(hello.logFile, r'C:\logs\host.log');
      expect(hello.idleTimeoutSeconds, 2);
      expect(hello.parentProcessId, pid);
    });

    test('numbers the requests from 1', () async {
      await connection.listDevices();
      await connection.getCapabilities(device);

      expect(launcher.last.requests.map((request) => request.id), [1, 2, 3]);
    });

    test('is done once for calls made at the same time', () async {
      final results = await Future.wait([
        connection.listDevices(),
        connection.listDevices(),
      ]);

      expect(results, [
        [device],
        [device],
      ]);
      expect(launcher.started, hasLength(1));
      expect(launcher.last.requestsFor(Method.hello), hasLength(1));
    });

    test('is done once for calls made one after another', () async {
      await connection.listDevices();
      await connection.listDevices();

      expect(launcher.started, hasLength(1));
    });

    test('that fails is reported, and tried again on the next call', () async {
      launcher.failure = const ScanException(driverFailure, 'No such file.');

      await expectLater(
        connection.listDevices(),
        throwsA(scanError(driverFailure, 'No such file.')),
      );

      launcher.failure = null;
      expect(await connection.listDevices(), [device]);
    });

    test('a program that refuses hello is ended and reported', () async {
      launcher.prepare = (host) => host.on(Method.hello, (request) {
        host.refuse(
          request,
          ProtocolErrors.versionMismatch,
          'The helper speaks protocol 2, the client asked for 1.',
        );
      });

      await expectLater(
        connection.listDevices(),
        throwsA(scanError(driverFailure, 'protocol 2')),
      );
      expect(launcher.last.killed, isTrue);
      expect(launcher.last.requestsFor(Method.listDevices), isEmpty);
    });

    test(
      'a program that speaks another protocol is ended and reported',
      () async {
        launcher.prepare = (host) => host.on(Method.hello, (request) {
          host.reply(
            request,
            const HelloResult(protocolVersion: 2, hostVersion: 'fake'),
          );
        });

        await expectLater(
          connection.listDevices(),
          throwsA(scanError(driverFailure, 'protocol 2')),
        );
        expect(launcher.last.killed, isTrue);
        expect(launcher.last.requestsFor(Method.listDevices), isEmpty);
      },
    );

    test('a program that cannot be sent hello is ended', () async {
      connection = HostConnection(
        launch: launcher.launch,
        // Longer than a message may be.
        logFile: 'C:\\${'x' * Frame.maxJsonPayload}',
      );

      await expectLater(connection.listDevices(), throwsArgumentError);
      expect(launcher.last.killed, isTrue);
    });
  });

  group('a request', () {
    test('listDevices returns the scanners', () async {
      expect(await connection.listDevices(), [device]);
    });

    test('getCapabilities asks about one scanner', () async {
      expect(await connection.getCapabilities(device), capabilities);

      final request = launcher.last.requestsFor(Method.getCapabilities).single;
      expect((request.params as GetCapabilitiesParams).deviceId, 'twain:A');
    });

    test('that the program refuses throws what the program said', () async {
      launcher.prepare = (host) {
        withScanner(host);
        host.on(Method.getCapabilities, (request) {
          host.refuse(request, 'deviceUnavailable', 'The scanner is off.');
        });
      };

      await expectLater(
        connection.getCapabilities(device),
        throwsA(
          scanError(ScanErrorCategory.deviceUnavailable, 'The scanner is off.'),
        ),
      );

      // The program itself is fine and stays.
      expect(await connection.listDevices(), [device]);
      expect(launcher.started, hasLength(1));
      expect(launcher.last.killed, isFalse);
    });

    test('gets its own response, whatever the order', () async {
      launcher.prepare = (host) {};
      final devices = connection.listDevices();
      final caps = connection.getCapabilities(device);
      await pumpEventQueue();
      final host = launcher.last;

      host.reply(
        host.requestsFor(Method.getCapabilities).single,
        CapabilitiesResult(capabilities),
      );
      host.reply(
        host.requestsFor(Method.listDevices).single,
        ListDevicesResult([device]),
      );

      expect(await caps, capabilities);
      expect(await devices, [device]);
    });
  });

  group('a scan', () {
    test('asks for files in the given folder', () async {
      await startScan();

      final request = launcher.last.requestsFor(Method.startScan).single;
      final params = request.params as StartScanParams;
      expect(params.deviceId, 'twain:A');
      expect(params.useDriverUi, isFalse);
      expect(params.settings, settings);
      expect(params.output.directory, directory);
      expect(params.output.format, ImageFormat.png);
    });

    test('without settings asks for the window of the driver', () async {
      await connection.startScan(
        device: device,
        settings: null,
        output: output,
        directory: directory,
        onEnd: () {},
        parentWindow: 0x1F0A2C,
      );

      final request = launcher.last.requestsFor(Method.startScan).single;
      final params = request.params as StartScanParams;
      expect(params.useDriverUi, isTrue);
      expect(params.settings, isNull);
      expect(params.parentWindow, 0x1F0A2C);
    });

    test('reports its pages in order and closes when it is done', () async {
      final scan = await startScan();
      final host = launcher.last;

      host.emit(page(0));
      host.emit(page(1));
      host.emit(const FinishedEvent(scanId: 1, pageCount: 2));

      expect(await reported(scan), [0, 1]);
    });

    test('reports a page as the program described it', () async {
      final scan = await startScan();
      launcher.last.emit(page(0));

      final received = await scan.pages.first;

      expect(received.index, 0);
      expect(received.width, 2480);
      expect(received.height, 3508);
      expect(received.dpiX, 300);
      expect(received.colorMode, ColorMode.grayscale);
      expect(received.format, ImageFormat.png);
    });

    test('takes a page that comes in one read with its acceptance', () async {
      launcher.prepare = (host) => host.on(Method.startScan, (request) {
        host.sendBytes([
          for (final json in [
            encodeResponse(
              Response.ok(request.id, const StartScanResult(scanId: 1)),
            ),
            encodeEvent(page(0)),
            encodeEvent(const FinishedEvent(scanId: 1, pageCount: 1)),
          ])
            ...Frame.json(json).toBytes(),
        ]);
      });

      final scan = await startScan();

      expect(await reported(scan), [0]);
      expect(launcher.last.killed, isFalse);
    });

    test('keeps its pages until somebody listens', () async {
      final scan = await startScan();
      launcher.last.emit(page(0));
      launcher.last.emit(const FinishedEvent(scanId: 1, pageCount: 1));
      await pumpEventQueue();

      expect(await reported(scan), [0]);
    });

    test('that was broken off says why, after its pages', () async {
      final scan = await startScan();
      final host = launcher.last;

      host.emit(page(0));
      host.emit(
        const ErrorEvent(
          scanId: 1,
          category: ScanErrorCategory.paperJam,
          message: 'Paper jam.',
          pageCount: 1,
        ),
      );

      expect(await reported(scan), [
        0,
        scanError(ScanErrorCategory.paperJam, 'Paper jam.'),
      ]);
      // The program itself is fine and stays.
      expect(await connection.listDevices(), [device]);
      expect(launcher.started, hasLength(1));
    });

    test('tells of its end before its listener hears of it', () async {
      final order = <String>[];
      final scan = await startScan(onEnd: () => order.add('end'));
      final closed = Completer<void>();
      scan.pages.listen(
        (page) => order.add('page ${page.index}'),
        onError: (Object _) => order.add('error'),
        onDone: closed.complete,
      );

      launcher.last.emit(page(0));
      launcher.last.emit(
        const ErrorEvent(
          scanId: 1,
          category: ScanErrorCategory.paperJam,
          message: 'Paper jam.',
          pageCount: 1,
        ),
      );
      await closed.future;

      // Whoever hears the error can start the next scan from there.
      expect(order, contains('page 0'));
      expect(order, containsAllInOrder(['end', 'error']));
      expect(order.where((entry) => entry == 'end'), hasLength(1));
    });

    test('tells of its end also when nobody listens to it', () async {
      var ended = 0;
      await startScan(onEnd: () => ended++);

      launcher.last.emit(page(0));
      launcher.last.emit(const FinishedEvent(scanId: 1, pageCount: 1));
      await pumpEventQueue();

      expect(ended, 1);
    });

    test('tells of its end when the program is gone', () async {
      var ended = 0;
      final scan = await startScan(onEnd: () => ended++);

      launcher.last.exit(1);

      expect(await reported(scan), [scanError(driverFailure)]);
      expect(ended, 1);
    });

    test('can be followed by another', () async {
      final first = await startScan();
      final host = launcher.last;
      host.emit(page(0));
      host.emit(const FinishedEvent(scanId: 1, pageCount: 1));
      expect(await reported(first), [0]);

      final second = await startScan();
      host.emit(page(0, scanId: 2));
      host.emit(page(1, scanId: 2));
      host.emit(const FinishedEvent(scanId: 2, pageCount: 2));

      expect(await reported(second), [0, 1]);
    });

    test('keeps another from starting while it runs', () async {
      final scan = await startScan();
      final host = launcher.last;

      await expectLater(startScan(), throwsStateError);

      host.emit(page(0));
      host.emit(const FinishedEvent(scanId: 1, pageCount: 1));
      expect(await reported(scan), [0]);
      expect(host.requestsFor(Method.startScan), hasLength(1));
    });

    test('keeps another from starting before it is accepted', () async {
      launcher.prepare = (host) => host.leaveUnanswered(Method.startScan);
      final accepted = startScan();

      await expectLater(startScan(), throwsStateError);

      final host = launcher.last;
      host.reply(
        host.requestsFor(Method.startScan).single,
        const StartScanResult(scanId: 1),
      );
      host.emit(page(0));
      host.emit(const FinishedEvent(scanId: 1, pageCount: 1));
      expect(await reported(await accepted), [0]);
    });

    test('is cancelled by its number', () async {
      final scan = await startScan();
      final host = launcher.last;
      host.on(Method.cancelScan, (request) {
        host.reply(request);
        host.emit(
          const ErrorEvent(
            scanId: 1,
            category: cancelled,
            message: 'The scan was cancelled.',
            pageCount: 0,
          ),
        );
      });

      await scan.cancel();

      final request = host.requestsFor(Method.cancelScan).single;
      expect((request.params as CancelScanParams).scanId, 1);
      expect(await reported(scan), [scanError(cancelled)]);
    });

    test('that has ended is not cancelled any more', () async {
      final scan = await startScan();
      final host = launcher.last;
      host.emit(const FinishedEvent(scanId: 1, pageCount: 0));
      await reported(scan);

      await scan.cancel();

      expect(host.requestsFor(Method.cancelScan), isEmpty);
    });
  });

  group('a program that crashes', () {
    test('during a scan ends the scan with a driver failure', () async {
      final scan = await startScan();
      final host = launcher.last;

      host.emit(page(0));
      host.exit(-1073741819);

      expect(await reported(scan), [
        0,
        scanError(driverFailure, 'exit code -1073741819'),
      ]);
    });

    test('is replaced by a new one on the next call', () async {
      final scan = await startScan();
      launcher.last.exit(1);
      await reported(scan);

      expect(await connection.listDevices(), [device]);

      expect(launcher.started, hasLength(2));
      final requests = launcher.last.requests;
      expect(requests.first.params, isA<HelloParams>());
      expect(requests.first.id, 1);
      // The scan it broke off is not started again.
      expect(launcher.last.requestsFor(Method.startScan), isEmpty);
    });

    test('before it answers fails the request', () async {
      launcher.prepare = (host) {
        host.on(Method.listDevices, (_) => host.exit(1));
      };

      await expectLater(
        connection.listDevices(),
        throwsA(scanError(driverFailure, 'exit code 1')),
      );
      // The request is not made again by itself.
      expect(launcher.started, hasLength(1));
    });

    test('lets a cancel of its scan end quietly', () async {
      final scan = await startScan();
      final host = launcher.last;
      host.on(Method.cancelScan, (_) => host.exit(1));

      await scan.cancel();

      expect(await reported(scan), [scanError(driverFailure)]);
    });
  });

  group('a program that stops answering', () {
    setUp(() => connect(pingInterval: pingInterval));

    test('is ended and reported', () async {
      launcher.prepare = (host) {
        host.on(Method.listDevices, (_) => host.hang());
      };

      await expectLater(
        connection.listDevices(),
        throwsA(scanError(driverFailure, 'stopped answering')),
      );
      expect(launcher.last.killed, isTrue);
    });

    test('is replaced by a new one on the next call', () async {
      launcher.prepare = (host) {
        host.on(Method.listDevices, (_) => host.hang());
      };
      await expectLater(connection.listDevices(), throwsA(anything));

      launcher.prepare = withScanner;

      expect(await connection.listDevices(), [device]);
      expect(launcher.started, hasLength(2));
    });

    test('during a scan ends the scan with a driver failure', () async {
      final scan = await startScan();
      final host = launcher.last;

      host.emit(page(0));
      host.hang();

      expect(await reported(scan), [
        0,
        scanError(driverFailure, 'stopped answering'),
      ]);
      expect(host.killed, isTrue);
    });

    test('before hello is ended and reported', () async {
      launcher.prepare = (host) => host.hang();

      await expectLater(
        connection.listDevices(),
        throwsA(scanError(driverFailure, 'stopped answering')),
      );
      expect(launcher.last.killed, isTrue);
    });
  });

  group('a program that answers', () {
    setUp(() => connect(pingInterval: pingInterval));

    test('is left alone while a driver takes long', () async {
      launcher.prepare = (host) => host.on(Method.listDevices, (request) {
        Timer(pingInterval * 10, () {
          host.reply(request, ListDevicesResult([device]));
        });
      });

      expect(await connection.listDevices(), [device]);

      expect(launcher.last.killed, isFalse);
      expect(launcher.last.requestsFor(Method.ping), isNotEmpty);
    });

    test('is left alone while a scan takes long', () async {
      final scan = await startScan();
      final host = launcher.last;
      Timer(pingInterval * 10, () {
        host.emit(const FinishedEvent(scanId: 1, pageCount: 0));
      });

      expect(await reported(scan), isEmpty);

      expect(host.killed, isFalse);
      expect(host.requestsFor(Method.ping), isNotEmpty);
    });

    test('is left alone when it refuses a ping', () async {
      launcher.prepare = (host) {
        host.on(Method.ping, (request) {
          host.refuse(request, ProtocolErrors.invalidRequest, 'No pings.');
        });
        host.on(Method.listDevices, (request) {
          Timer(pingInterval * 10, () {
            host.reply(request, ListDevicesResult([device]));
          });
        });
      };

      expect(await connection.listDevices(), [device]);
      // A refusal is an answer, so the program is asked again and again.
      expect(launcher.last.requestsFor(Method.ping).length, greaterThan(1));

      await Future<void>.delayed(pingInterval * 5);
      expect(launcher.last.killed, isFalse);
    });

    test('gets no ping while nothing is waited for', () async {
      await connection.listDevices();

      await Future<void>.delayed(pingInterval * 5);

      // A ping counts as work, so the program would never end when idle.
      expect(launcher.last.requestsFor(Method.ping), isEmpty);
    });
  });

  group('a program that breaks the protocol', () {
    final breaks = <String, void Function(FakeHostProcess host)>{
      'bytes that are no frame': (host) => host.sendBytes([1, 0, 0, 0, 9, 0]),
      'a message that is not JSON': (host) => host.send('nonsense'),
      'a response to a request nobody made': (host) =>
          host.send('{"id":999,"result":{}}'),
      'an event of a scan that is not running': (host) =>
          host.emit(page(1, scanId: 99)),
      'a page outside the folder of its scan': (host) =>
          host.emit(page(1, path: r'C:\scans\page-1.png')),
      'a page that is the folder of its scan': (host) =>
          host.emit(page(1, path: '$directory\\.')),
      'a page without its file': (host) => host.send(
        '{"event":"page","scanId":1,"index":1,"width":10,"height":10,'
        '"dpiX":300,"dpiY":300,"colorMode":"color","format":"png"}',
      ),
      'a repeated page index': (host) => host.emit(page(0)),
      'a skipped page index': (host) => host.emit(page(2)),
      'a finished event with too many pages': (host) =>
          host.emit(const FinishedEvent(scanId: 1, pageCount: 2)),
      'a finished event with too few pages': (host) =>
          host.emit(const FinishedEvent(scanId: 1, pageCount: 0)),
      'an error event with the wrong page count': (host) => host.emit(
        const ErrorEvent(
          scanId: 1,
          category: ScanErrorCategory.paperJam,
          message: 'Paper jam.',
          pageCount: 2,
        ),
      ),
    };

    for (final MapEntry(key: what, value: send) in breaks.entries) {
      test('with $what is ended, and its scan with it', () async {
        final scan = await startScan();
        final host = launcher.last;

        host.emit(page(0));
        send(host);

        expect(await reported(scan), [
          0,
          scanError(driverFailure, 'cannot read'),
        ]);
        expect(host.killed, isTrue);

        expect(await connection.listDevices(), [device]);
        expect(launcher.started, hasLength(2));
      });
    }

    test('with a first page whose index is not zero is ended', () async {
      final scan = await startScan();
      final host = launcher.last;

      host.emit(page(1));

      expect(await reported(scan), [scanError(driverFailure, 'cannot read')]);
      expect(host.killed, isTrue);
    });

    test('with a response of the wrong shape fails that request', () async {
      launcher.prepare = (host) => host.on(Method.listDevices, (request) {
        host.send('{"id":${request.id},"result":{}}');
      });

      await expectLater(
        connection.listDevices(),
        throwsA(scanError(driverFailure, 'cannot read')),
      );
      expect(launcher.last.killed, isTrue);
    });

    test('is not read any further', () async {
      final scan = await startScan();
      final host = launcher.last;

      // One read: a broken message and, after it, a page.
      host.sendBytes([
        ...Frame.json('nonsense').toBytes(),
        ...Frame.json(encodeEvent(page(0))).toBytes(),
      ]);

      expect(await reported(scan), [scanError(driverFailure)]);
    });
  });

  // The program ends by its own choice after being idle (exit code 0) and
  // when a driver ignored cancellation (exit code 4). It answers what it
  // worked on before it goes.
  for (final (code, why) in [
    (0, 'for being idle'),
    (4, 'for a driver that ignored cancellation'),
  ]) {
    group('a program that ended itself $why', () {
      test('is replaced by a new one on the next call', () async {
        await connection.listDevices();
        launcher.last.exit(code);
        await pumpEventQueue();

        expect(await connection.listDevices(), [device]);

        expect(launcher.started, hasLength(2));
      });

      test('has its last request made again of a new program', () async {
        await connection.listDevices();
        // The client does not know yet, and writes to a program that is
        // gone.
        launcher.last.exit(code);

        expect(await connection.getCapabilities(device), capabilities);

        expect(launcher.started, hasLength(2));
        expect(launcher.last.requestsFor(Method.getCapabilities), hasLength(1));
      });

      test('does not have a scan it did not accept started again', () async {
        launcher.prepare = (host) {
          host.on(Method.startScan, (_) => host.exit(code));
        };

        await expectLater(
          startScan(),
          throwsA(scanError(driverFailure, 'exit code $code')),
        );
        // The scanner may have taken in paper already.
        expect(launcher.started, hasLength(1));
      });

      test('has a request made again only once', () async {
        launcher.prepare = (host) {
          host.on(Method.listDevices, (_) => host.exit(code));
        };

        await expectLater(
          connection.listDevices(),
          throwsA(scanError(driverFailure, 'exit code $code')),
        );
        expect(launcher.started, hasLength(2));
      });

      test('does not have a scan it was running started again', () async {
        final scan = await startScan();
        launcher.last.emit(page(0));
        launcher.last.exit(code);

        expect(await reported(scan), [0, scanError(driverFailure)]);
        expect(launcher.started, hasLength(1));
      });
    });
  }

  test('after a scan the program gave up, the next call gets a new '
      'program', () async {
    final scan = await startScan();
    final host = launcher.last;

    // A driver hung and ignored cancellation: the program reports the scan
    // and ends.
    host.emit(page(0));
    host.emit(
      const ErrorEvent(
        scanId: 1,
        category: driverFailure,
        message: 'The scan stopped responding.',
        pageCount: 1,
      ),
    );
    host.exit(4);

    expect(await reported(scan), [
      0,
      scanError(driverFailure, 'stopped responding'),
    ]);
    expect(await connection.listDevices(), [device]);
    expect(launcher.started, hasLength(2));
  });

  group('close', () {
    test('starts no program', () async {
      await connection.close();

      expect(launcher.started, isEmpty);
    });

    test('asks the program to end and waits for it', () async {
      await connection.listDevices();
      final host = launcher.last;

      await connection.close();

      expect(host.requests.last.params, isA<ShutdownParams>());
      expect(host.hasExited, isTrue);
      expect(host.killed, isFalse);
    });

    test('asks only once', () async {
      await connection.listDevices();

      await Future.wait([connection.close(), connection.close()]);

      expect(launcher.last.requestsFor(Method.shutdown), hasLength(1));
    });

    test('ends by force a program that does not end in time', () async {
      connect(shutdownLimit: const Duration(milliseconds: 50));
      launcher.prepare = (host) {
        withScanner(host);
        host.on(Method.shutdown, host.reply);
      };
      await connection.listDevices();

      await connection.close();

      expect(launcher.last.killed, isTrue);
    });

    test(
      'ends by force a program that closed its output but runs on',
      () async {
        await connection.listDevices();
        final host = launcher.last;
        host.closeOutput();
        await pumpEventQueue();

        await connection.close();

        expect(host.killed, isTrue);
      },
    );

    test(
      'ends by force within the limit after output closed without exit',
      () async {
        connect(shutdownLimit: const Duration(milliseconds: 50));
        await connection.listDevices();
        final host = launcher.last;
        host.closeOutput();
        await pumpEventQueue();

        await connection.close();

        expect(host.killed, isTrue);
      },
    );

    test('sends no ping to a program that is ending', () async {
      connect(pingInterval: pingInterval);
      launcher.prepare = (host) {
        withScanner(host);
        // Ends only after a while, like a program that waits for a driver.
        host.on(Method.shutdown, (request) {
          host.reply(request);
          Timer(pingInterval * 6, () => host.exit(0));
        });
      };
      await startScan();
      final host = launcher.last;

      await connection.close();

      expect(host.killed, isFalse);
      expect(host.requestsFor(Method.ping), isEmpty);
    });

    test('lets a running scan end as the program ends it', () async {
      final scan = await startScan();
      final host = launcher.last;
      host.on(Method.shutdown, (request) {
        host.reply(request);
        host.emit(
          const ErrorEvent(
            scanId: 1,
            category: cancelled,
            message: 'The scan was cancelled.',
            pageCount: 0,
          ),
        );
        host.exit(0);
      });
      final pages = reported(scan);

      await connection.close();

      expect(await pages, [scanError(cancelled, 'The scan was cancelled.')]);
    });

    test('ends as cancelled what the program left unanswered', () async {
      launcher.prepare = (host) {
        host.on(Method.startScan, (request) {
          host.reply(request, const StartScanResult(scanId: 1));
        });
      };
      final scan = await startScan();
      final devices = connection.listDevices();
      final refused = expectLater(devices, throwsA(scanError(cancelled)));
      final pages = reported(scan);
      await pumpEventQueue();

      await connection.close();

      await refused;
      expect(await pages, [scanError(cancelled)]);
    });

    test('makes every later call throw', () async {
      await connection.listDevices();
      await connection.close();

      await expectLater(connection.listDevices(), throwsStateError);
      await expectLater(connection.getCapabilities(device), throwsStateError);
      await expectLater(startScan(), throwsStateError);
      expect(launcher.started, hasLength(1));
    });

    test('also ends a program that is just being started', () async {
      final devices = connection.listDevices();
      final refused = expectLater(devices, throwsStateError);

      await connection.close();

      await refused;
      final host = launcher.last;
      // No hello: the program is told to end as soon as it runs.
      expect(host.requests.single.params, isA<ShutdownParams>());
      expect(host.hasExited, isTrue);
      expect(host.killed, isFalse);
    });

    test('does not wait for a program to answer hello', () async {
      launcher.prepare = (host) => host.leaveUnanswered(Method.hello);
      final devices = connection.listDevices();
      final refused = expectLater(devices, throwsStateError);
      await pumpEventQueue();
      final host = launcher.last;

      await connection.close();

      await refused;
      expect(host.requests.last.params, isA<ShutdownParams>());
      expect(host.hasExited, isTrue);
      expect(host.killed, isFalse);
    });

    test('ends by force a program that answers ping but neither hello nor '
        'shutdown', () async {
      connect(
        pingInterval: pingInterval,
        shutdownLimit: const Duration(milliseconds: 50),
      );
      launcher.prepare = (host) => host
        ..leaveUnanswered(Method.hello)
        ..leaveUnanswered(Method.shutdown);
      final devices = connection.listDevices();
      final refused = expectLater(devices, throwsStateError);
      // Its answers to ping keep the program from being taken for hung.
      await Future<void>.delayed(pingInterval * 5);
      final host = launcher.last;
      expect(host.requestsFor(Method.ping), isNotEmpty);
      expect(host.hasExited, isFalse);

      await connection.close();

      await refused;
      expect(host.killed, isTrue);
    });
  });

  group('toIdleTimeoutSeconds', () {
    test('counts a part of a second as a full one', () {
      expect(toIdleTimeoutSeconds(const Duration(milliseconds: 500)), 1);
      expect(toIdleTimeoutSeconds(const Duration(microseconds: 1)), 1);
      expect(toIdleTimeoutSeconds(const Duration(microseconds: 1000001)), 2);
    });

    test('keeps whole seconds as they are', () {
      expect(toIdleTimeoutSeconds(const Duration(seconds: 1)), 1);
      expect(toIdleTimeoutSeconds(const Duration(minutes: 5)), 300);
    });

    test('keeps zero, which keeps the program running', () {
      expect(toIdleTimeoutSeconds(Duration.zero), 0);
    });

    test('stops at the longest time the protocol can say', () {
      expect(
        toIdleTimeoutSeconds(const Duration(seconds: 0x7FFFFFFF)),
        0x7FFFFFFF,
      );
      expect(toIdleTimeoutSeconds(const Duration(days: 365000)), 0x7FFFFFFF);
      // The longest time there is: rounding it up must not overflow.
      expect(
        toIdleTimeoutSeconds(const Duration(microseconds: 0x7FFFFFFFFFFFFFFF)),
        0x7FFFFFFF,
      );
    });
  });

  group('nextRequestId', () {
    test('counts up from 1', () {
      expect(nextRequestId(0), 1);
      expect(nextRequestId(1), 2);
      expect(nextRequestId(0x7FFFFFFE), 0x7FFFFFFF);
    });

    test('starts over after the largest number of the protocol', () {
      expect(nextRequestId(0x7FFFFFFF), 1);
    });
  });

  group('isFileDirectlyInFolder', () {
    const folder = r'C:\scans\0a1b2c3d';

    test('takes a file directly in the folder', () {
      expect(isFileDirectlyInFolder('$folder\\page-0001.png', folder), isTrue);
    });

    test('whichever slashes and letter case name it', () {
      expect(
        isFileDirectlyInFolder('c:/SCANS/0A1B2C3D/PAGE-0001.PNG', folder),
        isTrue,
      );
      expect(
        isFileDirectlyInFolder('$folder\\page-0001.png', 'c:/SCANS/0A1B2C3D'),
        isTrue,
      );
    });

    test('takes a folder written with a separator at its end', () {
      expect(
        isFileDirectlyInFolder('$folder\\page-0001.png', '$folder\\'),
        isTrue,
      );
      // The root of a drive is always written so.
      expect(isFileDirectlyInFolder(r'C:\page-0001.png', r'C:\'), isTrue);
    });

    test('takes no file anywhere else', () {
      expect(
        isFileDirectlyInFolder(r'C:\scans\page-0001.png', folder),
        isFalse,
      );
      expect(
        isFileDirectlyInFolder(r'C:\scans\0a1b2c3db\page-0001.png', folder),
        isFalse,
      );
      expect(
        isFileDirectlyInFolder('$folder\\deeper\\page-0001.png', folder),
        isFalse,
      );
      expect(
        isFileDirectlyInFolder(r'D:\scans\0a1b2c3d\page-0001.png', folder),
        isFalse,
      );
    });

    test('takes no path that names a folder', () {
      // The folder itself, the one above it, and a name that is missing.
      expect(isFileDirectlyInFolder('$folder\\.', folder), isFalse);
      expect(isFileDirectlyInFolder('$folder\\..', folder), isFalse);
      expect(isFileDirectlyInFolder('$folder\\', folder), isFalse);
    });

    test('takes no relative path, also one that leads into the folder', () {
      expect(isFileDirectlyInFolder('page-0001.png', folder), isFalse);
      expect(
        isFileDirectlyInFolder(r'0a1b2c3d\page-0001.png', folder),
        isFalse,
      );
      expect(isFileDirectlyInFolder(r'C:page-0001.png', r'C:\'), isFalse);
    });

    test('takes no path that reaches the folder another way', () {
      expect(
        isFileDirectlyInFolder(
          r'C:\scans\other\..\0a1b2c3d\page-0001.png',
          folder,
        ),
        isFalse,
      );
      expect(
        isFileDirectlyInFolder('$folder\\.\\page-0001.png', folder),
        isFalse,
      );
    });
  });
}
