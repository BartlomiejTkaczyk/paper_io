# Protokół

Protokół łączy klienta w Darcie z programem pomocniczym `paper_io_host.exe`
zgodnie z [architekturą](architecture.md#komunikacja-i-cykl-życia). Opisuje
wersję **1**. Przykład każdego komunikatu leży w `protocol_fixtures/`
i jest sprawdzany testami po obu stronach. Plik `names.json` w tym folderze
wymienia wszystkie nazwy używane w komunikatach.

Klient w Darcie nie używa całego protokołu. Zawsze zamawia odbiór przez
pliki we własnym [folderze skanów](architecture.md#folder-skanów) i nie
wysyła `tempDir`. [Odbiór w pamięci](#odbiór-w-pamięci) pozostaje dostępny
dla innych klientów, np. `tool/host_probe.py`.

## Ramka

Klient pisze na standardowe wejście programu, program odpowiada na
standardowym wyjściu. Każdy komunikat to jedna ramka.

| Pole | Rozmiar | Znaczenie |
|---|---|---|
| długość | 4 bajty, little-endian | liczba bajtów treści |
| rodzaj | 1 bajt | `1` = JSON w UTF-8, `2` = dane binarne |
| treść | „długość” bajtów | komunikat albo dane obrazu |

Ramka JSON ma najwyżej 1 MiB i zawiera dokładnie jeden obiekt; dane za nim
dają `invalidRequest`. Ramki binarne wysyła tylko program pomocniczy.
Nieznany rodzaj ramki, za długa ramka JSON lub strumień urwany w środku ramki
kończą program pomocniczy.

## Komunikaty

- **Żądanie** klienta: `{"id": 7, "method": "...", "params": {...}}`.
  `id` jest liczbą całkowitą nadawaną przez klienta.
- **Odpowiedź** programu: `{"id": 7, "result": {...}}` albo
  `{"id": 7, "error": {"category": "...", "message": "..."}}`.
  Gdy żądania nie da się odczytać, `id` ma wartość `null`.
- **Zdarzenie** programu: `{"event": "...", "scanId": 1, ...}`.
  Zdarzenia dotyczą tylko skanu.

Pole nieobecne i pole o wartości `null` znaczą to samo. Nieznane pola są
pomijane. Opisy błędów (`message`) są po angielsku i służą diagnostyce.

Liczby całkowite mieszczą się w 32 bitach ze znakiem, czyli nie przekraczają
2 147 483 647. Wyjątkiem są `parentWindow` i `byteLength`, które mieszczą się
w 64 bitach. Liczba spoza zakresu w żądaniu daje `invalidRequest`, a gdy jest
nią `id`, odpowiedź ma `id` o wartości `null`.

## Żądania

Pierwszym żądaniem musi być `hello`. Wcześniej program przyjmuje tylko
`ping` i `shutdown`.

### hello

| Parametr | Wymagany | Znaczenie |
|---|---|---|
| `protocolVersion` | tak | wersja protokołu klienta |
| `logFile` | nie | plik [dziennika](architecture.md#diagnostyka-i-testy-bez-sprzętu) |
| `tempDir` | nie | folder na [pliki tymczasowe](#odbiór-w-pamięci); domyślnie `paper_io_host` w systemowym folderze tymczasowym |
| `idleTimeoutSeconds` | nie | czas bezczynności, po którym program się zamyka, liczony od wysłania ostatnich danych; domyślnie 300, `0` wyłącza |
| `parentProcessId` | nie | proces aplikacji, liczba dodatnia; program zamyka się, gdy ten proces zniknie |

Wynik: `{"protocolVersion": 1, "hostVersion": "0.1.0"}`. Przy innej wersji
protokołu program odpowiada błędem `versionMismatch` i kończy pracę.
Ujemny `idleTimeoutSeconds`, niedodatni `parentProcessId` lub folder
tymczasowy, którego nie da się użyć, dają `invalidRequest`. Program działa
dalej i przyjmuje kolejne `hello`.

Program zamyka się także po zamknięciu jego standardowego wejścia.
Bezczynność oznacza brak żądań i brak trwającego skanu.

### ping

Bez parametrów, wynik `{}`. Pozwala sprawdzić, czy program odpowiada.
Liczy się jak każde żądanie, więc odsuwa zamknięcie po bezczynności. Klient
wysyła `ping` dlatego tylko wtedy, gdy czeka na odpowiedź lub na koniec skanu.

### Limity czasu

Odpowiedź na `ping` potwierdza działanie pętli komunikacji. Host osobno
nadzoruje operacje od chwili przekazania ich do silnika.

| Operacja | Domyślny limit |
|---|---|
| `listDevices` | 20 s dla każdego źródła: TWAIN x86, TWAIN x64, WIA |
| `getCapabilities`, także przed skanem | 30 s na odczyt, do tego do 20 s na odszukanie identyfikatora TWAIN |
| Skan bez okna sterownika | 120 s bez wzrostu postępu ani nowej strony |
| Oczekiwanie na zatrzymanie po anulowaniu | 5 s |

Postęp to część bieżącej strony, którą sterownik już odczytał. Program
pomocniczy używa go tylko do tego limitu, żeby odróżnić wolno skanowaną
stronę od zawieszonego skanu, i nie przesyła go klientowi.

Źródło, które nie poda listy w swoim czasie, jest pomijane jak nieudane:
wynik zawiera urządzenia pozostałych źródeł. Dopiero gdy nie odpowie żadne,
`listDevices` kończy się błędem `driverFailure`.

Po przekroczeniu czasu innej operacji host zleca anulowanie i zgłasza
`driverFailure`. Przy przekroczeniu progu pamięci zgłasza `outOfResources`.
Przy anulowaniu przez klienta zachowuje kategorię `cancelled`. Jeśli sterownik
nie reaguje przez 5 s, host próbuje wysłać wynik i kończy proces z kodem 4,
także gdy zatrzymanie zaczęło się z innego powodu, np. przez `shutdown`.
Klient powinien odczytać pozostałe dane z potoku do końca, a kolejną
operację rozpocząć w nowym procesie. Utrata połączenia bez wyniku oznacza
awarię. Nie należy automatycznie powtarzać przerwanego skanu.

Program, który zaczął się zamykać albo porzucił sterownik, nie odpowiada już
na `listDevices`, `getCapabilities` i `startScan`. Gdy program kończy się
potem kodem 0 lub 4, klient wysyła `listDevices` i `getCapabilities` jeszcze
raz, do nowego procesu. `startScan` bez odpowiedzi zgłasza jako awarię.

### listDevices

Bez parametrów. Wynik:

```json
{"devices": [{"id": "twain:Example Scanner", "name": "Example Scanner", "technology": "twain"}]}
```

`technology` to `twain` albo `wia`. Identyfikator jest nieprzezroczysty
dla aplikacji i można go zapisać. Jedna niedziałająca technologia nie
ukrywa skanerów drugiej.

### getCapabilities

Parametr: `deviceId`, niepusty. Pusty daje `invalidRequest`. Wynik zawiera
`manufacturer`, `model`, `serialNumber`,
`paperSources` oraz obiekty `flatbed`, `feeder` i `duplex`, każdy z polami
`resolutions`, `colorModes` i `maxScanArea` (`widthMm`, `heightMm`).

**`null` oznacza „nieznane”, nie „brak obsługi”**, zgodnie z zasadą
[nieznanych możliwości](architecture.md#ustawienia-skanu). `duplex` równe
`null` przy dupleksie na liście `paperSources` oznacza możliwości podajnika.

Wynik podaje to, co zgłosił sterownik, także wartości, których
[`startScan`](#startscan) nie przyjmie: rozdzielczość powyżej 9600 DPI
albo obszar skanu o boku dłuższym niż 5000 mm, jak w podajnikach na
kilkumetrowe arkusze. Klient w Darcie pomija takie rozdzielczości, a gdy
żadna nie zostaje, traktuje listę jako nieznaną. Zbyt długi bok obszaru
skraca do 5000 mm. Wszystko, co aplikacja widzi w możliwościach skanera,
da się więc zamówić.

### startScan

| Parametr | Wymagany | Znaczenie |
|---|---|---|
| `deviceId` | tak | skaner |
| `useDriverUi` | nie | `true` pokazuje [okno sterownika](architecture.md#okno-sterownika); domyślnie `false` |
| `parentWindow` | nie | uchwyt okna aplikacji (liczba), rodzic okna sterownika |
| `settings` | bez okna sterownika | ustawienia skanu, tabela niżej |
| `output` | tak | format i sposób odbioru, tabela niżej |

| Pole `settings` | Wymagane | Wartości |
|---|---|---|
| `paperSource` | tak | `flatbed`, `feeder`, `duplex` |
| `resolution` | tak | DPI, 1–9600 |
| `colorMode` | tak | `color`, `grayscale`, `blackAndWhite` |
| `pageSize` | tak | `{"widthMm": 210, "heightMm": 297}`; każdy bok większy od 0 i najwyżej 5000 mm |
| `brightness`, `contrast` | nie | −1000…1000, domyślnie 0 |
| `unsupportedResolution` | nie | `reject` (domyślnie) albo `nearest` |
| `oversizedPage` | nie | `reject` (domyślnie) albo `clip` |

| Pole `output` | Wymagane | Wartości |
|---|---|---|
| `delivery` | tak | `file` albo `memory` |
| `format` | tak | `png`, `jpeg`, `tiff`, `bmp` |
| `jpegQuality` | nie | 1–100, domyślnie 90 |
| `directory` | dla `file` | bezwzględna ścieżka folderu; program tworzy go w razie potrzeby |
| `fileNamePrefix` | nie | początek nazw plików, domyślnie `page` |

Wynik `{"scanId": 1}` przychodzi od razu. Dalszy przebieg opisują
[zdarzenia](#zdarzenia).

- Pusty `deviceId`, wartości poza zakresem, brak folderu przy `file`, folder
  podany ścieżką względną (także `C:folder`) lub drugi skan w trakcie
  pierwszego dają odpowiedź z błędem `invalidRequest`. Skan się nie zaczyna.
- Ustawienie, którego skaner nie obsługuje, daje zdarzenie `error`
  z kategorią `unsupportedSetting`, bo wymaga odczytu możliwości skanera.
- Przy `nearest` program wybiera najbliższą rozdzielczość z listy skanera,
  a przy dwóch równie bliskich niższą. Przy `clip` zmniejsza format do
  obszaru skanu.
- `listDevices` i `getCapabilities` w trakcie skanu dają `invalidRequest`.

### cancelScan

Parametr: `scanId`. Wynik `{}` przychodzi od razu, także dla skanu już
zakończonego. Skan kończy się zdarzeniem `error` z kategorią `cancelled`,
gdy sterownik przerwie pracę lub upłynie [limit zatrzymania](#limity-czasu).

### shutdown

Bez parametrów. Program odpowiada `{}`, anuluje trwający skan i kończy pracę.

## Zdarzenia

Każdy skan kończy się dokładnie jednym zdarzeniem `finished` albo `error`,
także gdy `shutdown` przyjdzie, zanim skan się zaczął.
Po nim nie przychodzi nic więcej dla tego `scanId`.

| Zdarzenie | Pola | Znaczenie |
|---|---|---|
| `page` | `index`, `width`, `height`, `dpiX`, `dpiY`, `colorMode`, `format` oraz `path` albo `byteLength` | gotowa strona |
| `finished` | `pageCount` | koniec skanu |
| `error` | `category`, `message`, `pageCount` | skan przerwany; dostarczone strony pozostają ważne |

Strony mają `index` od 0 i przychodzą w kolejności skanowania.

- **Odbiór przez pliki:** `path` wskazuje gotowy plik w folderze aplikacji.
- **Odbiór w pamięci:** `byteLength` podaje rozmiar, a **zaraz po zdarzeniu
  następuje jedna ramka binarna** z zakodowanym obrazem.

`width`, `height`, `dpiX`, `dpiY` i `colorMode` opisują faktyczny obraz,
nie żądanie. Tryb koloru wynika z obrazu: 1 bit to `blackAndWhite`, 8 bitów
w odcieniach szarości to `grayscale`, reszta to `color`. Skan zamówiony jako
kolorowy pozostaje kolorowy niezależnie od treści strony.

### Odbiór w pamięci

Także przy odbiorze w pamięci program najpierw zapisuje zakodowaną stronę
na dysku, w pliku tymczasowym, i z niego przesyła dane. Gdy klient wolno
odbiera dane, strony czekają na dysku.

Program używa folderu z `tempDir` lub domyślnie własnego podfolderu
w systemowym folderze tymczasowym. Usuwa plik po dostarczeniu strony,
pozostałe pliki po zakończeniu lub anulowaniu skanu, a pozostałości po awarii
przy następnym starcie. Usuwa tylko foldery o nazwie, którą sam nadaje
(`host-<pid>-<8 znaków hex>`); taki folder bez pliku blokady usuwa tylko
wtedy, gdy jest pusty. Dzięki temu wskazany folder może zawierać także inne
dane.

Klient potrzebuje pamięci na wszystkie strony, które zachowuje. Bez kompresji
kolorowa strona A4 w 300 DPI zajmuje około 26 MB.

## Kategorie błędów

Kategorie z [tabeli błędów](architecture.md#błędy) mają w protokole nazwy:
`noPaper`, `paperJam`, `deviceUnavailable`, `deviceBusy`, `coverOpen`,
`warmingUp`, `communication`, `unsupportedSetting`, `driverFailure`,
`outOfResources`, `cancelled`, `unknown`.

Tylko w odpowiedziach występują dwie kategorie protokołu: `invalidRequest`
(błędne żądanie) i `versionMismatch`.

## Obrazy

| Format | Kolor i szarość | Czarno-biały |
|---|---|---|
| `png` | bezstratnie | 1 bit na piksel |
| `jpeg` | stratnie, jakość z `jpegQuality` | stratnie |
| `tiff` | bezstratnie, kompresja LZW | 1 bit na piksel, kompresja CCITT G4 |
| `bmp` | bez kompresji | 1 bit na piksel |

Każdy plik zawiera jedną stronę i zapisaną rozdzielczość. Rozszerzenia
plików to `.png`, `.jpg`, `.tif` i `.bmp`. Strona w odcieniach szarości ma
w PNG, TIFF i BMP 8 bitów na piksel z paletą szarości, a w JPEG szare
piksele w trzech składowych.

Nazwa pliku to `<prefiks>-<czas rozpoczęcia skanu UTC>-<numer strony>.<rozszerzenie>`,
np. `page-20261221T101500123-0001.png`. Nazwy sortują się w kolejności
skanowania. Program nigdy nie nadpisuje istniejącego pliku.

## Zmiany protokołu

Zmiana niezgodna wstecz podnosi numer wersji. Klient i program pomocniczy
są budowane razem, więc obsługują tylko jedną, wspólną wersję.
