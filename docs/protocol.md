# Protocol

The protocol connects the Dart client with the helper program
`paper_io_host.exe`, as the
[architecture](architecture.md#communication-and-lifecycle) describes. This is
version **1**. An example of every message is in `protocol_fixtures/` and is
checked by tests on both sides. The file `names.json` there lists every name
used in the messages.

The helper program writes each page as a file into a folder that the client
names. The Dart client names its own
[scan folder](architecture.md#scan-folder).

## Frame

The client writes to the program's standard input. The program answers on its
standard output. Every message is one frame.

| Field | Size | Meaning |
|---|---|---|
| length | 4 bytes, little-endian | the number of bytes of the payload |
| kind | 1 byte | always `1`: JSON in UTF-8 |
| payload | "length" bytes | the message |

A frame holds at most 1 MiB and exactly one JSON object; data after the
object gives `invalidRequest`. Another kind of frame, a frame that is too
long, or a stream that breaks off inside a frame ends the helper program.

## Messages

- **A request** from the client: `{"id": 7, "method": "...", "params": {...}}`.
  `id` is a whole number chosen by the client.
- **A response** from the program: `{"id": 7, "result": {...}}` or
  `{"id": 7, "error": {"category": "...", "message": "..."}}`.
  When the request cannot be read, `id` is `null`.
- **An event** from the program: `{"event": "...", "scanId": 1, ...}`.
  Events are only about a scan.

A missing field and a field that is `null` mean the same. Unknown fields are
skipped. Error descriptions (`message`) are in English and are for
diagnostics.

Whole numbers fit in 32 bits with a sign, so they are at most 2 147 483 647.
The exception is `parentWindow`, which fits in 64 bits. A number outside the
range in a request gives `invalidRequest`; if it is the `id`, the response
has an `id` of `null`.

## Requests

The first request has to be `hello`. Before it the program takes only `ping`
and `shutdown`.

### hello

| Parameter | Required | Meaning |
|---|---|---|
| `protocolVersion` | yes | the protocol version of the client |
| `logFile` | no | the file of the [log](architecture.md#diagnostics-and-tests-without-hardware) |
| `idleTimeoutSeconds` | no | the idle time after which the program ends, counted from the last data it sent; 300 by default, `0` turns it off |
| `parentProcessId` | no | the process of the application, a positive number; the program ends when that process is gone |

Result: `{"protocolVersion": 1, "hostVersion": "0.1.0"}`. For another
protocol version the program answers with the error `versionMismatch` and
ends. A negative `idleTimeoutSeconds`, or a `parentProcessId` that is not
positive, gives `invalidRequest`; the program keeps running and takes another
`hello`. A `hello` after one that succeeded gives `invalidRequest`.

The program also ends when its standard input is closed. Idle means no
requests and no running scan.

### ping

No parameters; the result is `{}`. It shows that the program reads its
requests. It counts like any request, so it puts off the end after idling.
That is why the client sends `ping` only while it waits for a response or for
the end of a scan.

### listDevices

No parameters. Result:

```json
{"devices": [{"id": "twain:Example Scanner", "name": "Example Scanner", "technology": "twain"}]}
```

`technology` is `twain` or `wia`. The identifier is opaque to the application
and can be stored. One technology that fails does not hide the scanners of
the other.

### getCapabilities

Parameter: `deviceId`, not empty; an empty one gives `invalidRequest`. The
result holds `manufacturer`, `model`, `serialNumber`, `paperSources` and the
objects `flatbed`, `feeder` and `duplex`, each with `resolutions`,
`colorModes` and `maxScanArea` (`widthMm`, `heightMm`).

**`null` means "unknown", not "not supported"**, in line with the rule for
[unknown capabilities](architecture.md#scan-settings). A `duplex` of `null`,
while `paperSources` lists duplex, means the values of the feeder.

The result gives what the driver reported, also values that
[`startScan`](#startscan) does not take: a resolution over 9600 DPI, or a
scan area with a side over 5000 mm, as in feeders for sheets several metres
long. The Dart client leaves such resolutions out and, when none is left,
treats the list as unknown. It cuts a side that is too long to 5000 mm. So
everything that the application sees in the scanner info can be requested.

### startScan

| Parameter | Required | Meaning |
|---|---|---|
| `deviceId` | yes | the scanner |
| `useDriverUi` | no | `true` shows the [driver's window](architecture.md#driver-window); `false` by default |
| `parentWindow` | no | the handle of the application's window (a number), the parent of the driver's window |
| `settings` | without the driver's window | the scan settings, in the table below |
| `output` | yes | the format and the folder of the files, in the table below |

| Field of `settings` | Required | Values |
|---|---|---|
| `paperSource` | yes | `flatbed`, `feeder`, `duplex` |
| `resolution` | yes | DPI, 1–9600 |
| `colorMode` | yes | `color`, `grayscale`, `blackAndWhite` |
| `pageSize` | yes | `{"widthMm": 210, "heightMm": 297}`; each side more than 0 and at most 5000 mm |
| `brightness`, `contrast` | no | −1000…1000, 0 by default |
| `unsupportedResolution` | no | `reject` (default) or `nearest` |
| `oversizedPage` | no | `reject` (default) or `clip` |

| Field of `output` | Required | Values |
|---|---|---|
| `format` | yes | `png`, `jpeg`, `tiff`, `bmp` |
| `jpegQuality` | no | 1–100, 90 by default |
| `directory` | yes | the absolute path of the folder for the page files; the program creates it if needed |
| `fileNamePrefix` | no | the start of the file names, `page` by default |

The result `{"scanId": 1}` comes at once. What follows is reported by
[events](#events).

- An empty `deviceId`, a value outside its range, a missing folder, a folder
  given as a relative path (also `C:folder`), or a second scan while one is
  running gives a response with the error `invalidRequest`. The scan does not
  start.
- A setting that the scanner does not support gives the event `error` with
  the category `unsupportedSetting`, because finding it takes reading the
  capabilities of the scanner.
- With `nearest` the program takes the nearest resolution from the scanner's
  list, the lower one when two are equally near. With `clip` it reduces the
  page to the scan area.
- `listDevices` and `getCapabilities` during a scan give `invalidRequest`.

### cancelScan

Parameter: `scanId`. The result `{}` comes at once, also for a scan that has
already ended. The scan ends with the event `error` and the category
`cancelled`, when the driver has stopped or the
[time to stop](#time-limits) has run out.

`cancelled` means only cancellation by the client: `cancelScan`, `shutdown`
or a closed connection. A scan that is broken off without such a request ends
with `driverFailure`. That covers a call that the driver or the library broke
off by itself, and a scan that was waiting for a `listDevices` or
`getCapabilities` whose driver did not react to cancellation.

### shutdown

No parameters. The program answers `{}`, cancels a running scan and ends.

## Events

Every scan ends with exactly one event, `finished` or `error`, also when
`shutdown` comes before the scan has begun. Nothing more comes for that
`scanId` after it.

| Event | Fields | Meaning |
|---|---|---|
| `page` | `index`, `width`, `height`, `dpiX`, `dpiY`, `colorMode`, `format`, `path` | a finished page |
| `finished` | `pageCount` | the end of the scan |
| `error` | `category`, `message`, `pageCount` | the scan was broken off; the pages delivered stay valid |

Pages have an `index` from 0 and come in scan order. `path` names a finished
file directly in the folder from `directory`.

`width`, `height`, `dpiX`, `dpiY` and `colorMode` describe the real image,
not the request. The colour mode follows from the image: 1 bit is
`blackAndWhite`, 8 bits of grey is `grayscale`, everything else is `color`.
A scan requested in colour stays colour, whatever is on the page.

## Time limits

A response to `ping` shows that the message loop works. Separately, the
helper program supervises every operation from the moment it hands the
operation to the engine.

| Operation | Default limit |
|---|---|
| `listDevices` | 20 s for each source: TWAIN x86, TWAIN x64, WIA |
| Finding a TWAIN identifier, before the capabilities are read and before a scan with the driver's window | 25 s: 20 s for the list and 5 s to stop it |
| `getCapabilities`, also before a scan | 30 s to read |
| Scan without the driver's window | 120 s without more progress or a new page |
| Scan with the driver's window | no limit |
| Waiting for a driver to stop after cancellation | 5 s |

Progress is the part of the current page that the driver has already read.
The helper uses it only for this limit, to tell a slowly scanned page from a
scan that hangs, and does not send it to the client.

**Listing.** A source that does not give its list in time is skipped like one
that failed: the result holds the devices of the other sources. Only when
none answers does `listDevices` end with `driverFailure`. The same goes for a
source that does not react to cancellation: after the time to stop, the
helper answers with the devices of the other sources and then ends its
process with exit code 4.

**Other operations.** When the time runs out, the helper requests
cancellation and reports `driverFailure`. Over the memory threshold it
reports `outOfResources`. When a page cannot be saved, it requests
cancellation and reports the error of the save, e.g. `outOfResources` for a
full disk, also with the driver's window. A scan that the client cancelled
keeps the category `cancelled`.

**A driver that does not stop.** If the driver does not react within 5 s, the
helper tries to send the result and ends its process with exit code 4, also
when the stop began for another reason, e.g. `shutdown`. A helper that has
started to end, or has given up on a driver, no longer answers `listDevices`,
`getCapabilities` and `startScan`.

**What the client does.** It reads the rest of the data from the pipe to the
end and starts the next operation in a new process. When the helper ended
with exit code 0 or 4, the client sends `listDevices` and `getCapabilities`
once more, to the new process. A `startScan` without an answer, and any loss
of the connection without a result, is a crash. A scan is never repeated
automatically.

## Error categories

Events and responses use the categories of the
[error table](architecture.md#errors): `noPaper`, `paperJam`,
`deviceUnavailable`, `deviceBusy`, `coverOpen`, `warmingUp`, `communication`,
`unsupportedSetting`, `driverFailure`, `outOfResources`, `cancelled`,
`unknown`.

Two more exist only in responses: `invalidRequest` (a request that is not
valid) and `versionMismatch`.

## Images

| Format | Colour and greyscale | Black and white |
|---|---|---|
| `png` | lossless | 1 bit per pixel |
| `jpeg` | lossy, quality from `jpegQuality` | lossy |
| `tiff` | lossless, LZW compression | 1 bit per pixel, CCITT G4 compression |
| `bmp` | not compressed | 1 bit per pixel |

Every file holds one page and its resolution. The file extensions are `.png`,
`.jpg`, `.tif` and `.bmp`. A greyscale page has 8 bits per pixel with a grey
palette in PNG, TIFF and BMP, and grey pixels in three components in JPEG.

A file is named `<prefix>-<UTC time the scan started>-<page number>.<extension>`,
e.g. `page-20261221T101500123-0001.png`. The names sort in scan order. The
program never overwrites an existing file.

## Names in the Dart API

Some things have another name in the public API than in the messages.

| Protocol | Dart API |
|---|---|
| `getCapabilities` | `PaperIo.getScannerInfo` |
| `paperSources` | `ScannerInfo.methods` |
| `paperSource` | `ScanSettings.method` |
| `useDriverUi` | `PaperIo.scanWithDriverUi` |
| `format`, `jpegQuality` | `ImageFormat` |

The Dart client does not send `fileNamePrefix`, and does not read
`hostVersion` or the `format` of a page.

## Protocol changes

A change that is not backward compatible raises the version number. The
client and the helper program are built together, so each supports only the
one, shared version.
