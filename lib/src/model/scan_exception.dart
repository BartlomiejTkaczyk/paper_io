/// Why a scan or another scanner operation failed.
///
/// How well the cause can be told apart depends on the driver. A cause the
/// driver does not name ends up as [unknown].
enum ScanErrorCategory {
  /// The feeder was empty before the first page.
  noPaper,

  paperJam,

  /// The scanner is off, disconnected or not found.
  deviceUnavailable,

  /// Another program is using the scanner.
  deviceBusy,

  coverOpen,

  /// The scanner is not ready yet.
  warmingUp,

  /// The connection to the scanner broke during the scan.
  communication,

  /// The scanner does not offer a requested setting. Reported before the
  /// scan starts.
  unsupportedSetting,

  /// The driver, or the helper program that runs it, crashed or stopped
  /// responding. The application itself keeps running.
  driverFailure,

  /// Out of memory or disk space.
  outOfResources,

  /// The application cancelled the scan.
  cancelled,

  /// Anything else. The message holds the driver's error code if there
  /// was one.
  unknown,
}

/// A failed scan or scanner operation.
class ScanException implements Exception {
  const ScanException(this.category, this.message);

  final ScanErrorCategory category;

  /// A description in English for logs and diagnostics. Not meant to be
  /// shown to the user; choose the text to show by [category].
  final String message;

  bool get isCancelled => category == ScanErrorCategory.cancelled;

  @override
  String toString() => 'ScanException(${category.name}): $message';
}
