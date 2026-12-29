# Architecture

`paper_io` is a Flutter plugin that scans paper documents on Windows. Its main
use is scanning many two-sided sheets from the feeder. It also scans single
sheets from the glass.

Scanner drivers are native code from many vendors. A plugin that loads a
driver into the application cannot protect it: when the driver crashes, the
application closes before a `try`/`catch` sees an error. In `paper_io` the
application's process runs only Dart and loads no native library. The drivers
run in separate processes, and the application gets a crash as an ordinary
error.

## Goals

1. **Survive driver failures.** The application keeps running, its window
   responds and its code can handle the error. A running scan can be
   cancelled.
2. **Control over the settings.** The plugin reports what the scanner offers,
   and the application chooses the settings for every scan; none is left to
   the defaults of the driver. A driver can still ignore a setting without a
   signal, so every page reports its real resolution, size and colour mode.
3. **Choice of delivery.** The application chooses the image format, takes
   the pages one at a time during the scan or all together after it, and
   gets each image as a file or as bytes in memory.
4. **No leftover files.** The plugin deletes the files of its scans, also
   after a crash.
5. **Errors by cause,** for example an empty feeder, a paper jam, or a
   scanner that is disconnected or busy.
6. **TWAIN and WIA behind one API.** An engine for a vendor's SDK can be
   added later.
7. **No driver window by default.** The driver's own settings window is shown
   only on request.

The plugin does not print, does not make PDF files and does not support
systems other than Windows. Storing profiles and analysing the images are the
application's job.

## Parts

```
Application's process
  Application → public API → Dart client
                                  ↕ stdin / stdout
Separate process            paper_io_host.exe
                                  ↓
  Scanner ← TWAIN or WIA driver ← scan engine (NAPS2.Sdk)
```

- **The public API** lists the scanners, reads what a scanner offers, starts
  and cancels a scan and delivers the pages. The application uses nothing
  else. The only trace of the technology is a label on each device.
- **The Dart client** is internal. It starts and supervises the helper
  program, and turns calls into messages, and answers and crashes into
  results and errors.
