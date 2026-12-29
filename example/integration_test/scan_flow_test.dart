import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io_example/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('keeps pages after a scan error and starts another scan', (
    tester,
  ) async {
    final directory = await Directory.systemTemp.createTemp('paper_io_test_');
    addTearDown(() => directory.delete(recursive: true));
    final scanner = _Scanner();
    await tester.pumpWidget(ExampleApp(paperIo: scanner));
    await tester.pumpAndSettle();
    expect(find.textContaining('No scanners found'), findsOneWidget);

    scanner.devices = [
      ScannerDevice(
        id: 'a',
        name: 'Office scanner',
        technology: ScannerTechnology.twain,
      ),
      ScannerDevice(
        id: 'b',
        name: 'Office scanner',
        technology: ScannerTechnology.wia,
      ),
    ];
    await tester.tap(find.text('Refresh scanners'));
    await tester.pumpAndSettle();
    await _selectScanner(tester, 'Office scanner (WIA)');
    await tester.tap(find.text('Scan'));
    await _waitUntil(tester, () => scanner.jobs.length == 1);
    expect(scanner.selected?.id, 'b');
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Scan'))
          .onPressed,
      isNull,
    );

    final first = await _makePage(directory, index: 0);
    final second = await _makePage(directory, index: 1);
    final firstJob = scanner.jobs.single;
    firstJob.controller.add(first);
    await _waitUntil(
      tester,
      () => find
          .byWidgetPredicate(
            (widget) => widget is RawImage && widget.image != null,
          )
          .evaluate()
          .isNotEmpty,
    );
    final preview =
        (tester.widget<Image>(find.byType(Image)).image as ResizeImage)
                .imageProvider
            as FileImage;
    expect(first.isAvailable, isFalse);
    expect(await preview.file.exists(), isTrue);

    firstJob.controller.add(second);
    firstJob.controller.addError(
      const ScanException(ScanErrorCategory.paperJam, 'Test jam'),
    );
    unawaited(firstJob.controller.close());
    await _waitUntil(
      tester,
      () => find.textContaining('Paper jam').evaluate().isNotEmpty,
    );
    expect(find.textContaining('2 pages available'), findsOneWidget);
    await tester.tap(find.text('Page 2'));
    await tester.pump();
    expect(find.textContaining('Page 2    '), findsOneWidget);

    await tester.tap(find.text('Scan'));
    await _waitUntil(tester, () => scanner.jobs.length == 2);
    expect(find.text('Page 2'), findsNothing);
    expect(await preview.file.exists(), isFalse);

    scanner.jobs.last.controller.add(await _makePage(directory, index: 0));
    unawaited(scanner.jobs.last.controller.close());
    await _waitUntil(
      tester,
      () => find.text('Scan complete. 1 page scanned.').evaluate().isNotEmpty,
    );
    expect(find.text('Page 1'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    final lastPreview =
        (tester.widget<Image>(find.byType(Image)).image as ResizeImage)
                .imageProvider
            as FileImage;
    scanner.devices = [scanner.devices.first];
    await tester.tap(find.text('Refresh scanners'));
    await tester.pumpAndSettle();
    expect(find.text('Select a scanner'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Scan'))
          .onPressed,
      isNull,
    );

    expect(
      await tester.binding.handleRequestAppExit(),
      ui.AppExitResponse.exit,
    );
    expect(await lastPreview.file.exists(), isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(scanner.disposeCount, 1);
  });

  testWidgets('cancels a scan and keeps the pages that came before', (
    tester,
  ) async {
    final directory = await Directory.systemTemp.createTemp('paper_io_test_');
    addTearDown(() => directory.delete(recursive: true));
    final scanner = _Scanner()
      ..devices = [
        ScannerDevice(
          id: 'a',
          name: 'Office scanner',
          technology: ScannerTechnology.wia,
        ),
      ];
    await tester.pumpWidget(ExampleApp(paperIo: scanner));
    await tester.pumpAndSettle();
    await _selectScanner(tester, 'Office scanner (WIA)');
    expect(find.text('Cancel'), findsNothing);

    await tester.tap(find.text('Scan'));
    await _waitUntil(tester, () => scanner.jobs.length == 1);
    final job = scanner.jobs.single;
    job.controller.add(await _makePage(directory, index: 0));
    await _waitUntil(tester, () => find.text('Page 1').evaluate().isNotEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pump();

    expect(job.cancelCount, 1);
    expect(find.text('Cancelling…'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Cancel'))
          .onPressed,
      isNull,
    );

    job.controller.addError(
      const ScanException(ScanErrorCategory.cancelled, 'Test cancel'),
    );
    unawaited(job.controller.close());
    await _waitUntil(
      tester,
      () => find
          .text('Scan cancelled. 1 page available below.')
          .evaluate()
          .isNotEmpty,
    );
    expect(find.text('Cancel'), findsNothing);
    expect(find.text('Page 1'), findsOneWidget);

    expect(
      await tester.binding.handleRequestAppExit(),
      ui.AppExitResponse.exit,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closes while the helper program starts to find scanners', (
    tester,
  ) async {
    final scanner = _Scanner();
    await tester.pumpWidget(ExampleApp(paperIo: scanner));
    await tester.pumpAndSettle();
    scanner.starting = true;
    // The search that starts with the window would do too, but an error it
    // does not handle is reported for whichever test ran first in this file.
    await tester.tap(find.text('Refresh scanners'));
    await tester.pump();
    expect(scanner.waiting, isTrue);
    expect(find.text('Finding scanners…'), findsOneWidget);

    expect(
      await tester.binding.handleRequestAppExit(),
      ui.AppExitResponse.exit,
    );
    await tester.pumpWidget(const SizedBox());
    expect(scanner.disposeCount, 1);
  });

  testWidgets('closes while the helper program starts to scan', (tester) async {
    final scanner = _Scanner()
      ..devices = [
        ScannerDevice(
          id: 'a',
          name: 'Office scanner',
          technology: ScannerTechnology.wia,
        ),
      ];
    await tester.pumpWidget(ExampleApp(paperIo: scanner));
    await tester.pumpAndSettle();
    await _selectScanner(tester, 'Office scanner (WIA)');
    scanner.starting = true;
    await tester.tap(find.text('Scan'));
    await _waitUntil(tester, () => scanner.waiting);

    expect(
      await tester.binding.handleRequestAppExit(),
      ui.AppExitResponse.exit,
    );
    await tester.pumpWidget(const SizedBox());
    expect(scanner.disposeCount, 1);
    expect(scanner.jobs, isEmpty);
  });
}

Future<void> _selectScanner(WidgetTester tester, String label) async {
  await tester.tap(find.byType(DropdownButton<ScannerDevice>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _waitUntil(WidgetTester tester, bool Function() condition) async {
  final timer = Stopwatch()..start();
  while (!condition() && timer.elapsed < const Duration(seconds: 25)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(condition(), isTrue, reason: 'Timed out waiting for the scan screen');
}

Future<ScannedPage> _makePage(Directory directory, {required int index}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(const Color(0xff245d69), BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(32, 32);
  final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  image.dispose();
  picture.dispose();
  final file = File(
    '${directory.path}${Platform.pathSeparator}page_$index.png',
  );
  await file.writeAsBytes(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
  return ScannedPage(
    index: index,
    width: 32,
    height: 32,
    dpiX: 300,
    dpiY: 300,
    colorMode: ColorMode.color,
    format: ImageFormat.png,
    path: file.path,
  );
}

class _Scanner extends Fake implements PaperIo {
  List<ScannerDevice> devices = [];
  ScannerDevice? selected;
  final jobs = <_Job>[];
  int disposeCount = 0;

  /// Whether the helper program is still starting. Whatever needs it then
  /// waits, and fails like a [PaperIo] does once [dispose] ends the start.
  bool starting = false;

  /// Fails when [dispose] ends the start. Set while a call waits for it.
  Completer<void>? _start;

  /// Whether a call waits for the helper program to start.
  bool get waiting => _start != null;

  Future<void> _started() async {
    if (!starting) return;
    // Made here and not by the test: an error only reaches code that runs in
    // the same error zone as the one that made the future.
    final start = _start ??= Completer<void>();
    await start.future;
  }

  @override
  Future<List<ScannerDevice>> listDevices() async {
    await _started();
    return devices;
  }

  @override
  Future<ScannerCapabilities> getCapabilities(ScannerDevice device) async {
    await _started();
    return ScannerCapabilities(paperSources: {PaperSource.feeder});
  }

  @override
  Future<ScanJob> scan(
    ScannerDevice device, {
    required ScanSettings settings,
    required ScanOutput output,
  }) async {
    selected = device;
    final job = _Job();
    jobs.add(job);
    return job;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
    _start?.completeError(StateError('This PaperIo was disposed.'));
  }
}

class _Job extends Fake implements ScanJob {
  final controller = StreamController<ScannedPage>();
  int cancelCount = 0;

  @override
  Stream<ScannedPage> get pages => controller.stream;

  @override
  Future<void> cancel() async {
    cancelCount++;
  }
}
