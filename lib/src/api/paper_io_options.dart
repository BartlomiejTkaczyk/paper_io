/// How `PaperIo` runs its helper program.
///
/// Every field has a default that suits an installed application.
class PaperIoOptions {
  const PaperIoOptions({
    this.logFile,
    this.pageLifetime = const Duration(hours: 24),
    this.idleTimeout = const Duration(minutes: 5),
    this.hostExecutable,
    this.hostArguments = const [],
  });

  /// The file the helper program writes its log to; null for no log.
  /// The log is what to ask a user for when their scanner misbehaves.
  final String? logFile;

  /// How long a scanned page waits for the application to take it,
  /// counted from the end of its scan. The plugin looks once an hour and
  /// deletes the pages that are older; taking such a page then throws a
  /// [StateError].
  ///
  /// More than zero. Shorten it to free the disk sooner when the
  /// application handles its pages straight away.
  final Duration pageLifetime;

  /// How long the helper program stays running with nothing to do, so that
  /// the next scan starts quickly. [Duration.zero] keeps it running until
  /// `PaperIo.dispose`.
  final Duration idleTimeout;

  /// The path of `paper_io_host.exe`; null to look for it in the
  /// `paper_io_host` folder next to the application's own exe file.
  final String? hostExecutable;

  /// Extra command-line arguments for the helper program. Tests use
  /// `--engine=virtual` to scan without a scanner.
  final List<String> hostArguments;
}
