import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io_example/main.dart';
import 'package:paper_io_example/scan_preview.dart';

/// The example on the real helper program, with the virtual scanners of
/// `virtual_scenario.json`. No scanner is needed.
///
/// The test takes the defines that `run.ps1` passes to the example, and is
/// skipped without them.
const _hostExecutable = String.fromEnvironment('PAPER_IO_HOST_EXECUTABLE');
const _virtualScenario = String.fromEnvironment('PAPER_IO_VIRTUAL_SCENARIO');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final missing = _hostExecutable.isEmpty || _virtualScenario.isEmpty
      ? 'Needs the helper program and the virtual scanners: pass the '
            'defines PAPER_IO_HOST_EXECUTABLE and PAPER_IO_VIRTUAL_SCENARIO, '
            'as example/run.ps1 does.'
      : null;

  group('the example with virtual scanners', skip: missing, () {
    testWidgets('lists them after the scanners of the computer', (
      tester,
    ) async {
      await _start(tester);

      await tester.tap(find.byType(DropdownButton<ScannerDevice>));
      await tester.pumpAndSettle();
      final labels = [
        for (final item in tester.widgetList<DropdownMenuItem<ScannerDevice>>(
          find.byType(DropdownMenuItem<ScannerDevice>),
        ))
          (item.child as Text).data!,
      ];
      // The open menu shows the items a second time.
      final listed = labels.sublist(0, labels.toSet().length);
      expect(listed.skip(listed.length - 6), [
        'Duplex scanner (virtual)',
        'Empty feeder (virtual)',
        'Jams on the third page (virtual)',
        'Slow feeder (virtual)',
        'Driver that crashes after one page (virtual)',
        'Hangs after the first page (virtual)',
      ]);
      expect(
        listed.take(listed.length - 6),
        everyElement(anyOf(endsWith('(TWAIN)'), endsWith('(WIA)'))),
      );
      await tester.tap(find.text('Duplex scanner (virtual)').last);
      await tester.pumpAndSettle();

      await _close(tester);
    });

    testWidgets('shows what each of them does', (tester) async {
      await _start(tester);

      await _scan(tester, 'Duplex scanner (virtual)');
      await _waitFor(tester, 'Scan complete. 6 pages scanned.');
      expect(find.text('Page 6'), findsOneWidget);

      await _scan(tester, 'Empty feeder (virtual)');
      await _waitFor(tester, 'The feeder is empty. Load paper and scan again.');
      expect(find.text('Page 1'), findsNothing);

      await _scan(tester, 'Jams on the third page (virtual)');
      await _waitFor(
        tester,
        'Paper jam. Clear the feeder and scan again. '
        '2 pages available below.',
      );
      expect(find.text('Page 2'), findsOneWidget);

      await _scan(tester, 'Slow feeder (virtual)');
      await _waitFor(tester, 'Scan complete. 4 pages scanned.');

      await _close(tester);
    });

    testWidgets('scans again after the driver crashed', (tester) async {
      await _start(tester);

      await _scan(tester, 'Driver that crashes after one page (virtual)');
      await _waitFor(
        tester,
        'The scanner driver stopped responding. Try again. '
        '1 page available below.',
      );

      // The crash took the helper program down; this starts a new one.
      await _scan(tester, 'Duplex scanner (virtual)');
      await _waitFor(tester, 'Scan complete. 6 pages scanned.');

      await _close(tester);
    });

    testWidgets('cancels a slow scan', (tester) async {
      await _start(tester);

      await _scan(tester, 'Slow feeder (virtual)');
      await _cancelAfterFirstPage(tester);
      await _waitFor(tester, 'Scan cancelled. 1 page available below.');
      expect(find.text('Cancel'), findsNothing);

      await _close(tester);
    });

    testWidgets('cancels a scan that hangs and scans again', (tester) async {
      await _start(tester);

      await _scan(tester, 'Hangs after the first page (virtual)');
      await _cancelAfterFirstPage(tester);
      await _waitFor(tester, 'Scan cancelled. 1 page available below.');

      // The driver ignored the request, so the helper program ended itself;
      // this starts a new one.
      await _scan(tester, 'Duplex scanner (virtual)');
      await _waitFor(tester, 'Scan complete. 6 pages scanned.');

      await _close(tester);
    });

    testWidgets('scans in the chosen color mode', (tester) async {
      await _start(tester);

      await _scan(tester, 'Duplex scanner (virtual)');
      await _waitFor(tester, 'Scan complete. 6 pages scanned.');
      expect(_colorModes(tester), {ColorMode.grayscale});

      for (final (label, mode) in [
        ('Color', ColorMode.color),
        ('Black and white', ColorMode.blackAndWhite),
      ]) {
        await _choose<ColorMode>(tester, label);
        await _scan(tester, 'Duplex scanner (virtual)');
        await _waitFor(tester, 'Scan complete. 6 pages scanned.');
        expect(_colorModes(tester), {mode});
      }

      await _close(tester);
    });
  });
}

/// Starts the example and waits for its list of scanners.
Future<void> _start(WidgetTester tester) async {
  await tester.pumpWidget(const ExampleApp());
  await _waitFor(tester, 'Choose a scanner to begin.');
}

/// Closes the example as closing its window does, which ends the helper
/// program.
Future<void> _close(WidgetTester tester) async {
  await tester.binding.handleRequestAppExit();
  await tester.pumpWidget(const SizedBox());
}

/// Chooses the scanner called [label] and starts a scan.
Future<void> _scan(WidgetTester tester, String label) async {
  await _choose<ScannerDevice>(tester, label);
  await tester.tap(find.text('Scan'));
  // The status of the scan before this one goes.
  await tester.pump();
}

/// Waits for the first page of the running scan, then asks to stop it.
Future<void> _cancelAfterFirstPage(WidgetTester tester) async {
  final timer = Stopwatch()..start();
  while (find.text('Page 1').evaluate().isEmpty &&
      timer.elapsed < const Duration(seconds: 60)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.tap(find.text('Cancel'));
}

Future<void> _choose<T>(WidgetTester tester, String label) async {
  await tester.tap(find.byType(DropdownButton<T>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// The color modes of the pages in the preview.
Set<ColorMode> _colorModes(WidgetTester tester) => {
  for (final page in tester.widget<ScanPreview>(find.byType(ScanPreview)).pages)
    page.page.colorMode,
};

/// Waits until the example shows [status].
Future<void> _waitFor(WidgetTester tester, String status) async {
  final timer = Stopwatch()..start();
  while (find.text(status).evaluate().isEmpty &&
      timer.elapsed < const Duration(seconds: 60)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(
    find.text(status),
    findsOneWidget,
    reason: 'The example shows: ${_texts(tester)}',
  );
}

List<String?> _texts(WidgetTester tester) => [
  for (final text in tester.widgetList<Text>(find.byType(Text))) text.data,
];
