# Struktura projektu

Ten dokument opisuje, jak ułożone są foldery `paper_io`, za co każdy odpowiada
i jak program pomocniczy trafia do aplikacji. Wynika z decyzji opisanych w
[architecture.md](architecture.md).

Dokument opisuje foldery i ich odpowiedzialności, a nie każdy plik. Opisuje
strukturę docelową: część folderów jeszcze nie istnieje.

## Układ folderów

```
paper_io/
├─ docs/                      dokumenty projektowe
├─ lib/
│  ├─ paper_io.dart           jedyny plik importowany przez aplikację
│  └─ src/
│     ├─ api/                 publiczne API
│     ├─ model/               wspólny model
│     ├─ client/              klient programu pomocniczego
│     └─ protocol/            protokół po stronie Darta
├─ host/                      program pomocniczy (C#)
│  ├─ src/PaperIo.Host/
│  │  ├─ Protocol/            protokół po stronie C#
│  │  ├─ Engines/             wspólny interfejs silnika
│  │  │  ├─ Naps2/            silnik NAPS2.Sdk (TWAIN, WIA)
│  │  │  └─ Virtual/          wirtualny skaner do testów
│  │  ├─ Imaging/             kodowanie obrazów
│  │  └─ Logging/             dziennik
│  └─ test/PaperIo.Host.Tests/
├─ protocol_fixtures/         przykładowe komunikaty protokołu
├─ windows/
│  └─ CMakeLists.txt          buduje i dołącza program pomocniczy
├─ test/                      testy Darta
├─ example/                   aplikacja przykładowa
└─ tool/                      skrypty pomocnicze
```

## Część w Darcie: `lib/`

Aplikacja importuje wyłącznie `lib/paper_io.dart`. Ten plik udostępnia publiczne
API i wspólny model. Wszystko w `lib/src/` poza tym, co on udostępnia, jest
wewnętrzne.

| Folder | Odpowiedzialność |
|---|---|
| `src/api/` | To, czego używa aplikacja: lista skanerów, odczyt możliwości, uruchomienie skanu, zadanie skanowania. |
| `src/model/` | Wspólny model: urządzenie, możliwości, ustawienia skanu, strona, błąd. Zapis i odczyt zestawu ustawień. |
| `src/client/` | Uruchamianie programu pomocniczego, pilnowanie go, zamiana jego awarii na zwykły błąd. |
| `src/protocol/` | Komunikaty, ich kodowanie i dekodowanie, numer wersji protokołu. |

Zasady zależności:

- `model/` nie zależy od żadnego innego folderu.
- `protocol/` zależy tylko od `model/`.
- `client/` zależy od `protocol/` i `model/`.
- `api/` zależy od `client/` i `model/`.
- Jedynym śladem technologii w kodzie Darta jest oznaczenie przy urządzeniu
  (TWAIN albo WIA). Poza nim żaden folder nie zawiera pojęć specyficznych dla
  TWAIN, WIA ani NAPS2.

## Program pomocniczy: `host/`

Projekt C# budujący `paper_io_host.exe`.

| Folder | Odpowiedzialność |
|---|---|
| `Protocol/` | Odbieranie żądań i wysyłanie odpowiedzi, zdarzeń i danych obrazu. |
| `Engines/` | Wspólny interfejs silnika skanowania. Reszta programu zna tylko ten interfejs. |
| `Engines/Naps2/` | Silnik oparty na NAPS2.Sdk. Jedyne miejsce, które używa tej biblioteki. Tu trafia wszystko, co opisują [twain.md](twain.md) i [wia.md](wia.md). |
| `Engines/Virtual/` | Wirtualny skaner: zwraca przygotowane obrazy i symuluje błędy. |
| `Imaging/` | Kodowanie obrazu do formatu wybranego przez aplikację, zapis do pliku. |
| `Logging/` | Dziennik programu pomocniczego. |
| `test/PaperIo.Host.Tests/` | Testy programu pomocniczego. |

Kolejny silnik, na przykład dla SDK producenta skanera, to nowy folder w
`Engines/` obok `Naps2/`.

## Wspólne przykłady protokołu: `protocol_fixtures/`

