# paper_io

[![Tests](https://github.com/BartlomiejTkaczyk/paper_io/actions/workflows/tests.yml/badge.svg)](https://github.com/BartlomiejTkaczyk/paper_io/actions/workflows/tests.yml)

Document scanning for Flutter on Windows, through TWAIN and WIA drivers.

Scanner drivers are third-party native code, and some of them crash. When a
plugin loads a driver into the application, the application goes down with it,
and no `try`/`catch` in Dart can stop that. `paper_io` runs the drivers in a
separate process. A driver that crashes or hangs becomes an ordinary
`ScanException`, and the next scan starts with a fresh process.

## Features

- **TWAIN and WIA behind one API**, with 32-bit and 64-bit TWAIN drivers.
- **Batch scanning from the feeder**, one-sided or two-sided, and single
  sheets from the glass.
- **Pages as they arrive**, while the scanner is still working, or all
  together after the scan.
- **Scanner capabilities**: resolutions, colour modes and the largest scan
  area for each way of feeding the paper.
- **Errors by cause**: no paper, paper jam, open cover, scanner busy and more.
- **PNG, JPEG, TIFF or BMP** output.
- **No leftover files**: the plugin deletes its scans, also after a crash.

## Example

```dart
import 'dart:io';

import 'package:paper_io/paper_io.dart';

Future<void> scanBatch(PaperIo paperIo, Directory target) async {
  final devices = await paperIo.listDevices();
  if (devices.isEmpty) return;

  final job = await paperIo.scan(
    devices.first,
    settings: ScanSettings(
      method: ScanMethod.duplex,
      resolution: 300,
      colorMode: ColorMode.grayscale,
      pageSize: PageSize.a4,
    ),
    format: ImageFormat.png,
  );

  try {
    await for (final page in job.pages) {
      // The plugin deletes the file when this function is done.
      await page.withFile(
        (path) => File(path).copy('${target.path}/page_${page.index + 1}.png'),
      );
    }
  } on ScanException catch (e) {
    // The pages received before the error are still valid.
    print(switch (e.category) {
      ScanErrorCategory.noPaper => 'The feeder is empty.',
      ScanErrorCategory.driverFailure => 'The scanner driver crashed.',
      _ => 'Scan failed: ${e.message}',
    });
  }
}
```

Create one `PaperIo` for the whole application and call `dispose` when it is
no longer needed. The [example application](example/lib/main.dart) also reads
the capabilities of the scanner and stores settings as a profile.

## How it works

```mermaid
flowchart LR
    subgraph app [Flutter application]
        code[Your code] --> api[paper_io, Dart]
    end
    subgraph helper [paper_io_host.exe, C#]
        engine[Scan engine, NAPS2.Sdk]
    end
    api <-- "messages over stdin / stdout" --> engine
    engine --> driver[TWAIN or WIA driver]
    driver --> scanner[Scanner]
```

- The Dart side has no native code and uses no method channel. It starts the
  helper program at the first call and exchanges length-prefixed JSON messages
  with it.
- While it waits for an answer or a scan, it checks that the helper responds,
  and ends one that does not. A scan is never repeated automatically,
  because that could pull in more sheets.
- Images do not travel through the pipe. The helper writes each page to a file
  and sends its path, so a large batch does not fill the application's memory.
- Both sides are tested against the same set of
  [sample messages](protocol_fixtures).

## Requirements

- Windows 10 or 11, 64-bit.
- Flutter with Dart 3.13.4 or newer.
- .NET SDK 8 or newer on the computer that builds the application. The helper
  program is built together with it. Users of the application install nothing.

## Installation

```yaml
dependencies:
  paper_io:
    git:
      url: https://github.com/BartlomiejTkaczyk/paper_io.git
      ref: main # better: the hash of a commit
```

The helper program and its libraries add about 34 MB to the application, in
the folder `paper_io_host` next to its exe file.

## Trying it without a scanner

The helper program has virtual scanners, including one with an empty feeder
and one with a paper jam:

```dart
final paperIo = PaperIo(
  options: PaperIoOptions(hostArguments: ['--engine=virtual']),
);
```

The tests use them too, so they need no hardware. This runs the C# and the
Dart tests:

```
powershell -File tool/test.ps1
```

## Status

An early version. It has been tested with the virtual scanners and with the
sample driver of the TWAIN Working Group, **not yet with physical scanners**.
Printing, making PDF files and systems other than Windows are out of scope.

## Documentation

The design documents are in Polish: [goals](docs/goals.md),
[architecture](docs/architecture.md), [protocol](docs/protocol.md),
[TWAIN](docs/twain.md), [WIA](docs/wia.md),
[project structure](docs/project_structure.md) and the
[helper program](host/README.md).

## License

[PolyForm Noncommercial License 1.0.0](LICENSE). The helper program uses
[NAPS2.Sdk](https://www.naps2.com/sdk),
which is under the LGPL 2.1 or later, and other open-source libraries. Their
licenses are in
[THIRD_PARTY_NOTICES.txt](host/src/PaperIo.Host/THIRD_PARTY_NOTICES.txt). The
build puts this file into the `paper_io_host` folder of your application. Leave
it there and keep the libraries as separate files when you distribute the
application.
