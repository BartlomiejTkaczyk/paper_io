import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

import 'real_host.dart';

/// Runs the whole plugin, from `PaperIo` down, on the built
/// `paper_io_host.exe` with its virtual scanners.
///
/// The helper program has to be built first; the tests are skipped without
/// it.
void main() {
  /// How long a real program may take over anything here.
  const patience = Timeout(Duration(seconds: 40));

  /// Every PNG file starts with these bytes.
  const pngStart = [0x89, 0x50, 0x4E, 0x47];

  late Directory temp;
  late PaperIo paperIo;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('paper_io_api_host_test');
  });

  tearDown(() async {
    await paperIo.dispose();
    temp.deleteSync(recursive: true);
  });

  String inTemp(String name) => '${temp.path}${Platform.pathSeparator}$name';

  Matcher scanError(ScanErrorCategory category) =>
      isA<ScanException>().having((e) => e.category, 'category', category);

  group('PaperIo on paper_io_host.exe', skip: RealHost.notBuilt, () {
    // Otherwise a change in the C# sources would be tested on the program
    // built before it.
    setUpAll(() {
      expect(
        RealHost.sourcesNewerThanBuild(),
        isEmpty,
        reason: 'Build it again: ${RealHost.buildCommand}',
      );
    });

    /// The plugin on a helper program with virtual scanners.
    ///
    /// With [scan], the only scanner is `a`, which behaves during a scan as
    /// [scan] says (the fields are listed in `host/README.md`). Without it,
    /// the scanners are the built-in virtual ones.
    ///
    /// Only the scan folder is moved, into the folder of the test. The
    /// helper program is found and started as in an application.
    void start({Map<String, Object?>? scan}) {
      final arguments = ['--engine=virtual'];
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
      paperIo = PaperIo.forTesting(
        options: PaperIoOptions(
          hostExecutable: RealHost.exePath,
          hostArguments: arguments,
        ),
        scanRoot: inTemp('scans'),
      );
    }

    /// The scanner with [id], as an application holds one it has stored.
    ScannerDevice scanner(String id) =>
        ScannerDevice(id: id, name: id, technology: ScannerTechnology.twain);

    Future<ScanJob> scanOn(
      ScannerDevice device,
      PaperSource source, {
      int resolution = 100,
    }) => paperIo.scan(
      device,
      settings: ScanSettings(
        paperSource: source,
        resolution: resolution,
        colorMode: ColorMode.color,
        pageSize: PageSize(210, 297),
      ),
      output: ScanOutput(format: ImageFormat.png),
    );

    test('scans on a virtual scanner', () async {
      start();
      final devices = await paperIo.listDevices();
      final device = devices.firstWhere(
        (device) => device.id == 'virtual-duplex',
      );
      final capabilities = await paperIo.getCapabilities(device);

      final job = await scanOn(device, PaperSource.duplex);
      final result = await job.collect();

      expect(capabilities.paperSources, isNotEmpty);
      expect(result.error, isNull);
      expect(result.pages.map((page) => page.index), [0, 1, 2, 3, 4, 5]);
      for (final page in result.pages) {
        expect((await page.readBytes()).take(4), pngStart);
        expect(page.isAvailable, isFalse);
      }
    }, timeout: patience);

    test('scans again straight from the error of a scan', () async {
      start();
      // This scanner jams after two pages.
      final job = await scanOn(
        scanner('virtual-paper-jam'),
        PaperSource.feeder,
      );
      final seen = <int>[];

      // As an application does that tries again in its error handler.
      ScanJob? second;
      try {
        await for (final page in job.pages) {
          seen.add(page.index);
          await page.discard();
        }
        fail('The scan reported no error.');
      } on ScanException catch (e) {
        expect(e.category, ScanErrorCategory.paperJam);
        second = await scanOn(scanner('virtual-duplex'), PaperSource.duplex);
      }
      final result = await second.collect();

      expect(seen, [0, 1]);
      expect(result.error, isNull);
      expect(result.pages, hasLength(6));
    }, timeout: patience);

    test('cancels a scan, keeps its pages and scans again', () async {
      start(scan: {'sheets': 50, 'pageDelayMs': 100});
      final job = await scanOn(scanner('a'), PaperSource.feeder);
      final pages = <ScannedPage>[];

      Object? error;
      try {
        await for (final page in job.pages) {
          pages.add(page);
          if (page.index == 0) await job.cancel();
        }
      } on ScanException catch (e) {
        error = e;
      }

      expect(error, scanError(ScanErrorCategory.cancelled));
      expect(pages.first.index, 0);
      expect(pages.length, lessThan(50));
      // What was scanned before is still the application's to take.
      for (final page in pages) {
        expect((await page.readBytes()).take(4), pngStart);
      }

      // The flatbed of this scanner gives one page.
      final next = await scanOn(scanner('a'), PaperSource.flatbed);
      final result = await next.collect();

      expect(result.error, isNull);
      expect(result.pages, hasLength(1));
    }, timeout: patience);

    test('reports an empty feeder', () async {
      start();

      final job = await scanOn(
        scanner('virtual-empty-feeder'),
        PaperSource.feeder,
      );
      final result = await job.collect();

      expect(result.pages, isEmpty);
      expect(result.error, scanError(ScanErrorCategory.noPaper));
    }, timeout: patience);

    test('reports a scanner that is not there', () async {
      start();
      final gone = scanner('no such scanner');

      await expectLater(
        paperIo.getCapabilities(gone),
        throwsA(scanError(ScanErrorCategory.deviceUnavailable)),
      );

      // A scan of it is accepted and then ends with the same error.
      final job = await scanOn(gone, PaperSource.flatbed);
      final result = await job.collect();

      expect(result.pages, isEmpty);
      expect(result.error, scanError(ScanErrorCategory.deviceUnavailable));
    }, timeout: patience);

    test('refuses a setting the scanner does not offer', () async {
      start();

      // The scanner offers 100, 150, 200, 300 and 600 DPI.
      final job = await scanOn(
        scanner('virtual-duplex'),
        PaperSource.flatbed,
        resolution: 123,
      );
      final result = await job.collect();

      expect(result.pages, isEmpty);
      expect(result.error, scanError(ScanErrorCategory.unsupportedSetting));
    }, timeout: patience);

    test(
      'after a crash during a scan keeps the pages and scans again',
      () async {
        start(scan: {'sheets': 5, 'crashAfterPages': 2});
        final job = await scanOn(scanner('a'), PaperSource.feeder);
        final pages = <ScannedPage>[];

        // As an application does that tries again in its error handler.
        ScanJob? second;
        try {
          await for (final page in job.pages) {
            pages.add(page);
          }
          fail('The scan reported no error.');
        } on ScanException catch (e) {
          expect(e.category, ScanErrorCategory.driverFailure);
          // The flatbed gives its one page before the crash is due.
          second = await scanOn(scanner('a'), PaperSource.flatbed);
        }
        final result = await second.collect();

        expect(result.error, isNull);
        expect(result.pages, hasLength(1));
        // The pages that arrived before the crash are finished files.
        expect(pages.map((page) => page.index), everyElement(lessThan(2)));
        for (final page in pages) {
          expect((await page.readBytes()).take(4), pngStart);
        }
      },
      timeout: patience,
    );

    test(
      'dispose during a scan ends it as cancelled and leaves no files',
      () async {
        start(scan: {'sheets': 50, 'pageDelayMs': 100});
        final job = await scanOn(scanner('a'), PaperSource.feeder);
        final seen = <Object>[];
        final firstPage = Completer<void>();
        final ended = job.pages.handleError(seen.add).forEach((page) {
          seen.add(page.index);
          if (!firstPage.isCompleted) firstPage.complete();
        });
        await firstPage.future;

        await paperIo.dispose();
        await ended;

        expect(seen.last, scanError(ScanErrorCategory.cancelled));
        // The folder of the session went with its pages and its lock file:
        // the program had let go of every file before dispose returned.
        expect(Directory(inTemp('scans')).listSync(), isEmpty);
      },
      timeout: patience,
    );
  });
}
