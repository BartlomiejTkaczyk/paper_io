import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io/src/client/host_connection.dart';
import 'package:paper_io/src/client/host_process.dart';

import 'real_host.dart';

/// Runs the client of `lib/src/client/` on the built `paper_io_host.exe`.
///
/// The tests in `test/client/` put a stand-in in place of the helper
/// program. These show what a stand-in cannot: that the client starts the
/// real program, understands it, notices its end and starts it again.
///
/// The helper program has to be built first; the tests are skipped without
/// it.
void main() {
  /// How long a real program may take over anything here.
  const patience = Timeout(Duration(seconds: 40));

  late Directory temp;
  late HostConnection connection;
  final started = <HostProcess>[];

  setUp(() {
    temp = Directory.systemTemp.createTempSync('paper_io_client_test');
  });

  tearDown(() async {
    await connection.close();
    for (final process in started) {
      process.kill();
      // Only a program that is gone has let go of its files in [temp].
      await process.exitCode;
    }
    started.clear();
    temp.deleteSync(recursive: true);
  });

  String inTemp(String name) => '${temp.path}${Platform.pathSeparator}$name';

  Matcher scanError(ScanErrorCategory category, [String text = '']) =>
      isA<ScanException>()
          .having((e) => e.category, 'category', category)
          .having((e) => e.message, 'message', contains(text));

  group('the client on paper_io_host.exe', skip: RealHost.notBuilt, () {
    // Otherwise a change in the C# sources would be tested on the program
    // built before it.
    setUpAll(() {
      expect(
        RealHost.sourcesNewerThanBuild(),
        isEmpty,
        reason: 'Build it again: ${RealHost.buildCommand}',
      );
    });

    /// A client of a helper program with virtual scanners.
    ///
    /// With [scan], the only scanner is `a`, which behaves during a scan as
    /// [scan] says (the fields are listed in `host/README.md`). Without it,
    /// the scanners are the built-in virtual ones.
    HostConnection connect({
      Map<String, Object?>? scan,
      Duration idleTimeout = const Duration(minutes: 5),
      List<String> arguments = const [],
    }) {
      arguments = ['--engine=virtual', ...arguments];
      if (scan != null) {
        final scenario = File(inTemp('scenario.json'));
        scenario.writeAsStringSync(
          jsonEncode({
            'devices': [
              {'id': 'a', 'name': 'A', 'technology': 'twain', 'scan': scan},
            ],
          }),
        );
        arguments.add('--virtual-scenario=${scenario.path}');
      }
      return connection = HostConnection(
        idleTimeout: idleTimeout,
        launch: () async {
          final process = await startHostProcess(
            File(RealHost.exePath).absolute.path,
            arguments,
          );
          started.add(process);
          return process;
        },
      );
    }

    /// The scanner with [id], as an application holds one it has stored.
    ScannerDevice scanner(String id) =>
        ScannerDevice(id: id, name: id, technology: ScannerTechnology.twain);

    Future<HostScan> scanOn(String deviceId, PaperSource source) =>
        connection.startScan(
          device: scanner(deviceId),
          settings: ScanSettings(
            paperSource: source,
            resolution: 100,
            colorMode: ColorMode.color,
            pageSize: PageSize(210, 297),
          ),
          output: ScanOutput(format: ImageFormat.png),
          directory: inTemp('scans'),
        );

    test('lists the scanners and asks one what it can do', () async {
      connect();

      final devices = await connection.listDevices();
      final capabilities = await connection.getCapabilities(devices.first);

      expect(devices.map((device) => device.id), contains('virtual-duplex'));
      expect(capabilities.paperSources, isNotEmpty);
      expect(started, hasLength(1));
    }, timeout: patience);

    test('scans to files in the given folder', () async {
      connect();

      final scan = await scanOn('virtual-duplex', PaperSource.duplex);
      final pages = await scan.pages.toList();

      expect(pages.map((page) => page.index), [0, 1, 2, 3, 4, 5]);
      for (final page in pages) {
        expect(page.path, startsWith(inTemp('scans')));
        expect(File(page.path!).lengthSync(), greaterThan(0));
      }
    }, timeout: patience);

    test('cancels a scan and runs the next one', () async {
      connect(scan: {'sheets': 50, 'pageDelayMs': 100});
      final scan = await scanOn('a', PaperSource.feeder);
      final seen = <Object>[];

      await for (final page in scan.pages.handleError(seen.add)) {
        seen.add(page.index);
        if (page.index == 0) await scan.cancel();
      }

      expect(seen.first, 0);
      expect(seen.last, scanError(ScanErrorCategory.cancelled));
      expect(seen.length, lessThan(50));

      final next = await scanOn('a', PaperSource.flatbed);
      expect(await next.pages.toList(), hasLength(1));
      expect(started, hasLength(1));
    }, timeout: patience);

    test('reports a scanner that is not there', () async {
      connect();

      await expectLater(
        connection.getCapabilities(scanner('no such scanner')),
        throwsA(scanError(ScanErrorCategory.deviceUnavailable)),
      );
    }, timeout: patience);

    test('after a crash during a scan starts the program again', () async {
      connect(scan: {'sheets': 5, 'crashAfterPages': 2});
      final scan = await scanOn('a', PaperSource.feeder);
      final seen = <Object>[];

      await for (final page in scan.pages.handleError(seen.add)) {
        seen.add(page.index);
      }

      expect(seen.last, scanError(ScanErrorCategory.driverFailure));
      expect(seen.whereType<int>(), everyElement(lessThan(2)));

      expect(await connection.listDevices(), hasLength(1));
      expect(started, hasLength(2));
    }, timeout: patience);

    test('after a driver ignored cancellation uses a new program', () async {
      connect(
        scan: {'sheets': 5, 'hangAfterPages': 1, 'ignoreCancel': true},
        arguments: ['--scan-timeout-seconds=1'],
      );
      final scan = await scanOn('a', PaperSource.feeder);
      final seen = <Object>[];

      await for (final page in scan.pages.handleError(seen.add)) {
        seen.add(page.index);
      }
      // At once: the program that gave up the scan is still ending.
      final devices = await connection.listDevices();

      expect(seen, [0, scanError(ScanErrorCategory.driverFailure)]);
      expect(devices, hasLength(1));
      expect(started, hasLength(2));
      // The request that crossed its end did not change how it ended.
      expect(await started.first.exitCode, 4);
    }, timeout: patience);

    test('after the program ended for being idle starts it again', () async {
      connect(idleTimeout: const Duration(seconds: 1));
      await connection.listDevices();

      expect(await started.single.exitCode, 0);

      expect(await connection.listDevices(), isNotEmpty);
      expect(started, hasLength(2));
    }, timeout: patience);

    test('close ends the program', () async {
      connect();
      await connection.listDevices();

      await connection.close();

      expect(await started.single.exitCode, 0);
    }, timeout: patience);

    test('close during a scan ends the scan as cancelled', () async {
      connect(scan: {'sheets': 50, 'pageDelayMs': 100});
      final scan = await scanOn('a', PaperSource.feeder);
      final seen = <Object>[];
      final closed = scan.pages
          .handleError(seen.add)
          .forEach((page) => seen.add(page.index));

      await connection.close();
      await closed;

      expect(seen.last, scanError(ScanErrorCategory.cancelled));
      expect(await started.single.exitCode, 0);
    }, timeout: patience);
  });

  group('the client on a program that is not the helper program', () {
    test('reports a program that is not there', () async {
      connection = HostConnection(
        launch: () => startHostProcess(inTemp('paper_io_host.exe'), const []),
      );

      await expectLater(
        connection.listDevices(),
        throwsA(
          scanError(ScanErrorCategory.driverFailure, 'could not be started'),
        ),
      );
    }, timeout: patience);

    test('ends a program that does not answer', () async {
      connection = HostConnection(
        pingInterval: const Duration(milliseconds: 100),
        launch: () async {
          // Reads its input to the end and writes nothing before that.
          final process = await startHostProcess(
            '${Platform.environment['SystemRoot']}\\System32\\sort.exe',
            const [],
          );
          started.add(process);
          return process;
        },
      );

      await expectLater(
        connection.listDevices(),
        throwsA(
          scanError(ScanErrorCategory.driverFailure, 'stopped answering'),
        ),
      );
      // Completes only for a program that is gone.
      await started.single.exitCode;
    }, timeout: patience);
  });
}
