import 'dart:io';

import 'package:flutter/material.dart';
import 'package:paper_io/paper_io.dart';

void main() {
  runApp(const ExampleApp());
}

/// Takes [wanted] if the scanner offers it or did not say what it offers;
/// otherwise the first value it does offer.
T choose<T>(Iterable<T>? offered, T wanted) =>
    offered == null || offered.isEmpty || offered.contains(wanted)
    ? wanted
    : offered.first;

/// Scans a batch from the feeder and handles each page as it arrives.
///
/// This is the main use of the plugin: many two-sided sheets, with the
/// application working on the pages while the scanner is still running.
Future<void> scanBatch(PaperIo paperIo, void Function(String) log) async {
  final devices = await paperIo.listDevices();
  if (devices.isEmpty) {
    log('No scanner found.');
    return;
  }
  final device = devices.first;
  log('Using ${device.name} (${device.technology.name}).');

  // Ask the scanner what it can do and choose settings it offers.
  // A null answer means the scanner did not say, so the value is just tried.
  final capabilities = await paperIo.getCapabilities(device);
  // Both sides from the feeder if the scanner can, then one side, and the
  // glass for a scanner that has no feeder.
  final sources = capabilities.paperSources;
  final PaperSource source;
  if (sources == null || sources.contains(PaperSource.duplex)) {
    source = PaperSource.duplex;
  } else if (sources.contains(PaperSource.feeder)) {
    source = PaperSource.feeder;
  } else {
    source = PaperSource.flatbed;
  }
  final offered = capabilities.capabilitiesFor(source);
  final resolutions = offered?.resolutions;
  final settings = ScanSettings(
    paperSource: source,
    resolution: resolutions == null || resolutions.contains(300) ? 300 : 200,
    colorMode: choose(offered?.colorModes, ColorMode.grayscale),
    pageSize: PageSize.a4,
    // 200 or 300 may still be missing; then take what is nearest.
    unsupportedResolution: UnsupportedResolutionPolicy.nearest,
  );

  final job = await paperIo.scan(
    device,
    settings: settings,
    output: ScanOutput(format: ImageFormat.png),
  );

  try {
    await for (final page in job.pages) {
      // The image is a file of the plugin's. It is reached inside this
      // function and deleted when the function is done; to keep the scan,
      // copy or move the file here.
      final size = await page.withFile((path) => File(path).length());
      log(
        'Page ${page.index + 1}: $size bytes, '
        '${page.dpiX.round()} dpi, ${page.colorMode.name}',
      );
    }
    log('Scan finished.');
  } on ScanException catch (e) {
    // Pages received before the error stay valid.
    log(switch (e.category) {
      ScanErrorCategory.noPaper => 'The feeder is empty.',
      ScanErrorCategory.paperJam => 'Paper is jammed.',
      ScanErrorCategory.cancelled => 'Scan cancelled.',
      ScanErrorCategory.driverFailure => 'The scanner driver crashed.',
      _ => 'Scan failed: ${e.message}',
    });
  }
}

/// Scans one sheet from the glass and takes the result in one piece.
Future<void> scanSheet(
  PaperIo paperIo,
  ScannerDevice device,
  void Function(String) log,
) async {
  final job = await paperIo.scan(
    device,
    settings: ScanSettings(
      paperSource: PaperSource.flatbed,
      resolution: 300,
      colorMode: ColorMode.color,
      pageSize: PageSize.a4,
    ),
    output: ScanOutput(format: ImageFormat.jpeg, jpegQuality: 85),
  );

  // To stop a running scan: await job.cancel();
  final result = await job.collect();
  for (final page in result.pages) {
    // Takes the encoded image into memory; its file is deleted.
    final bytes = await page.readBytes();
    log('Page ${page.index + 1}: ${bytes.length} bytes');
  }
  if (!result.isComplete) log('Stopped early: ${result.error}');
}

/// Stores settings as a named profile and reads them back.
ScanSettings roundTripProfile(ScanSettings settings) {
  final Map<String, Object?> stored = settings.toJson();
  return ScanSettings.fromJson(stored);
}

/// Remembers the chosen scanner for the next run of the application.
///
/// The stored scanner can be used straight away, without listing the
/// scanners first. If it is gone, the call fails with
/// [ScanErrorCategory.deviceUnavailable].
ScannerDevice roundTripDevice(ScannerDevice device) {
  final Map<String, Object?> stored = device.toJson();
  return ScannerDevice.fromJson(stored);
}

class ExampleApp extends StatefulWidget {
  const ExampleApp({super.key});

  @override
  State<ExampleApp> createState() => _ExampleAppState();
}

class _ExampleAppState extends State<ExampleApp> {
  final PaperIo _paperIo = PaperIo();
  final List<String> _log = [];
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      await scanBatch(_paperIo, _add);
    } on ScanException catch (e) {
      _add('Failed: $e');
    } on UnimplementedError {
      _add('The plugin cannot scan yet.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _add(String line) {
    if (mounted) setState(() => _log.add(line));
  }

  @override
  void dispose() {
    _paperIo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('paper_io example')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [for (final line in _log) Text(line)],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _busy ? null : _run,
          label: const Text('Scan'),
        ),
      ),
    );
  }
}
