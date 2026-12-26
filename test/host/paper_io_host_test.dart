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

  late Directory temp;
  late PaperIo paperIo;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('paper_io_api_host_test');
    // Only the scan folder is moved, into the folder of the test. The
    // helper program is found and started as in an application.
    paperIo = PaperIo.forTesting(
      options: PaperIoOptions(
        hostExecutable: RealHost.exePath,
        hostArguments: const ['--engine=virtual'],
      ),
      scanRoot: temp.path,
    );
  });

  tearDown(() async {
    await paperIo.dispose();
    temp.deleteSync(recursive: true);
  });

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

    /// The scanner with [id], as an application holds one it has stored.
    ScannerDevice scanner(String id) =>
        ScannerDevice(id: id, name: id, technology: ScannerTechnology.twain);

    Future<ScanJob> scanOn(ScannerDevice device, PaperSource source) =>
        paperIo.scan(
          device,
          settings: ScanSettings(
            paperSource: source,
            resolution: 100,
            colorMode: ColorMode.color,
            pageSize: PageSize(210, 297),
          ),
          output: ScanOutput(format: ImageFormat.png),
        );

    test('scans on a virtual scanner', () async {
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
        final bytes = await page.readBytes();
        // Every PNG file starts with these bytes.
        expect(bytes.take(4), [0x89, 0x50, 0x4E, 0x47]);
        expect(page.isAvailable, isFalse);
      }
    }, timeout: patience);

    test('scans again straight from the error of a scan', () async {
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
  });
}
