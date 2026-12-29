# paper_io example

The Windows example lists TWAIN and WIA scanner drivers and displays each
scanned page as it arrives.

## Run on Windows

In PowerShell, in this folder:

```powershell
.\run.ps1
```

The script builds the scanner helper, which needs the .NET SDK, and starts the
example with it.

## Virtual scanners

The example can be tried on a computer without a scanner: after the scanners
of the computer, the list has virtual ones, which the helper makes up. They
are marked `(virtual)` where a real scanner has `(TWAIN)` or `(WIA)`.

`virtual_scenario.json` in this folder describes them: one that scans without
errors, one with an empty feeder, one that jams on the third page, a slow
one, one whose driver crashes after a page and one that hangs after the first
page. A scenario can also make a scanner fail with any error or ignore a
requested setting.
[The helper's README](../host/README.md#wirtualne-skanery) lists the fields.
The example takes a scanner for virtual when its `id` begins with `virtual-`.

To see only the scanners of the computer:

```powershell
.\run.ps1 -RealOnly
```

## Run without the script

The script passes two defines to `flutter run`:

| Define | Meaning |
|---|---|
| `PAPER_IO_HOST_EXECUTABLE` | the absolute path of `paper_io_host.exe`, which stays with its dependencies in the .NET build directory |
| `PAPER_IO_VIRTUAL_SCENARIO` | the absolute path of the file that describes the virtual scanners; without it there are none |

For example, from the repository root:

```powershell
dotnet build host/src/PaperIo.Host
$scannerHost = (Resolve-Path 'host/src/PaperIo.Host/bin/Debug/net462/paper_io_host.exe').Path
$scenario = (Resolve-Path 'example/virtual_scenario.json').Path
Set-Location example
flutter run -d windows "--dart-define=PAPER_IO_HOST_EXECUTABLE=$scannerHost" "--dart-define=PAPER_IO_VIRTUAL_SCENARIO=$scenario"
```

An application with a bundled helper can also use the default location,
`paper_io_host/paper_io_host.exe` next to the app executable.

## Tests

`test/` covers the folders the preview keeps its pages in.
`integration_test/scan_flow_test.dart` runs the screen on a stand-in for the
plugin. `integration_test/virtual_scanners_test.dart` runs the example on the
real helper and scans with the virtual scanners. From the repository root,

```powershell
.\tool\test.ps1
```

runs all of them after the other tests of the repository. The two in
`integration_test/` open the window of the example.

## Use

Choose a scanner and a color mode and select **Scan**. Use **Refresh scanners** after connecting
or disconnecting a device. Select a page in the list to inspect it. Starting
another scan replaces the current preview. If scanning stops after delivering
some pages, those pages remain available in the preview.

**Cancel** stops a running scan. A scanner that does not react, like the
virtual one that hangs, is given five seconds; the scan then ends as
cancelled all the same.
