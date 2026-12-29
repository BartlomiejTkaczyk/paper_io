# TWAIN

TWAIN is the main technology for document scanners with a feeder. The driver
comes from the vendor of the scanner. This description rests on the API and
the code of NAPS2.Sdk 1.6.1, without tests on a physical scanner.

## 32-bit and 64-bit drivers

A driver and the process that loads it have to have the same bitness. Some
vendors ship only 32-bit drivers. So the 64-bit `paper_io_host.exe` supports
both paths. On each, NAPS2.Sdk uses the TWAIN manager (`twaindsm.dll`) of the
matching version.

| Driver | Where it runs | When the driver crashes |
|---|---|---|
| 32-bit | in the worker process `NAPS2.Worker.exe` | the worker process dies, the helper program keeps running |
| 64-bit | in a worker process that is a second copy of `paper_io_host.exe` | the worker process dies, the helper program keeps running |

No TWAIN driver runs in the helper program itself. In NAPS2.Sdk 1.6.1 a
second TWAIN operation in the same process hangs, and a worker process lives
for one operation only.

The helper program reports a worker process that ends during a scan as
`driverFailure` and keeps running. The next operation starts a new worker
process (checked on both paths).

**The 64-bit TWAIN manager.** Windows does not have the 64-bit
`twaindsm.dll`; 64-bit TWAIN drivers install it in the system folder. On a
computer without it the helper program does not ask the x64 path: the worker
process of NAPS2.Sdk 1.6.1 would log the missing library and never answer.

**Dependence on the internals of the library.** NAPS2.Sdk has no public way
to name a 64-bit worker process. The helper program attaches it through
internal parts of the library. If that fails, the helper tries to start the
x86 path through the public API. A missing `NAPS2.Worker.exe` turns off only
the x86 path. When both paths are unavailable, WIA remains. The tests in
`host/test/` also check that x64 works without the x86 file.

## Device list

A device is an installed driver. **Its name is its identifier.** TWAIN gives
nothing more lasting, so two scanners of the same model may be impossible to
tell apart.

- `paper_io` merges the lists of the 32-bit and the 64-bit drivers. For the
  same name it shows one entry and takes the 32-bit version, because the
  library supports that path publicly. The diagnostic option
  `--prefer-twain64` reverses the choice.
- NAPS2.Sdk leaves out the entries with the prefix `WIA-`, which Windows
  creates for scanners that are reachable through [WIA](wia.md).
- The list also holds scanners that are disconnected. That a scanner is
  unavailable shows only when its capabilities are read or a scan starts.
- The 32-bit and the 64-bit list have separate
  [time limits](protocol.md#time-limits). A list that was not ready in time
  counts as failed, also when the library returned its beginning.

Every refresh of the list, also when a stored identifier is looked up,
discards the remembered capabilities of the TWAIN drivers: after one path
fails, the same TWAIN identifier can name another version of the driver. The
capabilities of WIA scanners are kept, because a WIA identifier always names
the same device. A scan may use capabilities that are at most five minutes
old. An explicit `getCapabilities` always reads them again.

## Device capabilities

NAPS2.Sdk opens the driver of a scanner that is connected and switched on. If
opening fails, the library returns empty capabilities without an error. The
plugin marks them as **unknown**, so the application does not take them for
"not supported".

| In the shared model | Where it comes from in TWAIN |
|---|---|
| flatbed, feeder | an attempt to switch the feeder on and off in the driver |
| duplex | two-sided scanning, as the driver reports it |
| resolutions | the values supported both across and down the page |
| colour modes | colour, greyscale, black and white |
| largest scan area | the physical width and height that the driver reports |
| manufacturer, model, serial number | data of the driver |

The library reads the resolutions, the colour modes and the area separately
for the flatbed and the feeder, as the
[shared model](architecture.md#shared-model) has them.

## Scan settings

This table adds to the [shared rules](architecture.md#scan-settings) for a
scan without the driver's window.

| In the shared model | What happens in TWAIN |
|---|---|
| method: flatbed | feeder off, duplex off |
| method: feeder | feeder on, duplex off |
| method: duplex | feeder on, duplex on |
| mode: colour | 24 bits per pixel |
| mode: greyscale | 8 bits per pixel |
| mode: black and white | 1 bit per pixel |
| page size | the scan area, counted from the top edge |
| brightness and contrast | the values are passed on without conversion |

`paper_io` does not offer an automatic choice of the scan method, so that the
driver does not decide silently. Without an explicit page size the library
would assume US Letter. Only the helper program reduces a page to the scan
area. NAPS2.Sdk does not check whether the driver accepted the settings.

## Scan flow

- During an [ordinary scan](architecture.md#scan-flow) the plugin turns the
  progress window of the driver off. The application shows progress from the
  pages that are delivered.
- The library chooses how the image is transferred from the driver. By
  default it comes in pieces through memory.
- On cancellation the library stops the scan between pages or while a page is
  transferred.

## Driver window

With the [driver's window](architecture.md#driver-window) the pages still
arrive one at a time. The driver's window should have the window of the
application as its parent, so that it does not hide behind it. The
application passes the handle in the scan request
([`parentWindow`](protocol.md#startscan)).

## Errors

Of the [shared categories](architecture.md#errors), NAPS2.Sdk itself
recognises a paper jam, an unavailable scanner and a communication error.
From the description of a general TWAIN error the helper program reads the
codes `NoMedia` (no paper), `Interlock` (open cover), `MaxConnections`
(scanner busy) and `LowMemory` (out of resources). Running out of memory in a
call to the driver, which the library wraps as an unknown error, also becomes
`outOfResources`. If the driver itself showed a message to the user, the
plugin notes that in the description of the `unknown` error. A call that is
broken off without a request from the helper program, for example by a worker
process, becomes `driverFailure`, not `cancelled`.

The library can report success with no pages. The helper program then applies
the [empty feeder rule](architecture.md#empty-feeder).

## Known limitations

Besides the [shared limitations](architecture.md#known-limitations), these
are specific to TWAIN.

- **TWAIN manager.** Open: whether to ship both versions of `twaindsm.dll`,
  or to use the files that the drivers install.
- **64-bit drivers.** The device list and reading the capabilities work. A
  successful scan has not been checked. The only 64-bit driver available (the
  sample TWAIN2 FreeImage Software Scanner) ends its process with a memory
  error when a scan starts, also in NAPS2.Sdk alone, without `paper_io`.
- **Greyscale.** NAPS2.Sdk holds a greyscale scan as a 24-bit image. The
  helper program turns it into an 8-bit one if all the pixels are grey,
  unless the application asked for colour.
- **Codes in the error description.** After every update of NAPS2.Sdk it has
  to be checked that the format of the description still lets the codes be
  read.
