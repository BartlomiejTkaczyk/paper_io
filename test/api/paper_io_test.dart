import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io/src/protocol/messages.dart';

import '../client/fake_host_process.dart';
import '../matchers.dart';

/// Runs `PaperIo` on a stand-in for the helper program. The scan folder is
/// a real one, under a temporary root, and the test writes the page files
/// the program would write.
void main() {
  late Directory root;
  late FakeHostLauncher launcher;
  late PaperIo paperIo;

  /// Every instance a test made, for [tearDown] to dispose.
  final created = <PaperIo>[];

  /// Replaces [paperIo]; for a test that needs other options.
  void create({
    PaperIoOptions? options,
    String? scanRoot,
    Duration cleanupInterval = const Duration(hours: 1),
  }) {
    paperIo = PaperIo.forTesting(
      options: options,
      launch: launcher.launch,
      scanRoot: scanRoot ?? root.path,
      cleanupInterval: cleanupInterval,
    );
    created.add(paperIo);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('paper_io_api_test');
    launcher = FakeHostLauncher(withScanner);
    create();
  });

  tearDown(() async {
    // Also an instance that was replaced: each one cleans the scan folder
    // in the background, and only its dispose waits for that.
    for (final instance in created) {
      await instance.dispose();
    }
    created.clear();
    await root.delete(recursive: true);
  });

  String join(String folder, String name) =>
      '$folder${Platform.pathSeparator}$name';

  Future<ScanJob> scan() =>
      paperIo.scan(device, settings: settings, format: format);

  /// What the plugin asked for when it started the scan that was started
  /// last.
  StartScanParams asked() =>
      launcher.last.requestsFor(Method.startScan).last.params
          as StartScanParams;

  /// The helper program reports the file at [path] as a page.
  void reportPage(int index, String path, {int scanId = 1}) =>
      launcher.last.emit(pageEvent(index, path, scanId: scanId));

  /// The helper program writes a page to the scan folder and reports it.
  /// Returns the path of its file, which holds the one byte [index].
  String writePage(int index, {int scanId = 1}) {
    final path = join(asked().output.directory, 'page-$index.png');
    File(path).writeAsBytesSync([index]);
    reportPage(index, path, scanId: scanId);
    return path;
  }

  void finish({required int pageCount, int scanId = 1}) =>
      launcher.last.emit(FinishedEvent(scanId: scanId, pageCount: pageCount));

  void breakOff(
    ScanErrorCategory category,
    String message, {
    required int pageCount,
  }) => launcher.last.emit(
    ErrorEvent(
      scanId: 1,
      category: category,
      message: message,
      pageCount: pageCount,
    ),
  );

  /// What [job] reported until its stream closed: the index of each page
  /// and each error, in order.
  Future<List<Object>> reported(ScanJob job) {
    final seen = <Object>[];
    final done = Completer<List<Object>>();
    job.pages.listen(
      (page) => seen.add(page.index),
      onError: seen.add,
      onDone: () => done.complete(seen),
    );
    return done.future;
  }

  /// Waits, for a few seconds at most, until [condition] holds.
  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 500 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// A scan nobody listens to has no end to wait for. That it has ended
  /// shows in the plugin taking another call.
  Future<void> untilNoScanRuns() async {
    for (var i = 0; i < 500; i++) {
      try {
        await paperIo.listDevices();
        return;
      } on StateError {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
    fail('The scan did not end.');
  }

  const cancelled = ScanErrorCategory.cancelled;
  const driverFailure = ScanErrorCategory.driverFailure;

  test('starts nothing until it is used', () {
    expect(launcher.started, isEmpty);
    expect(root.listSync(), isEmpty);
  });

  test('lists the scanners', () async {
    expect(await paperIo.listDevices(), [device]);
  });

  test('asks a scanner what it can do', () async {
    final answer = await paperIo.getScannerInfo(device);

    final request = launcher.last.requestsFor(Method.getCapabilities).single;
    expect((request.params as GetCapabilitiesParams).deviceId, 'twain:A');
    expect(answer, capabilities);
  });

  test('tells the helper program the log file and the idle time', () async {
    create(
      options: PaperIoOptions(
        logFile: r'C:\logs\host.log',
        idleTimeout: const Duration(seconds: 90),
      ),
    );

    await paperIo.listDevices();

    final hello = launcher.last.requestsFor(Method.hello).single;
    final params = hello.params as HelloParams;
    expect(params.logFile, r'C:\logs\host.log');
    expect(params.idleTimeoutSeconds, 90);
  });

  test('reports the failure of the helper program', () async {
    launcher.prepare = (host) => host.on(Method.listDevices, (request) {
      host.refuse(request, 'deviceUnavailable', 'The scanner is off.');
    });

    await expectLater(
      paperIo.listDevices(),
      throwsA(scanError(ScanErrorCategory.deviceUnavailable, 'is off')),
    );
  });

  group('a scan', () {
    test('asks for files in a folder of its own under the root', () async {
      await scan();

      final params = asked();
      final folder = Directory(params.output.directory);
      expect(params.deviceId, 'twain:A');
      expect(params.useDriverUi, isFalse);
      expect(params.settings, settings);
      expect(params.output.format, format);
      // The folder of the scan, in the folder of this instance.
      expect(folder.parent.parent.path, root.path);
      expect(folder.existsSync(), isTrue);
    });

    test('has a folder of its own, next to that of the scan before', () async {
      final first = await scan();
      final firstFolder = Directory(asked().output.directory);
      finish(pageCount: 0);
      await first.collect();

      await scan();
      final secondFolder = Directory(asked().output.directory);

      expect(secondFolder.path, isNot(firstFolder.path));
      expect(secondFolder.parent.path, firstFolder.parent.path);
    });

    test('with the driver window sends no settings', () async {
      await paperIo.scanWithDriverUi(
        device,
        format: format,
        parentWindow: 0x1F0A2C,
      );

      final params = asked();
      expect(params.useDriverUi, isTrue);
      expect(params.settings, isNull);
      expect(params.parentWindow, 0x1F0A2C);
    });

    test('reports each page while the scanner works', () async {
      final job = await scan();
      final pages = StreamIterator(job.pages);

      writePage(0);
      expect(await pages.moveNext(), isTrue);
      expect(pages.current.index, 0);

      writePage(1);
      expect(await pages.moveNext(), isTrue);
      expect(pages.current.index, 1);

      finish(pageCount: 2);
      expect(await pages.moveNext(), isFalse);
    });

    test('describes a page as the helper program did', () async {
      final job = await scan();
      final path = writePage(0);
      finish(pageCount: 1);

      final page = (await job.collect()).pages.single;

      expect(page.index, 0);
      expect(page.width, 2480);
      expect(page.height, 3508);
      expect(page.dpiX, 300);
      expect(page.dpiY, 300);
      expect(page.colorMode, ColorMode.grayscale);
      expect(page.format, format);
      expect(await page.readBytes(), [0]);
      expect(File(path).existsSync(), isFalse);
    });

    test('gives its pages the format that was asked for', () async {
      final jpeg = ImageFormat.jpeg(quality: 85);
      final job = await paperIo.scan(device, settings: settings, format: jpeg);
      writePage(0);
      finish(pageCount: 1);

      expect(asked().output.format, jpeg);
      expect((await job.collect()).pages.single.format, jpeg);
    });

    test('collect returns all the pages once the scan is done', () async {
      final job = await scan();
      writePage(0);
      writePage(1);
      writePage(2);
      finish(pageCount: 3);

      final result = await job.collect();

      expect(result.pages.map((page) => page.index), [0, 1, 2]);
      expect(result.error, isNull);
      expect(result.isComplete, isTrue);
      expect(() => result.pages.clear(), throwsUnsupportedError);
    });

    test('ScanResult keeps an unmodifiable copy of pages', () {
      final page = ScannedPage(
        index: 0,
        width: 1,
        height: 1,
        dpiX: 300,
        dpiY: 300,
        colorMode: ColorMode.color,
        format: ImageFormat.png,
        path: join(root.path, 'page-0.png'),
      );
      final source = [page];
      final result = ScanResult(pages: source);

      source.clear();

      expect(result.pages, [page]);
      expect(() => result.pages.clear(), throwsUnsupportedError);
    });

    test('pages reports the error after the pages before it', () async {
      final job = await scan();
      writePage(0);
      breakOff(ScanErrorCategory.paperJam, 'Paper jam.', pageCount: 1);

      expect(await reported(job), [
        0,
        scanError(ScanErrorCategory.paperJam, 'Paper jam.'),
      ]);
    });

    test('collect holds the error next to the pages before it', () async {
      final job = await scan();
      writePage(0);
      breakOff(ScanErrorCategory.paperJam, 'Paper jam.', pageCount: 1);

      final result = await job.collect();

      expect(result.pages.map((page) => page.index), [0]);
      expect(result.error, scanError(ScanErrorCategory.paperJam));
      expect(result.isComplete, isFalse);
      expect(result.pages.single.isAvailable, isTrue);
    });

    test('collect is refused once the pages have a listener', () async {
      final job = await scan();
      final seen = reported(job);

      expect(job.collect(), throwsStateError);

      finish(pageCount: 0);
      await seen;
    });

    test('keeps its pages until somebody listens', () async {
      final job = await scan();
      writePage(0);
      writePage(1);
      finish(pageCount: 2);
      await untilNoScanRuns();

      expect(await reported(job), [0, 1]);
    });

    test('is cancelled through the helper program', () async {
      final job = await scan();
      final host = launcher.last;
      host.on(Method.cancelScan, (request) {
        host.reply(request);
        breakOff(cancelled, 'The scan was cancelled.', pageCount: 1);
      });
      writePage(0);

      await job.cancel();
      final result = await job.collect();

      final request = host.requestsFor(Method.cancelScan).single;
      expect((request.params as CancelScanParams).scanId, 1);
      expect(result.pages.map((page) => page.index), [0]);
      expect(result.error, scanError(cancelled));
    });

    test('keeps the other calls out while it runs', () async {
      final job = await scan();

      expect(paperIo.listDevices(), throwsStateError);
      expect(paperIo.getScannerInfo(device), throwsStateError);
      expect(scan(), throwsStateError);
      expect(
        paperIo.scanWithDriverUi(device, format: format),
        throwsStateError,
      );

      finish(pageCount: 0);
      await job.collect();
      expect(await paperIo.listDevices(), [device]);
      expect(launcher.last.requestsFor(Method.listDevices), hasLength(1));
      expect(launcher.last.requestsFor(Method.startScan), hasLength(1));
    });

    test('keeps them out already before it is accepted', () async {
      launcher.prepare = (host) {
        withScanner(host);
        host.leaveUnanswered(Method.startScan);
      };
      final starting = scan();

      expect(paperIo.listDevices(), throwsStateError);
      expect(scan(), throwsStateError);

      await until(
        () =>
            launcher.started.isNotEmpty &&
            launcher.last.requestsFor(Method.startScan).isNotEmpty,
      );
      final host = launcher.last;
      host.reply(
        host.requestsFor(Method.startScan).single,
        const StartScanResult(scanId: 1),
      );
      finish(pageCount: 0);
      await (await starting).collect();
      expect(await paperIo.listDevices(), [device]);
    });

    test('lets the next one start when it was not accepted', () async {
      launcher.prepare = (host) {
        withScanner(host);
        host.on(Method.startScan, (request) {
          host.refuse(request, 'deviceUnavailable', 'The scanner is off.');
          withScanner(host);
        });
      };

      await expectLater(
        scan(),
        throwsA(scanError(ScanErrorCategory.deviceUnavailable)),
      );

      final job = await scan();
      finish(pageCount: 0);
      expect((await job.collect()).isComplete, isTrue);
    });

    test('lets the next one start as soon as its error is reported', () async {
      final job = await scan();
      writePage(0);
      breakOff(ScanErrorCategory.paperJam, 'Paper jam.', pageCount: 1);

      // As an application does that tries again in its error handler.
      ScanJob? second;
      try {
        await for (final page in job.pages) {
          expect(page.index, 0);
        }
        fail('The scan reported no error.');
      } on ScanException catch (e) {
        expect(e.category, ScanErrorCategory.paperJam);
        second = await scan();
      }

      finish(pageCount: 0, scanId: 2);
      expect((await second.collect()).isComplete, isTrue);
    });

    test('lets the next one start when nobody listened to it', () async {
      await scan();
      writePage(0);
      finish(pageCount: 1);
      await untilNoScanRuns();

      final second = await scan();
      writePage(0, scanId: 2);
      finish(pageCount: 1, scanId: 2);

      expect(await reported(second), [0]);
    });

    test('whose page lies outside the scan folder is broken off', () async {
      final job = await scan();
      final host = launcher.last;
      final outside = File(join(root.path, 'outside.png'))
        ..writeAsBytesSync([1]);

      writePage(0);
      reportPage(1, outside.path);
      writePage(2);
      final result = await job.collect();

      expect(result.pages.map((page) => page.index), [0]);
      expect(result.error, scanError(driverFailure, 'outside the folder'));
      // Such a program is not asked to stop, which it might not do.
      expect(host.killed, isTrue);
      expect(host.requestsFor(Method.cancelScan), isEmpty);
      expect(outside.existsSync(), isTrue);

      // The next scan gets a new program.
      final next = await scan();
      writePage(0);
      finish(pageCount: 1);
      expect(await reported(next), [0]);
      expect(launcher.started, hasLength(2));
    });

    test('is not started when its folder cannot be made', () async {
      // A file sits where the root of the scan folders should be.
      final taken = File(join(root.path, 'taken'))..createSync();
      create(scanRoot: taken.path);

      await expectLater(
        scan(),
        throwsA(scanError(ScanErrorCategory.unknown, 'could not be made')),
      );
      expect(launcher.started, isEmpty);
    });
  });

  group('the pages left in the scan folder', () {
    const lifetime = Duration(hours: 1);
    const longAgo = Duration(hours: 2);
    const often = Duration(milliseconds: 20);

    /// Several rounds of the cleanup.
    Future<void> cleanupRuns() =>
        Future<void>.delayed(const Duration(milliseconds: 200));

    void age(String path) =>
        File(path).setLastModifiedSync(DateTime.now().subtract(longAgo));

    setUp(() {
      create(
        options: PaperIoOptions(pageLifetime: lifetime),
        cleanupInterval: often,
      );
    });

    test('stay while their scan runs, however old the files', () async {
      final job = await scan();
      final path = writePage(0);
      age(path);

      await cleanupRuns();
      expect(File(path).existsSync(), isTrue);

      finish(pageCount: 1);
      await job.collect();
    });

    test('have their lifetime counted from the end of the scan', () async {
      final job = await scan();
      final path = writePage(0);
      age(path);
      finish(pageCount: 1);
      final result = await job.collect();

      await cleanupRuns();

      expect(result.pages.single.isAvailable, isTrue);
    });

    test('are deleted once they are older than the lifetime', () async {
      // The lifetime counts from the end of the scan, so the test waits
      // for a short one to pass.
      create(
        options: PaperIoOptions(
          pageLifetime: const Duration(milliseconds: 300),
        ),
        cleanupInterval: often,
      );
      final job = await scan();
      final path = writePage(0);
      finish(pageCount: 1);
      final page = (await job.collect()).pages.single;

      await until(() => !File(path).existsSync());

      expect(page.isAvailable, isFalse);
      expect(page.readBytes(), throwsStateError);
    });

    test('of a run that crashed are deleted when the plugin starts', () async {
      // What such a run leaves: its folder and a lock file nobody holds.
      final lock = File(join(root.path, 'aaaaaaaa.lock'))..createSync();
      final left = Directory(join(root.path, 'aaaaaaaa'))..createSync();
      File(join(left.path, 'page-0001.png')).writeAsBytesSync([1]);

      create();
      await until(() => !lock.existsSync());

      expect(left.existsSync(), isFalse);
      expect(launcher.started, isEmpty);
    });
  });

  group('dispose', () {
    test('ends the helper program and deletes the pages not taken', () async {
      final job = await scan();
      writePage(0);
      writePage(1);
      finish(pageCount: 2);
      final pages = (await job.collect()).pages;
      final host = launcher.last;

      await paperIo.dispose();

      expect(host.requestsFor(Method.shutdown), hasLength(1));
      expect(host.hasExited, isTrue);
      expect(pages.map((page) => page.isAvailable), [false, false]);
      expect(root.listSync(), isEmpty);
    });

    test('ends a running scan as cancelled', () async {
      final job = await scan();
      writePage(0);
      final result = job.collect();

      await paperIo.dispose();

      expect((await result).error, scanError(cancelled));
      expect(root.listSync(), isEmpty);
    });

    test('waits for a cleanup that still reads the scan folder', () async {
      final release = Completer<void>();
      // The folders are the real ones, except that the content of the root
      // is read only once the test allows it.
      Directory held(String path) {
        final real = Zone.root.run(() => Directory(path));
        return path == root.path ? _HeldDirectory(real, release.future) : real;
      }

      await IOOverrides.runZoned(() async {
        // The cleanup of a new instance starts by reading the root.
        create();
        var disposed = false;
        final disposing = paperIo.dispose().then((_) => disposed = true);
        try {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(disposed, isFalse);
        } finally {
          release.complete();
        }

        await disposing;
        expect(root.listSync(), isEmpty);
      }, createDirectory: held);
    });

    test('leaves nothing to call', () async {
      await paperIo.dispose();

      expect(paperIo.listDevices(), throwsStateError);
      expect(paperIo.getScannerInfo(device), throwsStateError);
      expect(scan(), throwsStateError);
      expect(
        paperIo.scanWithDriverUi(device, format: format),
        throwsStateError,
      );
    });

    test('of an instance that was never used starts nothing', () async {
      await paperIo.dispose();
      await paperIo.dispose();

      expect(launcher.started, isEmpty);
      expect(root.listSync(), isEmpty);
    });
  });
}

/// A folder whose content is read only once [_release] has completed.
/// Nothing else is asked of it in the test that uses it.
final class _HeldDirectory implements Directory {
  _HeldDirectory(this._real, this._release);

  final Directory _real;
  final Future<void> _release;

  @override
  String get path => _real.path;

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    await _release;
    yield* _real.list(recursive: recursive, followLinks: followLinks);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
