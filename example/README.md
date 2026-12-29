# paper_io example

A small Windows application that scans a batch with
[paper_io](../README.md). It takes the first scanner it finds, asks what the
scanner offers, scans everything in the feeder and lists each page as it
arrives.

```
flutter run -d windows
```

To scan three double-sided sheets with the built-in virtual scanner, run
the following command and click **Scan**.

```powershell
flutter run -d windows --dart-define=VIRTUAL_SCANNER=true
```

`lib/main.dart` also shows a scan from the glass that is collected in one
piece, and how to store scan settings and the chosen scanner.
