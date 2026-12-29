## 0.0.1

First version.

* Lists the TWAIN and WIA scanners of the computer and reads what each offers.
* Scans from the glass and from the feeder, one-sided or two-sided, with the
  settings chosen by the application or in the driver's own window.
* Delivers the pages one at a time during the scan, or all together after it,
  as PNG, JPEG, TIFF or BMP.
* Runs the drivers in a separate helper program. A driver that crashes or
  hangs is reported as an error, and the application keeps running.
* Deletes the files of scanned pages, also those left by a run that crashed.
