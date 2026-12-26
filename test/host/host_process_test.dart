import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io/src/protocol/messages.dart';

import 'real_host.dart';

/// Starts the built `paper_io_host.exe` from Dart and talks to it over the
/// protocol.
///
/// The tests of the helper program (`HostProcessTests.cs`) start it with
/// .NET, which gives a child process ordinary pipes. The Dart runtime gives
/// it pipes opened for overlapped I/O, and on those the helper program once
/// answered only the first request while every one of its own tests passed.
/// These tests repeat, on Dart's pipes, what depends on the pipes: reading,
/// writing, and how the program ends.
///
/// The helper program has to be built first; the tests are skipped without
/// it.
void main() {
  group('paper_io_host.exe started from Dart', skip: RealHost.notBuilt, () {
    late Directory temp;
    final started = <RealHost>[];

    setUp(() {
      temp = Directory.systemTemp.createTempSync('paper_io_host_test');
    });

    tearDown(() async {
      for (final host in started) {
        await host.dispose();
      }
      started.clear();
      temp.deleteSync(recursive: true);
    });

    String inTemp(String name) => '${temp.path}${Platform.pathSeparator}$name';

    /// Starts the helper program and sends `hello`.
    ///
    /// With [scan], its only scanner is the virtual scanner `a`, which
    /// behaves during a scan as [scan] says (the fields are listed in
    /// `host/README.md`). Without it, the scanners are the built-in virtual
    /// ones.
    Future<RealHost> start({
      Map<String, Object?>? scan,
      List<String> arguments = const ['--engine=virtual'],
      int? idleTimeoutSeconds,
    }) async {
      final host = await RealHost.start([
        ...arguments,
        if (scan != null) RealHost.scenarioArgument(scan, temp),
      ]);
      started.add(host);
      await host.hello(idleTimeoutSeconds: idleTimeoutSeconds);
      return host;
    }

    /// A scan of PNG pages into the folder `scans` of the test.
    StartScanParams scanOf(String deviceId, PaperSource source) =>
        StartScanParams(
          deviceId: deviceId,
          settings: ScanSettings(
            paperSource: source,
            resolution: 100,
            colorMode: ColorMode.color,
            pageSize: PageSize(210, 297),
          ),
          output: OutputSettings(
            ScanOutput(format: ImageFormat.png),
            directory: inTemp('scans'),
          ),
        );

    List<PageEvent> pagesOf(List<EventMessage> events) =>
        events.whereType<PageEvent>().toList();

    test(
      'the helper program was built from its current sources',
      RealHost.expectBuiltFromSources,
    );

    test('answers every request, also one it had to wait for', () async {
      final host = await start();

      for (var i = 0; i < 3; i++) {
        // Long enough for the helper program to be waiting for a request
        // before the request is written.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        final response = await host.call(const PingParams());

        expect(response.result, isA<EmptyResult>());
      }
    });

    test('delivers a scan as files', () async {
      final host = await start();

      final scanId = await host.startScan(
        scanOf('virtual-duplex', PaperSource.duplex),
      );
      final events = await host.readScan(scanId);

      final pages = pagesOf(events);
      expect(pages.map((page) => page.index), [0, 1, 2, 3, 4, 5]);
      for (final page in pages) {
        expect(page.path, startsWith(inTemp('scans')));
        expect(File(page.path).lengthSync(), greaterThan(0));
      }
      expect(
        events.last,
        isA<FinishedEvent>().having((e) => e.pageCount, 'pageCount', 6),
      );
    });

    test('loses no page while the client does not read', () async {
      const pages = 30;
      final host = await start(scan: {'sheets': pages});

      host.pauseReading();
      final accepted = host.startScan(scanOf('a', PaperSource.feeder));
      // The events of so many pages do not fit in the pipe, so the helper
      // program now waits with some of them for the client.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      host.resumeReading();
      final events = await host.readScan(await accepted);

      expect(pagesOf(events).map((page) => page.index), [
        for (var index = 0; index < pages; index++) index,
      ]);
      expect(events.last, isA<FinishedEvent>());
    });

    test('cancels a scan and runs the next one', () async {
      final host = await start(scan: {'sheets': 50, 'pageDelayMs': 100});
      final scanId = await host.startScan(scanOf('a', PaperSource.feeder));
      await host.nextEvent();

      final cancelled = await host.call(CancelScanParams(scanId: scanId));
      final events = await host.readScan(scanId);

      expect(cancelled.error, isNull);
      expect(
        events.last,
        isA<ErrorEvent>()
            .having((e) => e.category, 'category', ScanErrorCategory.cancelled)
            .having((e) => e.pageCount, 'pageCount', lessThan(50)),
      );

      final next = await host.startScan(scanOf('a', PaperSource.flatbed));
      expect((await host.readScan(next)).last, isA<FinishedEvent>());
    });

    test('ends a scan that makes no progress, and keeps working', () async {
      final host = await start(
        scan: {'hangAfterPages': 1},
        arguments: ['--engine=virtual', '--scan-timeout-seconds=1'],
      );

      final scanId = await host.startScan(scanOf('a', PaperSource.feeder));
      final events = await host.readScan(scanId);

      expect(
        events.last,
        isA<ErrorEvent>()
            .having(
              (e) => e.category,
              'category',
              ScanErrorCategory.driverFailure,
            )
            .having((e) => e.pageCount, 'pageCount', 1),
      );
      expect((await host.call(const PingParams())).error, isNull);
    });

    test('ends by itself after being idle', () async {
      final host = await start(idleTimeoutSeconds: 1);

      expect(await host.exitCode, 0);
      await host.outputClosed;
    });

    test('answers shutdown and ends, even with a driver that hangs', () async {
      final host = await start(
        scan: {'sheets': 5, 'hangAfterPages': 1, 'ignoreCancel': true},
      );
      await host.startScan(scanOf('a', PaperSource.feeder));
      await host.nextEvent();

      final response = await host.call(const ShutdownParams());

      expect(response.error, isNull);
      // 4: the driver did not react to the cancellation.
      expect(await host.exitCode, 4);
      await host.outputClosed;
    });

    test('a crash during a scan closes the output', () async {
      final host = await start(
        scan: {'sheets': 5, 'crashAfterPages': 2, 'pageDelayMs': 50},
      );

      await host.startScan(scanOf('a', PaperSource.feeder));

      expect(await host.exitCode, isNot(0));
      await host.outputClosed;
    });

    test('ends when its input is closed, also during a scan', () async {
      final host = await start(scan: {'sheets': 100, 'pageDelayMs': 100});
      await host.startScan(scanOf('a', PaperSource.feeder));
      await host.nextEvent();

      await host.closeInput();

      expect(await host.exitCode, 0);
      await host.outputClosed;
    });

    // The only test here that uses the drivers of this computer. It needs
    // no scanner: an empty list is a list too.
    test(
      'with the real engine: lists scanners, refuses an unknown one, ends',
      () async {
        final host = await start(
          arguments: ['--engine=naps2', '--list-timeout-seconds=10'],
        );
        const listing = Duration(seconds: 45);

        final listed = await host.call(
          const ListDevicesParams(),
          limit: listing,
        );
        final unknown = await host.call(
          const GetCapabilitiesParams(deviceId: 'twain:no such driver'),
          limit: listing,
        );
        await host.closeInput();

        expect(listed.error, isNull);
        for (final device in (listed.result! as ListDevicesResult).devices) {
          final prefix = switch (device.technology) {
            ScannerTechnology.twain => 'twain:',
            ScannerTechnology.wia => 'wia:',
          };
          expect(device.id, startsWith(prefix));
          expect(device.name.trim(), isNotEmpty);
        }
        expect(unknown.error?.category, 'deviceUnavailable');
        // The worker processes of the engine must not keep the pipes open.
        expect(await host.exitCode, 0);
        await host.outputClosed;
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
