import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

import '../matchers.dart';
import 'real_host.dart';

/// Runs the whole plugin, from `PaperIo` down, on the built
/// `paper_io_host.exe` with its virtual scanners.
///
/// The helper program has to be built first; the tests are skipped without
/// it.
void main() {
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

  group('PaperIo on paper_io_host.exe', skip: RealHost.notBuilt, () {
    setUpAll(RealHost.expectBuiltFromSources);

    /// The plugin on a helper program with virtual scanners.
    ///
    /// With [scan], the only scanner is `a`, which behaves during a scan as
    /// [scan] says (the fields are listed in `host/README.md`). Without it,
    /// the scanners are the built-in virtual ones.
    ///
    /// Only the scan folder is moved, into the folder of the test. The
    /// helper program is found and started as in an application.
    void start({Map<String, Object?>? scan}) {
      paperIo = PaperIo.forTesting(
        options: PaperIoOptions(
          hostExecutable: RealHost.exePath,
          hostArguments: [
            '--engine=virtual',
            if (scan != null) RealHost.scenarioArgument(scan, temp),
          ],
        ),
        scanRoot: inTemp('scans'),
      );
    }

    Future<ScanJob> scanOn(
      ScannerDevice device,
      ScanMethod method, {
      int resolution = 100,
    }) => paperIo.scan(
      device,
      settings: ScanSettings(
        method: method,
        resolution: resolution,
        colorMode: ColorMode.color,
        pageSize: PageSize(210, 297),
      ),
      format: ImageFormat.png,
    );

    test('scans on a virtual scanner', () async {
      start();
      final devices = await paperIo.listDevices();
      final device = devices.firstWhere(
        (device) => device.id == 'virtual-duplex',
      );
      final info = await paperIo.getScannerInfo(device);

      final job = await scanOn(device, ScanMethod.duplex);
      final result = await job.collect();

      expect(info.methods, isNotEmpty);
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
      final job = await scanOn(scanner('virtual-paper-jam'), ScanMethod.feeder);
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
        second = await scanOn(scanner('virtual-duplex'), ScanMethod.duplex);
      }
      final result = await second.collect();

      expect(seen, [0, 1]);
      expect(result.error, isNull);
      expect(result.pages, hasLength(6));
    }, timeout: patience);

    test('cancels a scan, keeps its pages and scans again', () async {
      start(scan: {'sheets': 50, 'pageDelayMs': 100});
      final job = await scanOn(scanner('a'), ScanMethod.feeder);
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
      final next = await scanOn(scanner('a'), ScanMethod.flatbed);
      final result = await next.collect();

      expect(result.error, isNull);
      expect(result.pages, hasLength(1));
    }, timeout: patience);

    test('reports an empty feeder', () async {
      start();

      final job = await scanOn(
        scanner('virtual-empty-feeder'),
        ScanMethod.feeder,
      );
      final result = await job.collect();

      expect(result.pages, isEmpty);
      expect(result.error, scanError(ScanErrorCategory.noPaper));
    }, timeout: patience);

    test('reports a scanner that is not there', () async {
      start();
      final gone = scanner('no such scanner');

      await expectLater(
        paperIo.getScannerInfo(gone),
        throwsA(scanError(ScanErrorCategory.deviceUnavailable)),
      );

      // A scan of it is accepted and then ends with the same error.
      final job = await scanOn(gone, ScanMethod.flatbed);
      final result = await job.collect();

      expect(result.pages, isEmpty);
      expect(result.error, scanError(ScanErrorCategory.deviceUnavailable));
    }, timeout: patience);

    test('refuses a setting the scanner does not offer', () async {
      start();

      // The scanner offers 100, 150, 200, 300 and 600 DPI.
      final job = await scanOn(
        scanner('virtual-duplex'),
        ScanMethod.flatbed,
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
        final job = await scanOn(scanner('a'), ScanMethod.feeder);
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
          second = await scanOn(scanner('a'), ScanMethod.flatbed);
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
        final job = await scanOn(scanner('a'), ScanMethod.feeder);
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
