# The helper program `paper_io_host.exe`

A C# program that runs the scan outside the process of the application. Its
role is in the [architecture](../docs/architecture.md), its messages are in
the [protocol](../docs/protocol.md).

## Building and tests

Needs the .NET SDK. The program targets .NET Framework 4.6.2, 64-bit.

```
dotnet build host/PaperIo.Host.sln
dotnet test  host/PaperIo.Host.sln
```

The tests need no scanner. Some of them start the built `paper_io_host.exe`
with a virtual scanner and talk to it through the protocol. Two start it with
the real engine. The first asks for the scanners of this computer. The second
scans with the sample driver of the TWAIN Working Group (TWAIN2 FreeImage
Software Scanner) and is skipped when that driver is missing.

## Running

The program has no window and waits for requests on standard input.
Everything that an ordinary client needs comes in the `hello` request. The
command line is for tests, for diagnostics and for changing the default
limits.

| Argument | Meaning |
|---|---|
| `--engine=naps2` | the real TWAIN and WIA drivers (default) |
| `--engine=virtual` | virtual scanners, without drivers |
| `--engine=naps2+virtual` | the real and the virtual scanners in one list |
| `--virtual-scenario=<file>` | describes the virtual scanners; without it, three built-in ones |
| `--prefer-twain64` | for a TWAIN driver in both versions, takes the 64-bit one |
| `--scan-memory-mib=<number>` | the threshold for the private memory of the helper and its workers during a scan, 1536 MiB by default |
| `--scan-timeout-seconds=<number>` | the time allowed without progress and without a new page, 120 s by default; not used with the driver's window |
| `--list-timeout-seconds=<number>` | the time for the device list of each source (TWAIN x86, TWAIN x64, WIA), 20 s by default; also for finding a TWAIN identifier before the capabilities are read and before a scan with the driver's window |
| `--caps-timeout-seconds=<number>` | the time for reading the capabilities, 30 s by default; finding a TWAIN identifier has its own limit |
| `worker <pid>` | worker mode; this is how NAPS2.Sdk starts a second copy of the program for [64-bit TWAIN drivers](../docs/twain.md#32-bit-and-64-bit-drivers) |

For trying things by hand there is `tool/host_probe.py`, e.g.
`python tool/host_probe.py list`.

The log goes to the file from `hello`. The 64-bit worker process writes to a
file next to it, with `.worker64` before the extension. After a scan the line
`Peak sampled private memory` gives the largest sum of the private memory of
the helper and its workers that was seen, if the scan ran long enough for a
measurement. The arguments for limits take positive whole numbers. Another
value ends the program with exit code 64, like an unknown argument. The
[time limits](../docs/protocol.md#time-limits) explain the end of the process
with exit code 4.

## Virtual scanners

Built in: `virtual-duplex` (a scan without errors), `virtual-empty-feeder`
(an empty feeder) and `virtual-paper-jam` (a jam after two pages).

With `--engine=naps2+virtual` the list holds the scanners of this computer
and, after them, the virtual ones. A request for a scanner of the scenario
goes to the virtual engine, any other to the drivers. When the drivers cannot
be asked, the list holds only the virtual scanners. An application tells the
virtual scanners by their identifier, so in a scenario for this mode it is
worth starting each identifier with `virtual-`, as the built-in ones do.

A scenario file describes scanners of your own:

```json
{
  "listFailure": null,
  "listDelayMs": 0,
  "devices": [
    {
      "id": "a",
      "name": "Scanner A",
      "technology": "twain",
      "capabilities": { "paperSources": ["flatbed", "feeder"], "feeder": { "resolutions": [200, 300] } },
      "capabilitiesFailure": null,
      "scan": { "sheets": 5, "failAfterPages": 2, "failure": { "category": "paperJam", "message": "jam" } }
    }
  ]
}
```

`capabilities` has the shape of the result of `getCapabilities`. A missing
field means "unknown". `listFailure`, `capabilitiesFailure` and `failure`
have the fields `category` and `message`. `listDelayMs` delays every device
list, like a slow driver.

| Field of `scan` | Meaning |
|---|---|
| `sheets` | the sheets in the feeder, 3 by default; the flatbed always gives one page, duplex two for each sheet |
| `driverUiPages` | the number of pages with the driver's window; like `sheets` by default |
| `pageDelayMs` | a pause before every page |
| `failAfterPages`, `failure` | an error after that many delivered pages; without `failAfterPages`, before the first |
| `crashAfterPages` | the helper program ends abruptly |
| `hangAfterPages` | a hang; with `ignoreCancel: true` it does not react to cancellation either |
| `actualResolution`, `actualColorMode` | the driver silently ignores the requested setting |
