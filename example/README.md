# paper_io example

The Windows example lists TWAIN and WIA scanner drivers and displays each
scanned page as it arrives.

## Run on Windows

From the repository root in PowerShell, build the scanner helper and pass its
absolute path to the example. Keep the helper and its dependencies together in
the .NET build directory.

```powershell
dotnet build host/PaperIo.Host.sln
$scannerHost = (Resolve-Path 'host/src/PaperIo.Host/bin/Debug/net462/paper_io_host.exe').Path
Set-Location example
flutter run -d windows "--dart-define=PAPER_IO_HOST_EXECUTABLE=$scannerHost"
```

An application with a bundled helper can also use the default location,
`paper_io_host/paper_io_host.exe` next to the app executable.

Choose a scanner and select **Scan**. Use **Refresh scanners** after connecting
or disconnecting a device. Select a page in the list to inspect it. Starting
another scan replaces the current preview. If scanning stops after delivering
some pages, those pages remain available in the preview.
