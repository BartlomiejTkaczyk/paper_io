import 'dart:io';

/// The folder of the helper program in a built application, next to the
/// application's exe file.
const String hostFolderName = 'paper_io_host';

const String hostFileName = 'paper_io_host.exe';

/// The absolute path of the helper program.
///
/// [override] is used when the application named a path of its own.
/// Otherwise the program is expected in the folder [hostFolderName] next
/// to [applicationExecutable], which is the exe file of this process unless
/// a test says otherwise.
///
/// This only names the place. Whether the program is there shows when it is
/// started.
String locateHost({String? override, String? applicationExecutable}) {
  if (override != null) return File(override).absolute.path;
  final application = File(
    applicationExecutable ?? Platform.resolvedExecutable,
  );
  return [
    application.absolute.parent.path,
    hostFolderName,
    hostFileName,
  ].join(Platform.pathSeparator);
}
