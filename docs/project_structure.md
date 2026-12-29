# Project structure

How the repository is laid out, how the helper program is built and what the
tests cover. The design is in the [architecture](architecture.md).

## Folders

```
paper_io/
├─ docs/                      design documents
├─ lib/
│  ├─ paper_io.dart           the only file an application imports
│  └─ src/
│     ├─ api/                 PaperIo, its options, the scan job and the scanned page
│     ├─ model/               the shared model: devices, scanner info, settings, errors
│     ├─ storage/             the scan folder and its cleanup, the pages in use
│     ├─ client/              starts and supervises the helper program, handles its crashes
│     ├─ protocol/            frames and messages, the protocol version
│     └─ tools.dart           small shared helpers
├─ host/                      the helper program (C#)
│  ├─ src/PaperIo.Host/
│  │  ├─ Model/               the shared model, under the same names as in lib/src/model/
│  │  ├─ Protocol/            frames and messages, the protocol version
│  │  ├─ Scanning/            checks the settings, runs and supervises one scan
│  │  ├─ Engines/             the interface that every engine implements
│  │  │  ├─ Naps2/            the NAPS2.Sdk engine (TWAIN, WIA)
│  │  │  └─ Virtual/          prepared images and simulated errors
│  │  ├─ Imaging/             encodes the images, writes the files
│  │  └─ Logging/             the log
│  └─ test/PaperIo.Host.Tests/
├─ protocol_fixtures/         example messages of the protocol
├─ windows/
│  └─ CMakeLists.txt          builds the helper program and puts it into the application
├─ test/                      the Dart tests
├─ example/                   the example application
├─ tool/                      scripts
└─ .github/workflows/         runs the tests on GitHub Actions
```

## Dependencies

