# paper_io

[![Tests](https://github.com/BartlomiejTkaczyk/paper_io/actions/workflows/tests.yml/badge.svg)](https://github.com/BartlomiejTkaczyk/paper_io/actions/workflows/tests.yml)

**Scan documents in Flutter on Windows using TWAIN and WIA.**

`paper_io` runs scanner drivers outside the Flutter process. If a driver
crashes mid-scan, your app stays open, receives a `ScanException` and can
still use the pages it already received. Your app decides when to scan
again. An automatic retry could pull more sheets from the feeder.

The [crash recovery test](test/host/paper_io_host_test.dart#L193) stops the
C# helper after two pages, starts a new scan from the Dart error handler
and checks that previously delivered images are still readable.
[Run it without a scanner](#try-it-without-a-scanner).

## Features

- Discover WIA devices and both 32-bit and 64-bit TWAIN drivers.
- Check resolutions, colour modes and maximum scan area for each paper source.
- Scan from the flatbed or use the feeder for single-sided or duplex batches.
- Choose settings in Dart or open the scanner driver's own window.
- Stream pages as they arrive or collect the batch as PNG, JPEG, TIFF or BMP.
- Cancel a scan and handle errors such as an empty feeder or a paper jam.

## Try it without a scanner

From the repository root on [Windows](#requirements), start the example app.
After the scanners of the computer, its list has virtual ones.

```powershell
.\example\run.ps1
```

Choose **Duplex scanner (virtual)** and select **Scan**. The virtual scanner
feeds three double-sided sheets. The app shows the six pages as they arrive
and then displays **Scan complete. 6 pages scanned.**

![The Flutter example receiving six pages from a virtual duplex scanner](docs/virtual_scan.gif)

To test crash recovery, cancellation and paper jams, run the integration
tests from the repository root. They launch the C# helper with virtual scanners.

```powershell
dotnet build host/PaperIo.Host.sln
flutter test test/host/paper_io_host_test.dart --reporter expanded
```

## Requirements

- Windows 10 or 11 (x64) and Flutter set up for Windows desktop development.
- Dart 3.13.4 or newer in the 3.x series.
- .NET SDK 8 or newer to build the C# helper. At runtime the helper uses
  .NET Framework 4.6.2 or later.

## Installation

You can use `paper_io` for [noncommercial purposes](#license).

Add the Git dependency to your app's `pubspec.yaml` and run `flutter pub get`.

```yaml
dependencies:
  paper_io:
    git:
      url: https://github.com/BartlomiejTkaczyk/paper_io.git
      ref: main
```

For reproducible builds, replace `main` with a commit hash. The Windows build
bundles the helper and its libraries in the `paper_io_host` folder next to
your app's executable (about 34 MB).

## Save a duplex batch

This example assumes the first scanner supports duplex A4 at 300 dpi in
greyscale. Each batch gets its own folder under an existing output directory.

```dart
import 'dart:io';

import 'package:paper_io/paper_io.dart';

Future<void> scanBatch(PaperIo paperIo, Directory output) async {
  try {
    final devices = await paperIo.listDevices();
    if (devices.isEmpty) {
      print('No scanner found.');
      return;
    }

    final batch = await output.createTemp('batch_');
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

    await for (final page in job.pages) {
      final path = '${batch.path}/page_${page.index + 1}.png';
      await page.withFile((source) => File(source).copy(path));
      print('Saved $path');
    }
  } on ScanException catch (e) {
    print(switch (e.category) {
      ScanErrorCategory.noPaper => 'The feeder is empty.',
      ScanErrorCategory.paperJam => 'Clear the jam before scanning again.',
      ScanErrorCategory.driverFailure => 'The scanner driver failed.',
      _ => 'Scan failed: ${e.message}',
    });
  }
}
```

**Each page can be read once.** The plugin deletes the temporary file when
the `withFile` callback finishes. Returning `File.copy()` from the callback
keeps the original available until the copy completes.
Use `page.readBytes()` for in-memory processing or `page.discard()` to skip
a page.

Reuse one `PaperIo()` instance, run one scan at a time and call
`await paperIo.dispose()` when done. The [example app](example/lib/scan_samples.dart)
shows how to choose settings with `getScannerInfo()` and collect a whole
scan with `job.collect()`.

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

    style app fill:#EFF6FF,stroke:#60A5FA,color:#1E3A8A
    style code fill:#DBEAFE,stroke:#3B82F6,color:#1E3A8A
    style api fill:#1D4ED8,stroke:#1E40AF,color:#FFFFFF

    style helper fill:#F5F3FF,stroke:#A78BFA,color:#4C1D95
    style engine fill:#6D28D9,stroke:#5B21B6,color:#FFFFFF

    style driver fill:#FEF3C7,stroke:#D97706,color:#78350F
    style scanner fill:#D1FAE5,stroke:#059669,color:#064E3B
    linkStyle default stroke:#64748B,stroke-width:2px
```

- The Dart client starts the helper on demand and monitors it during
  operations. If the helper stops responding, the client terminates it.
- The two processes exchange length-prefixed JSON messages. Both test suites
  use the same [protocol fixtures](protocol_fixtures).
- The helper writes images to disk and sends their paths and metadata.
  This lets Dart process one page at a time even for large batches.
- On startup, the plugin cleans up temporary files left by crashed sessions.

Run the full C# and Dart test suites from the repository root with
`powershell -File tool/test.ps1`.

## Status

This early release has been tested with virtual scanners and the TWAIN
Working Group's sample driver. **Physical scanner testing is still pending.**
Printing, PDF generation and other operating systems are out of scope.

## Documentation

See the [architecture](docs/architecture.md), the
[protocol](docs/protocol.md), the notes on [TWAIN](docs/twain.md) and
[WIA](docs/wia.md), the [project structure](docs/project_structure.md) and
the [helper program](host/README.md).

## License

`paper_io` uses the [PolyForm Noncommercial License 1.0.0](LICENSE).
You can use, modify and share the software for noncommercial purposes.
Commercial use requires separate permission from the copyright holder.

When sharing copies, include the license text or its
[official URL](https://polyformproject.org/licenses/noncommercial/1.0.0)
and the following notice.

```text
Required Notice: Copyright (c) 2026 Bartłomiej Tkaczyk (Snowdrop)
```

### Third-party components

The Windows runner in the example includes code from Flutter's
[BSD-3-Clause template](example/windows/LICENSE.flutter).

The helper uses [NAPS2.Sdk](https://www.naps2.com/sdk) and its Windows worker
under LGPL 2.1 or later. The build copies the
[third-party notices](host/src/PaperIo.Host/THIRD_PARTY_NOTICES.txt)
into the application's `paper_io_host` folder.

When distributing a Windows build, keep the notices with the binaries,
allow compatible replacements of the SDK libraries and provide the complete
corresponding source for the LGPL components. For downloads, you can offer
the source alongside the installer. The SDK 1.6.1 packages identify
[this source revision](https://github.com/cyanfish/naps2/tree/c6c762214293097c522fc1b7656f106fbb66a7f2).
See [LGPL 2.1, sections 4 and 6](https://spdx.org/licenses/LGPL-2.1-or-later.html)
for the full conditions.
