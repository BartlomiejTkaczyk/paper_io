# paper_io example

A small Windows application that scans a batch with
[paper_io](../README.md). It takes the first scanner it finds, asks what the
scanner offers, scans everything in the feeder and lists each page as it
arrives.

```
flutter run -d windows
```

To try it without a scanner, create the plugin with the built-in virtual
scanners in `lib/main.dart`:

```dart
final PaperIo _paperIo = PaperIo(
  options: PaperIoOptions(hostArguments: ['--engine=virtual']),
);
```

`lib/main.dart` also shows a scan from the glass that is collected in one
piece, and how to store scan settings and the chosen scanner.
