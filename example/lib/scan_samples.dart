import 'package:paper_io/paper_io.dart';

/// Chooses a scan method and the settings for a scan in [colorMode] that
/// shows no driver window.
ScanSettings settingsForScanner(ScannerInfo info, ColorMode colorMode) {
  final methods = info.methods;
  if (methods != null && methods.isEmpty) {
    throw const ScanException(
      ScanErrorCategory.unsupportedSetting,
      'The scanner reported no scan methods.',
    );
  }

  // Prefer duplex, then a one-sided feeder, then the flatbed. An unknown
  // list means the driver did not report which methods are available.
  final method = methods == null || methods.contains(ScanMethod.duplex)
      ? ScanMethod.duplex
      : methods.contains(ScanMethod.feeder)
      ? ScanMethod.feeder
      : ScanMethod.flatbed;
  return ScanSettings(
    method: method,
    resolution: 300,
    colorMode: colorMode,
    pageSize: PageSize.a4,
    unsupportedResolution: UnsupportedResolutionPolicy.nearest,
    oversizedPage: OversizedPagePolicy.clip,
  );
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
      method: ScanMethod.flatbed,
      resolution: 300,
      colorMode: ColorMode.color,
      pageSize: PageSize.a4,
    ),
    format: ImageFormat.jpeg(quality: 85),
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
