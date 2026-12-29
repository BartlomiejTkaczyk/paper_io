# Struktura projektu

Docelowy układ wynika z [architektury](architecture.md). Część folderów
jeszcze nie istnieje.

## Układ folderów

```
paper_io/
├─ docs/                      dokumenty projektowe, w tym opis protokołu
├─ lib/
│  ├─ paper_io.dart           jedyny plik importowany przez aplikację
│  └─ src/
│     ├─ api/                 lista skanerów, możliwości, uruchamianie skanów, zadanie skanu i strony
│     ├─ model/               wspólny model, zapis i odczyt ustawień
│     ├─ storage/             folder skanów i jego sprzątanie, strony w użyciu
│     ├─ client/              uruchamianie i nadzór nad procesem, obsługa awarii
│     └─ protocol/            kodowanie i dekodowanie komunikatów, wersja protokołu
├─ host/                      program pomocniczy (C#)
│  ├─ src/PaperIo.Host/
│  │  ├─ Model/               wspólny model, pod tymi samymi nazwami co w lib/src/model/
│  │  ├─ Protocol/            kodowanie i dekodowanie komunikatów, wersja protokołu
│  │  ├─ Scanning/            sprawdzanie ustawień i przebieg jednego skanu
│  │  ├─ Engines/             wspólny interfejs silnika
│  │  │  ├─ Naps2/            silnik NAPS2.Sdk (TWAIN, WIA)
│  │  │  └─ Virtual/          przygotowane obrazy i symulacja błędów
│  │  ├─ Imaging/             kodowanie obrazów, zapis do plików
│  │  └─ Logging/             dziennik
│  └─ test/PaperIo.Host.Tests/
├─ protocol_fixtures/         przykładowe komunikaty protokołu
├─ windows/
│  └─ CMakeLists.txt          buduje i dołącza program pomocniczy
├─ test/                      testy Darta
├─ example/                   aplikacja przykładowa
└─ tool/                      skrypty pomocnicze
```

## Zależności