- **The helper program** has no window. It takes requests, runs the scan
  through the engine, encodes the images and sends back pages and errors.
  It is a 64-bit C# program for .NET Framework 4.6.2,
  [built together with the application](project_structure.md#building-the-helper-program).
  Windows 10 and 11 come with .NET Framework 4.8, so nothing has to be
  installed.
- **The scan engine** talks to the drivers through NAPS2.Sdk. It sits behind
  an internal interface. The library can be replaced, an engine for a
  vendor's SDK added, or a virtual scanner put in its place, without changes
  to the API or the application.

## Shared model

The API and the protocol use the same concepts for [TWAIN](twain.md) and
[WIA](wia.md).

- **A device** has an identifier, a name and a technology label. A scanner
  with both a TWAIN and a WIA driver appears as two devices, and the
  application chooses one; matching them by name is unreliable.
  [WIA entries that Windows adds to the TWAIN list](twain.md#device-list)
  are left out.
- **Scanner info** lists the scan methods (flatbed, feeder, duplex) and, for
  each method, the resolutions, the colour modes and the largest scan area.
  Duplex uses the feeder's values unless the scanner reports separate ones.
  Manufacturer, model and serial number are there if the technology gives
  them.
- **Settings** hold the [parameters of a scan and two policies](#scan-settings).
  They can be stored and read back, for example as a named profile. The
  image format is given separately.
- **A job** is one scan. It reports the finished pages and then the end of
  the scan or an error. It can be cancelled.
- **A page** reports the real resolution, size and colour mode of its image
  and gives [one-time access](#image-path) to it.
- **An error** has a [category](#errors) and a description.

## Scan settings

For a scan without the driver's window the application names the scan method,
and the plugin always passes a page size. The requested resolution is the
same in both directions. The colour modes are colour, greyscale and black and
white.

Two policies, set independently for every scan, say what happens when the
resolution or the page size is outside what the scanner offers. A refusal is
the error `unsupportedSetting` before the scan starts.

| Setting outside what the scanner offers | By default | With the policy |
|---|---|---|
| Resolution, e.g. 300 DPI when 200 and 400 are offered | Refused | The helper program takes the nearest value, the lower one when two are equally near |
| Page larger than the scan area, e.g. A3 instead of A4 | Refused | The helper program reduces the page to the scan area before the scan |
| Scan method or colour mode | Refused | None |
| Brightness or contrast | Tried | None |

**Unknown capabilities.** The plugin checks only the settings for which the
scanner reported something. Missing data about the method, the colour mode,
the resolution or the area never blocks a scan, whatever the policies say.

**Page size** means the requested area. The comparison with the largest area
allows a small tolerance for rounding. The plugin does not measure the sheet.
A larger sheet is cut off without a warning. A smaller one gives an image of
the requested size with an empty margin.

**Brightness and contrast** go from −1000 to 1000. The driver gets both
values, also the default 0 ("no change"), and applies them during the scan if
it can. A driver that cannot is not an error. The plugin rejects values
outside the range before the scan, as an `ArgumentError`.

**Checking the result.** A driver can silently ignore even a setting that was
checked. The plugin goes on with the scan. The application can compare what
the page reports with what it asked for, and cancel the job. The image does
not confirm the scan method, the brightness or the contrast. The last two are
not in the scanner info either.

## Communication and lifecycle

The client starts the helper program as a child process at the first call
that needs it. The two check the protocol version and talk through standard
input and output, in JSON messages of a stated length. Images do not go this
way: the helper writes them to files and sends their paths. Standard output
carries only the protocol, also in the libraries; diagnostics go to the log.
The messages and their fields are in the [protocol](protocol.md).

At most one scan runs at a time. The helper ends after a time with nothing to
do and when the application ends, even abruptly, so that it does not hold the
scanner. After it has ended or crashed, the next call starts it again.

While the client waits for a response or for the end of a scan, it sends a
`ping` every 5 s. It ends a helper that leaves one unanswered for two more
intervals, or that sends data outside the protocol. The helper itself limits
[how long each operation takes](protocol.md#time-limits), and ends its own
process when a driver cannot be stopped. In each of these cases the
application gets `driverFailure`.

A request can cross with the end of a helper that ended by its own choice.
The client then sends `listDevices` and `getCapabilities` once more, to a new
process. It never repeats `startScan`: no answer does not prove that the scan
did not start, and a repeated scan could pull in more sheets.

## Scan flow

NAPS2.Sdk opens the device and passes the settings. The driver hands the raw
image of each page to the engine as soon as it is scanned. A scan from the
feeder runs until [the feeder is empty](#empty-feeder).

**Cancelling** is possible at any moment. The pages delivered so far stay
valid, and the job ends with the category `cancelled`.

### Driver window

Hidden by default. On request the user chooses the settings in the driver's
own window. The settings from `paper_io` and both policies then do not apply.
The plugin still reports the parameters of each page. Closing the window
without scanning ends the job with no pages and no error.
[WIA 2.0](wia.md#driver-window) delivers the pages only after the window is
closed.

## Image path

The helper program encodes every page in the chosen format and writes it as a
file in the **scan folder**. The files there **belong to the plugin**.

The application reaches the image of a page once, in one of two ways:

- **Through a function.** The application passes a function that gets the
  path of the file. All work on the file has to finish before the function
  returns. To keep the scan, the application copies or moves the file inside
  the function.
- **As bytes in memory.** The plugin reads the file and returns its content.

Straight after, the plugin deletes the file, also when the application's
function fails. Reaching for the same page a second time is an error. A page
the application does not want can be released without reading it.

The protocol always sends the pages one at a time, in scan order. The Dart
client hands them to the application at once, or collects them and returns
them together after the scan.

### Scan folder

All scans go to a fixed place that the application cannot change: the folder
`paper_io` in the system's temporary folder.

```
paper_io\
├─ <session>.lock      held locked while the session runs
└─ <session>\          one running instance of the plugin, with a random name
   └─ 0001\            one scan, numbered within the session
      └─ the page files
```

Everything in the folder of a session belongs to that session. So it deletes
files there without having to recognise them by name, and two applications
that use the plugin do not get in each other's way. Windows releases the lock
when the process ends, also after a crash. A folder whose lock is free
therefore belongs to a session that is gone.

The plugin deletes:

- **the file of a page** as soon as the application has used or released it,
- **the pages of its own scans that ended longer ago than the page
  lifetime**, once an hour,
- **the whole folder of its session** when the plugin is closed,
- **the folders of sessions that are gone**, at start and, from the first
  scan on, once an hour. They are what a crash left behind, including files
  that were only partly written.

In `paper_io` the plugin touches only folders and lock files with the names
of sessions.

The page lifetime is an option of the plugin, 24 hours by default, counted
from the end of the scan. The pages of a running scan are never cleaned up.
Reaching for a page whose file is gone is an error that says the page
expired. The cleanup runs once an hour, so a shorter lifetime frees the disk
no sooner than that.

The cleanup skips a file that a function of the application is working on,
and leaves a file that cannot be deleted for the next time. If such a
function is still working when the plugin is closed, the session keeps its
lock until the function is done, and deletes its folder only then.

### Memory use

The helper program frees each image as soon as it is saved, so the encoded
pages wait on disk when the client is slow. The library and a TWAIN driver
can still buffer raw data in the worker process and in the helper.

During a scan the helper therefore measures, about every 250 ms, the private
memory of its own process and its worker processes together. Over the
threshold, 1536 MiB by default, it requests cancellation and reports
`outOfResources`. Between two measurements the use can still grow. If a
measurement fails, the helper logs a warning and the scan goes on.
[Arguments of the program](../host/README.md#running) change the threshold
and the time limits.

The plugin holds no images in the application's memory. An application that
takes pages as bytes decides itself how many it holds at once: uncompressed,
a colour A4 page at 300 DPI takes about 26 MB, so about 5.2 GB for 100
two-sided sheets. With large batches, take the pages one at a time.

## Errors

How well a cause can be told apart depends on the driver and the technology.
Apart from the [empty feeder](#empty-feeder), the plugin does not guess a
cause. The details are in [TWAIN](twain.md#errors) and [WIA](wia.md#errors).

| Category | TWAIN | WIA |
|---|---|---|
| `noPaper` | `NoMedia`, or inferred | a reported empty feeder, or inferred |
| `paperJam` | a reported jam | a reported jam |
| `deviceUnavailable` | the driver is not in the list, or does not answer before the scan | the device is off, disconnected or not found |
| `deviceBusy` | `MaxConnections` | another program uses the scanner |
| `coverOpen` | `Interlock` | a reported open cover |
| `warmingUp` | ends up as `unknown` | the scanner is not ready yet |
| `communication` | the answer is lost during the scan | the connection broke, or the image of a page could not be read |
| `unsupportedSetting` | refused before the scan | refused before the scan, also a missing feeder or duplex |
| `driverFailure` | the helper program or a worker process ended or hung | the helper program ended or hung |
| `outOfResources` | out of memory or disk space | out of memory or disk space |
| `cancelled` | the application cancelled the scan | the application cancelled the scan |
| `unknown` | another error, with the TWAIN code or a note that the driver showed a message | another error, with the WIA code in the description |

### Out of resources

If the helper program runs out of memory or of space in the scan folder, the
pages delivered so far stay valid. If the lack of memory ends the process,
the application gets `driverFailure`.

### Empty feeder

The helper program applies the same rule whatever the library reports.

- **After at least one page** an empty feeder is the normal end of the scan.
- **With no pages** an empty feeder is `noPaper`. The helper infers this also
  when a scan from the feeder ended with no pages and no error.

The rule does not apply to a cancelled scan (`cancelled`), nor to a scan with
the driver's window, where the plugin does not know which scan method was
chosen.

## Diagnostics and tests without hardware

The helper program writes a log to a file that the application names. This
makes it possible to diagnose a problem without access to the user's scanner.
A virtual engine returns prepared images without a driver and simulates
errors, including a crash of the helper program. The tests of the API, the
client and the protocol use it.

## Size and license

- The helper program with its libraries takes about 33 MB on disk, in about
  140 files. In a trial project with NAPS2.Sdk 1.6.1 it added about 13 MB to
  a compressed installer.
- NAPS2.Sdk is under the LGPL 2.1 or later. The library stays a separate,
  replaceable file. The build puts the licenses of all the libraries next to
  them, in `THIRD_PARTY_NOTICES.txt`.

## Known limitations

- **Hardware.** The descriptions of both technologies rest on the API and the
  code of NAPS2.Sdk 1.6.1. They have not been checked on physical scanners.
  The helper program was checked with the virtual scanners and with a
  software TWAIN driver (TWAIN2 FreeImage Software Scanner); for WIA only the
  device list was checked.
- **Blank pages.** `paper_io` leaves the library's skipping of blank pages
  off. NAPS2.Sdk does not, however, make the driver keep them. It has to be
  checked that a driver does not drop pages and break the front and back
  pairs in duplex.
- **Alignment in the feeder.** The horizontal alignment of the scan area
  (left, centre or right) has to be chosen on hardware.
- **Driver options.** The plugin offers only the settings described here,
  which NAPS2.Sdk has. It does not support arbitrary options of a vendor.
- **Black and white.** If the driver returns an image in another mode,
  NAPS2.Sdk itself converts it to black and white.
- **Brightness and contrast.** Open: whether to offer the library's software
  correction of the finished image, to get the same effect on every scanner.
- **TWAIN.** Among other things,
  [a successful scan through a 64-bit driver](twain.md#known-limitations) is
  still to be checked.