Protokół jest zapisany dwa razy: w Darcie (`lib/src/protocol/`) i w C#
(`host/.../Protocol/`). Folder `protocol_fixtures/` zawiera przykładowe
komunikaty. Testy obu stron sprawdzają, że każdy przykład potrafią odczytać i
zapisać tak samo. Dzięki temu zmiana protokołu tylko po jednej stronie jest
wykrywana przez testy.

## Część dla Windows: `windows/`

Zawiera tylko `CMakeLists.txt`. Nie ma tu kodu C++: w procesie aplikacji działa
wyłącznie Dart. Plik odpowiada za zbudowanie programu pomocniczego i dołączenie
go do aplikacji.

## Co znika z szablonu

`paper_io` powstał z szablonu pluginu Fluttera opartego na method channel. Ta
architektura z niego nie korzysta, więc do usunięcia są:

- `lib/paper_io_method_channel.dart`,
- `lib/paper_io_platform_interface.dart`,
- pliki C++ w `windows/` (`paper_io_plugin.cpp`, `paper_io_plugin.h`,
  `paper_io_plugin_c_api.cpp`, folder `include/`, folder `test/`),
- testy szablonu w `test/` i `example/integration_test/`.

## Budowanie programu pomocniczego

**Program pomocniczy jest budowany razem z aplikacją.** Gdy aplikacja jest
budowana przez `flutter build windows` albo `flutter run`, `CMakeLists.txt`
pluginu wywołuje budowanie projektu C# (`dotnet publish`).

Skutki tej decyzji:

- Kod programu pomocniczego i plik wykonywalny są zawsze zgodne.
- W repozytorium nie ma plików binarnych.
- **Maszyna budująca aplikację musi mieć .NET SDK.** Dotyczy to komputera
  programisty i CI każdej aplikacji używającej `paper_io`.

Przy publikacji `paper_io` wymóg .NET SDK byłby barierą dla innych użytkowników.
Można wtedy przejść na gotowe pliki programu pomocniczego pobierane przy
budowaniu.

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

- Program pomocniczy ma własny podfolder. To około 180 plików, które nie
  powinny mieszać się z plikami aplikacji.
- `NAPS2.Worker.exe` leży w tym samym folderze co `paper_io_host.exe`, bo tam
  szuka go NAPS2.Sdk.
- Biblioteka NAPS2.Sdk pozostaje osobnym plikiem, czego wymaga jej licencja.
- Klient w Darcie odnajduje program pomocniczy względem położenia pliku exe
  aplikacji.

## Testy

| Gdzie | Co sprawdza | Czy potrzebuje skanera |
|---|---|---|
| `test/` | model, protokół i klient po stronie Darta | nie |
| `host/test/` | protokół i logikę programu pomocniczego | nie |
| testy integracyjne w `example/` | całą drogę od API do programu pomocniczego, na wirtualnym skanerze | nie |
| aplikacja `example/` uruchamiana ręcznie | skanowanie na prawdziwym urządzeniu | tak |

## Repozytorium

- `paper_io` ma własne repozytorium gita.
- W trakcie prac nad pluginem Capturo używa go jako zależności przez ścieżkę.
  Docelowo Capturo przypina go do konkretnego commita, tak jak pozostałe swoje
  zależności.
- Wyniki budowania projektu C# (foldery `bin/` i `obj/` w `host/`) nie trafiają
  do repozytorium.

## Otwarte kwestie

- **Reguła instalacji w CMake.** Standardowy mechanizm Fluttera kopiuje pliki
  pluginu płasko, obok pliku exe aplikacji. Podfolder `paper_io_host/` wymaga
  własnej reguły instalacji. Nie zostało to jeszcze uruchomione.
- **Deklaracja pluginu w `pubspec.yaml`.** Plugin nie ma klasy natywnej, a mimo
  to Flutter musi uruchomić jego `CMakeLists.txt`. Sposób deklaracji jest do
  sprawdzenia.
- **.NET SDK w CI Capturo.** Do potwierdzenia, że jest dostępny na maszynie
  budującej.
- **Czas budowania.** Do sprawdzenia, ile budowanie projektu C# dodaje do
  budowania aplikacji.
