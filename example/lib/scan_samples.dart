import 'package:paper_io/paper_io.dart';

/// Chooses a source and settings for an unattended scan.
ScanSettings settingsForScanner(ScannerCapabilities capabilities) {
  final sources = capabilities.paperSources;
  if (sources != null && sources.isEmpty) {
    throw const ScanException(
      ScanErrorCategory.unsupportedSetting,
      'The scanner reported no paper sources.',
    );
  }

  // Prefer duplex, then a one-sided feeder, then the flatbed. An unknown
  // source list means the driver did not report which sources are available.
  final source = sources == null || sources.contains(PaperSource.duplex)
      ? PaperSource.duplex
      : sources.contains(PaperSource.feeder)
      ? PaperSource.feeder
      : PaperSource.flatbed;
  final offered = capabilities.capabilitiesFor(source);
  return ScanSettings(
    paperSource: source,
    resolution: 300,
    colorMode: _choose(offered?.colorModes, ColorMode.grayscale),
    pageSize: PageSize.a4,
    unsupportedResolution: UnsupportedResolutionPolicy.nearest,
    oversizedPage: OversizedPagePolicy.clip,
  );
}

T _choose<T>(Iterable<T>? offered, T wanted) =>
    offered == null || offered.isEmpty || offered.contains(wanted)
    ? wanted
    : offered.first;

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

  final result = await job.collect();
  for (final page in result.pages) {
    final bytes = await page.readBytes();
    log('Page ${page.index + 1}: ${bytes.length} bytes');
  }
  if (!result.isComplete) log('Stopped early: ${result.error}');
}

/// Stores settings as a named profile and reads them back.
ScanSettings roundTripProfile(ScanSettings settings) =>
    ScanSettings.fromJson(settings.toJson());

/// Remembers the chosen scanner for the next run of the application.
ScannerDevice roundTripDevice(ScannerDevice device) =>
    ScannerDevice.fromJson(device.toJson());