An application imports only `lib/paper_io.dart`, which exports the public API
and the [shared model](architecture.md#shared-model). The rest of `lib/src/`
is internal.

- `model/` and `storage/` depend on no other folder.
- `protocol/` depends only on `model/`.
- `client/` depends on `protocol/` and `model/`.
- `api/` depends on `client/`, `protocol/`, `storage/` and `model/`.

The helper program reaches its engines through the interface in `Engines/`.
Only `Engines/Naps2/` uses NAPS2.Sdk; it implements [TWAIN](twain.md) and
[WIA](wia.md). Another engine, for example for a vendor's SDK, gets a folder
of its own next to `Naps2/`.

The plugin has no native class and uses no method channel. `pubspec.yaml`
declares it with `ffiPlugin: true`: Flutter then runs its
`windows/CMakeLists.txt`, but links and registers nothing.

## The same names on both sides

What exists on both sides has the same name. Dart sets the names, because its
names are the public API.

| Dart | C# |
|---|---|
| `lib/src/model/`: `ScannerDevice`, `ScannerTechnology`, `ScannerInfo`, `ScanCapabilities`, `PageSize`, `ScanSettings`, `ScanMethod`, `ColorMode`, `ScanErrorCategory`, `ScanException` | `Model/`, the same names of types and files |
| `protocol/frame_codec.dart` | `Protocol/FrameCodec.cs` |
| `protocol/messages.dart` | `Protocol/Messages.cs` |
| `protocol/request_writer.dart`, `protocol/message_reader.dart` | `Protocol/MessageCodec.cs` |
| `protocol/json_fields.dart` | `Protocol/JsonFields.cs` |
| `protocol/protocol_names.dart` | `Protocol/ProtocolNames.cs` |
| `test/support/host_side_codec.dart` | `host/test/PaperIo.Host.Tests/ClientSideCodec.cs` |

Each side has only its own half of the message coding in its code. The client
writes requests and reads responses and events; the helper program does the
opposite. The tests hold the other half, so that they can play the other side
and check the [shared examples](#shared-protocol-examples).

One exception: the image format is `ImageFormatKind` in C#, because
`ImageFormat` is already a class of `System.Drawing`.

## Shared protocol examples

The Dart and the C# tests read and write the same messages from
`protocol_fixtures/`. Comparing the results catches a change of the protocol
that was made on one side only. The files are in `requests/`, `responses/`
and `events/`, and the name of a file starts with the name of the request or
event in the [protocol](protocol.md).

The examples do not hold every name; none has the error `warmingUp`, for
instance. So `protocol_fixtures/names.json` lists all the names used in the
messages: requests, events, error categories and the values of settings. The
tests on both sides compare their own names with that list. The Dart test
compares them in the order of the values, so it also catches a name given to
the wrong value.

## Building the helper program

During `flutter build windows` and `flutter run`, `windows/CMakeLists.txt`
runs `dotnet publish` for the C# project and puts `paper_io_host.exe` into
the application. The program therefore always matches its sources, and the
repository holds no binaries.

- The program is always built in the Release configuration, whatever the
  build mode of the application.
- `dotnet` runs only when a file of the C# project, or the list of its files,
  has changed.
- The `bin/` and `obj/` folders of this build are in the build folder of the
  application. The plugin's own folder stays untouched, so it can be a copy
  in the pub cache, and the build does not disturb one made there for the
  tests.

**Every application that uses the plugin needs the .NET SDK on the
developer's computer and in CI.**

In the built application the program is in a folder of its own:

```
<application folder>/
├─ application.exe
├─ data/
└─ paper_io_host/
   ├─ paper_io_host.exe
   ├─ NAPS2.Worker.exe
   └─ the other files of the helper program
```

The Dart client looks for `paper_io_host/` next to the exe file of the
application. The folder keeps the roughly 140 files of the helper program
apart from the application's own. NAPS2.Sdk looks for `NAPS2.Worker.exe` next
to `paper_io_host.exe`.

## Tests

| Where | What it checks |
|---|---|
| `test/` | the model, the protocol, the client and the API on the Dart side, with a stand-in for the process of the helper program and a real scan folder |
| `test/host/` | the built `paper_io_host.exe` started from Dart: the pipes, the end of the process, and the client and `PaperIo` on virtual scanners, including a crash in the middle of a scan |
| `host/test/` | the protocol and the logic of the helper program, also on the running program with virtual scanners and with the real engine |
| `example/test/` | the preview folders of the example: cleaning up after earlier runs, several copies at once, a folder that cannot be deleted at once |
| `example/integration_test/scan_flow_test.dart` | the screen of the example on a stand-in for `PaperIo`: the pages after a scan error, the next scan, cancelling, closing, also while the helper program is still starting |
| `example/integration_test/virtual_scanners_test.dart` | the whole way from the screen of the example through the API to the helper program, on the virtual scanners of `example/virtual_scenario.json` |
| the `example/` application, by hand | scanning on a real device |

Only the last row needs a scanner. The
[README of the helper program](../host/README.md#building-and-tests)
describes the two tests that use the real engine.

The tests in `test/host/` repeat some of those in `host/test/`, because a
program started from Dart gets other pipes than one started by .NET: pipes
opened for asynchronous work. On such pipes the program once answered only
the first request, while all its own tests passed.

The tests in `test/host/` need the program built beforehand by
`dotnet build host/PaperIo.Host.sln`. Without it they are skipped. When the
program is older than its sources, one of them fails and says to build it
again.

`flutter test` runs neither the tests in `host/test/` nor those of the
example. `tool/test.ps1` runs all the sets in turn: first
`dotnet test host/PaperIo.Host.sln`, which also builds the program, then
`flutter test`, and last the tests of the example. GitHub Actions runs the
same script for every push to `main` and every pull request.

The tests in `example/integration_test/` open the window of the example.
Each file has its own call of `flutter test`: given several files at once,
the tool starts the example only for the first, and the others end with the
error "Unable to start the app on the device". The test on the virtual
scanners gets the paths of the helper program and of the scenario file
through the same defines as the example, and is skipped without them.
