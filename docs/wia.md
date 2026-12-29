# WIA

WIA (Windows Image Acquisition) is built into Windows. In `paper_io` it is
the fallback when a [TWAIN](twain.md) driver fails or is missing. The
application chooses which technology it prefers.

This description rests on the API and the code of NAPS2.Sdk 1.6.1, without
tests on a physical scanner. What comes only from general knowledge of WIA is
marked "to be confirmed".

## How it works underneath

```
paper_io_host.exe → NAPS2.Sdk → WIA (a Windows service) → driver → scanner
```

The helper program uses WIA without a split into 32-bit and 64-bit drivers.
Only the [WIA 1.0 window](#driver-window) needs a worker process of NAPS2. A
Windows service runs the driver (to be confirmed), so a crash of the driver
should not close the helper program.

NAPS2.Sdk chooses the WIA version. After a certain scan error in version 2.0
the library tries again in version 1.0.

## Device list

A device is a scanner that is registered with WIA. **A lasting identifier
given by Windows** tells two scanners of the same model apart. The name is
only for display; when there is none, the library shows "unknown scanner".
The list can hold a network scanner that is unavailable (observed).

## Device capabilities

| In the shared model | Where it comes from in WIA |
|---|---|
| flatbed, feeder, duplex | the device reports them |
| resolutions | a list of values, or a range (from, to, step) of the horizontal resolution |
| colour modes | colour, greyscale, black and white |
| largest scan area | the largest size reported for the scan method |
| manufacturer, model | data of the device; there is no serial number |

NAPS2.Sdk reads the resolutions, the colour modes and the scan area from the
`Flatbed` and `Feeder` items of WIA 2.0. For older WIA 1.0 drivers without
these items only the scan methods are known. The other capabilities are
unknown, and the plugin cannot check them before a scan. Duplex uses the
values of the feeder, as in the [shared model](architecture.md#shared-model).

## Scan settings

This table adds to the [shared rules](architecture.md#scan-settings) for a
scan without the driver's window.

| In the shared model | What happens in WIA |
|---|---|
| method: flatbed | the "flatbed" item of the device is chosen |
| method: feeder | the feeder is chosen, front side only, all sheets |
| method: duplex | the feeder is chosen, both sides, all sheets |
| page size | the width and height of the scan area in pixels |
| brightness and contrast | the value is passed on together with the range −1000 to 1000 |

NAPS2.Sdk notices a missing feeder or duplex before the scan. It also limits
the page to the scan area by itself. If the driver rejects a value, the
library writes that to the log and goes on with the scan.

## Scan flow

In an [ordinary scan](architecture.md#scan-flow) WIA reports the progress of
the current page in percent.

## Driver window

With the [window on](architecture.md#driver-window), what happens depends on
the WIA version.

- **WIA 2.0.** Windows shows its own window and writes the pages to temporary
  files. **Only after the window is closed** does the library read the images
  and delete the files.
- **WIA 1.0.** The settings window runs in the process `NAPS2.Worker.exe`.
  After it is closed, the scan runs the usual way.

## Errors

WIA makes it possible to recognise every category of the
[shared table](architecture.md#errors), including a busy scanner and one that
is warming up.

When a scan from the feeder ends with no pages, NAPS2.Sdk itself reports an
empty feeder. The helper program cannot tell this inference from a signal of
the scanner. In both cases it applies the
[empty feeder rule](architecture.md#empty-feeder).

## Known limitations

- **A page without data.** The library logs and skips a page for which WIA
  sent no data. This can break the front and back pairs in duplex. Whether it
  happens on hardware has to be checked, separately from the
  [skipping of blank pages](architecture.md#known-limitations).
- **Unavailable scanner.** For a network scanner that Windows could not
  connect to, reading the capabilities ended with `unknown` instead of
  `deviceUnavailable`. The library got no code from WIA that it recognises.
- **Brightness and contrast.** How the library converts the values to the
  range of the driver has not been checked.
- **Width of the scan area.** Besides the horizontal alignment, the library
  offers a correction of the width for WIA. `paper_io` does not use it.