Aplikacja importuje wyłącznie `lib/paper_io.dart`. Plik udostępnia publiczne
API i [wspólny model](architecture.md#wspólny-model). Pozostała część `lib/src/`
jest wewnętrzna. Jedyny ślad technologii w Darcie to oznaczenie TWAIN lub WIA
przy urządzeniu.

- `model/` nie zależy od żadnego innego folderu.
- `storage/` nie zależy od żadnego innego folderu.
- `protocol/` zależy tylko od `model/`.
- `client/` zależy od `protocol/` i `model/`.
- `api/` zależy od `client/`, `protocol/`, `storage/` i `model/`.

Program pomocniczy korzysta z silników przez interfejs w `Engines/`. Tylko
`Engines/Naps2/` używa NAPS2.Sdk i implementuje obsługę [TWAIN](twain.md)
i [WIA](wia.md). Każdy kolejny silnik, np. dla SDK producenta, dostaje
osobny folder obok `Naps2/`.

## Te same nazwy po obu stronach

To, co istnieje po obu stronach, nazywa się tak samo. Wzorcem jest Dart,
bo jego nazwy są publicznym API.

| Dart | C# |
|---|---|
| `lib/src/model/`: `ScannerDevice`, `ScannerTechnology`, `ScannerCapabilities`, `SourceCapabilities`, `PageSize`, `ScanSettings`, `ScanErrorCategory`, `ScanException` | `Model/`, te same nazwy typów i plików |
| `protocol/frame_codec.dart` | `Protocol/FrameCodec.cs` |
| `protocol/messages.dart` | `Protocol/Messages.cs` |
| `protocol/message_codec.dart` | `Protocol/MessageCodec.cs` |
| `protocol/json_fields.dart` | `Protocol/JsonFields.cs` |
| `protocol/protocol_names.dart` | `Protocol/ProtocolNames.cs` |
| `test/support/host_side_codec.dart` | `host/test/PaperIo.Host.Tests/ClientSideCodec.cs` |

Każda strona ma w kodzie tylko swoją połowę kodowania komunikatów. Klient
pisze żądania i czyta odpowiedzi oraz zdarzenia, program pomocniczy
odwrotnie. Drugą połowę mają testy, żeby zagrać drugą stronę i sprawdzić
[wspólne przykłady](#wspólne-przykłady-protokołu).

Wyjątek: format obrazu to w C# `ImageFormatKind`, bo `ImageFormat` jest już
klasą z `System.Drawing`.

## Wspólne przykłady protokołu

Testy Darta i C# odczytują i zapisują te same komunikaty z `protocol_fixtures/`.
Porównanie wyników wykrywa jednostronne zmiany protokołu. Pliki leżą
w folderach `requests/`, `responses/` i `events/`, a nazwa pliku zaczyna się
od nazwy żądania lub zdarzenia z [protokołu](protocol.md).

Przykłady nie zawierają każdej nazwy, np. żaden nie ma błędu `warmingUp`.
Dlatego `protocol_fixtures/names.json` wymienia wszystkie nazwy używane
w komunikatach: żądania, zdarzenia, kategorie błędów i wartości ustawień.
Testy po obu stronach porównują z tą listą własne nazwy.

## Co znika z szablonu

Plugin nie korzysta z method channel i nie ma klasy natywnej. W `windows/`
zostaje wyłącznie `CMakeLists.txt`. W `pubspec.yaml` plugin jest zadeklarowany
przez `ffiPlugin: true`: Flutter uruchamia wtedy jego `CMakeLists.txt`, ale
niczego nie linkuje i nie rejestruje. Z szablonu Fluttera usunęliśmy
następujące pliki i testy.

- `lib/paper_io_method_channel.dart`,
- `lib/paper_io_platform_interface.dart`,
- pliki C++ w `windows/` (`paper_io_plugin.cpp`, `paper_io_plugin.h`,
  `paper_io_plugin_c_api.cpp`, folder `include/`, folder `test/`),
- testy szablonu w `test/` i `example/integration_test/`.

## Budowanie programu pomocniczego

Podczas `flutter build windows` i `flutter run` plik `windows/CMakeLists.txt`
uruchamia `dotnet publish` dla projektu C# i dołącza `paper_io_host.exe`
do aplikacji. Dzięki temu program odpowiada źródłom, a repozytorium nie
zawiera plików binarnych.

- Program jest zawsze budowany w konfiguracji Release, niezależnie od trybu
  budowania aplikacji.
- `dotnet` uruchamia się tylko wtedy, gdy zmienił się plik projektu C#
  albo lista jego plików. Bez zmian budowanie aplikacji go pomija.
- Foldery `bin/` i `obj/` tego budowania leżą w folderze budowania aplikacji
  (`build/windows/x64/plugins/paper_io/host/`). Folder pluginu zostaje
  nietknięty, więc może być kopią w pamięci podręcznej pub, a budowanie
  aplikacji nie miesza się z `dotnet build host/PaperIo.Host.sln` dla testów.
- Reguła instalacji wskazuje folder aplikacji przez jej cel CMake
  (`$<TARGET_FILE_DIR:${BINARY_NAME}>/paper_io_host`). Ścieżka względna nie
  działa, bo aplikacja ustawia prefiks instalacji na wyrażenie generatora.

Pomiar na aplikacji `example/` (grudzień 2026, pakiety NuGet już pobrane):
pierwsze zbudowanie programu trwa około 2,5 s, ponowne po zmianie pliku C#
około 2 s, a bez zmian nie dodaje nic. Program z bibliotekami zajmuje
w aplikacji 34 MB w 137 plikach.

**Każda aplikacja korzystająca z pluginu wymaga .NET SDK na komputerze
programisty i w CI.** Przy publikacji `paper_io` można usunąć tę barierę,
pobierając gotowe pliki podczas budowania.

## Gdzie program pomocniczy leży w zbudowanej aplikacji

```
<folder aplikacji>/
├─ aplikacja.exe
├─ data/
└─ paper_io_host/
   ├─ paper_io_host.exe
   ├─ NAPS2.Worker.exe
   └─ pozostałe pliki programu pomocniczego
```

Klient w Darcie szuka `paper_io_host/` względem pliku exe aplikacji.
Podfolder oddziela około 140 plików programu pomocniczego od plików aplikacji.
NAPS2.Sdk szuka `NAPS2.Worker.exe` obok `paper_io_host.exe`. Sama biblioteka
pozostaje osobnym plikiem zgodnie z [licencją](architecture.md#rozmiar-i-licencja).

## Testy

| Gdzie | Co sprawdza | Czy potrzebuje skanera |
|---|---|---|
| `test/` | model, protokół, klient i API po stronie Darta; klient i API na podstawionym procesie, API z prawdziwym folderem skanów | nie |
| `test/host/` | zbudowany `paper_io_host.exe` uruchomiony z Darta: odczyt i zapis przez potoki, koniec procesu, lista skanerów z prawdziwego silnika; klient z `lib/src/client/` na tym programie: start, skan, awaria i ponowny start; `PaperIo` na tym programie: skan na wirtualnym skanerze, anulowanie, błędy skanera, awaria procesu, `dispose()` w trakcie skanu | nie |
| `host/test/` | protokół i logikę programu pomocniczego, także na uruchomionym `paper_io_host.exe` z wirtualnym skanerem i z prawdziwym silnikiem | nie; skan prawdziwym silnikiem używa testowego sterownika TWAIN |
| `example/test/` | foldery podglądu przykładu: sprzątanie po wcześniejszych uruchomieniach, kilka kopii naraz, folder, którego nie da się usunąć od razu | nie |
| `example/integration_test/scan_flow_test.dart` | ekran przykładu na podstawionym `PaperIo`: strony po błędzie skanu, kolejny skan, anulowanie, zamknięcie, także gdy program pomocniczy dopiero startuje | nie |
| `example/integration_test/virtual_scanners_test.dart` | całą drogę od ekranu przykładu przez API do programu pomocniczego, na wirtualnych skanerach z `example/virtual_scenario.json` | nie |
| aplikacja `example/` uruchamiana ręcznie | skanowanie na prawdziwym urządzeniu | tak |

Testy w `test/host/` powtarzają część testów z `host/test/`, bo program
uruchomiony z Darta dostaje inne potoki niż uruchomiony przez .NET:
otwarte do pracy asynchronicznej. Na takich potokach program odpowiadał
kiedyś tylko na pierwsze żądanie, a wszystkie jego testy przechodziły.

Te testy potrzebują programu zbudowanego wcześniej przez
`dotnet build host/PaperIo.Host.sln`. Bez niego są pomijane. Gdy program jest
starszy niż jego źródła, jeden z nich nie przechodzi i każe zbudować go
ponownie.

`flutter test` nie uruchamia testów w `host/test/` ani testów przykładu.
Wszystkie zestawy po kolei uruchamia `tool/test.ps1`: najpierw
`dotnet test host/PaperIo.Host.sln`, które przy okazji buduje program, potem
`flutter test`, na końcu testy przykładu.

Testy w `example/integration_test/` otwierają okno przykładu. Każdy plik ma
własne wywołanie `flutter test`: z kilkoma plikami naraz narzędzie uruchamia
przykład tylko dla pierwszego, a pozostałe kończą się błędem „Unable to
start the app on the device”. Test na wirtualnych skanerach dostaje ścieżkę
programu pomocniczego i pliku scenariusza tymi samymi przełącznikami co
przykład i bez nich jest pomijany.

Skan prawdziwym silnikiem w `host/test/` używa testowego sterownika
organizacji TWAIN (TWAIN2 FreeImage Software Scanner), który nie potrzebuje
urządzenia. Na komputerze bez tego sterownika test jest pomijany.

## Repozytorium

`paper_io` ma własne repozytorium Git. Pomijamy foldery `bin/` i `obj/`
w `host/`. Podczas prac Capturo wskazuje plugin przez ścieżkę, docelowo
przypnie go do konkretnego commita jak pozostałe zależności.

## Otwarte kwestie

- Potwierdzić dostępność .NET SDK w CI Capturo.
- Zmierzyć pierwsze budowanie na komputerze bez pobranych pakietów NuGet.
