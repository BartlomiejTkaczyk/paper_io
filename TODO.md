# TODO

## 1. Test programu pomocniczego na fizycznym skanerze

Program pomocniczy skanował dotąd tylko przez programowe sterowniki TWAIN.
Nie ma jeszcze udanego skanu przez WIA, przez 64-bitowy sterownik TWAIN
ani z prawdziwego podajnika. Test robimy przed napisaniem klienta w Darcie,
narzędziem `tool/host_probe.py`.

Przygotowanie:

```
dotnet build host/PaperIo.Host.sln
python tool/host_probe.py list
```

Strony trafiają do folderu `scan-out/`, dziennik do `host_probe.log`.

Do sprawdzenia, osobno dla TWAIN i dla WIA, jeśli skaner ma oba sterowniki:

- [ ] `list` pokazuje skaner.
- [ ] `caps <id>` zwraca źródła papieru, rozdzielczości, tryby koloru
      i obszar skanowania.
- [ ] Skan z szyby: `scan <id>`. Obraz jest poprawny i ma zadaną
      rozdzielczość.
- [ ] Skan z podajnika, kilka kartek: `scan <id> --source feeder`. Są
      wszystkie strony, w dobrej kolejności.
- [ ] Skan dwustronny, jeśli skaner go ma: `scan <id> --source duplex`.
- [ ] Tryby koloru: `--mode grayscale` i `--mode blackAndWhite` dają obraz
      w zadanym trybie.
- [ ] Pusty podajnik kończy się błędem `noPaper`.
- [ ] Anulowanie w trakcie skanu: `scan <id> --source feeder --cancel-after 2`.
      Skaner się zatrzymuje, a kolejny skan działa.
- [ ] Wyłączenie skanera lub odłączenie kabla w trakcie skanu kończy się
      błędem, a program pomocniczy działa dalej.
- [ ] Okno sterownika: `scan <id> --driver-ui`.
- [ ] 64-bitowy sterownik TWAIN, jeśli jest zainstalowany:
      `--prefer-twain64 scan <id>`.

Przy każdym niepowodzeniu zapisać model skanera, polecenie i fragment
`host_probe.log`.

## 2. Klient w Darcie w `lib/`

Praca jest podzielona na cztery kroki. Po każdym kroku jest przegląd
i osobny commit, dopiero potem zaczyna się następny.

- [x] **Krok 1. Model i kształt API.** Cały `lib/src/model/` z testem
      ustawień. `lib/src/api/` jako sygnatury z opisami, bez działania.
      Przykład użycia w `example/`. Usunięcie plików szablonu z `lib/`
      i `test/`.
- [x] **Krok 2. Protokół.** `lib/src/protocol/` i testy, w tym na wspólnych
      plikach z `protocol_fixtures/`.
- [x] **Krok 3. Klient.** `lib/src/client/` i testy na podstawionym
      procesie: awaria w trakcie skanu, brak odpowiedzi, ponowny start.
      `PaperIoOptions.idleTimeout` idzie do `hello` jako pełne sekundy
      zaokrąglone w górę (500 ms to 1 s), bo `0` w protokole oznacza brak
      limitu bezczynności.
- [x] **Krok 4. Spięcie API.** Sygnatury z kroku 1 dostają działanie.
      Pierwszy skan z Darta na wirtualnym skanerze. `PaperIo` obsługuje
      folder skanów (`ScanFolder`): `removeDeadSessions()` przy utworzeniu
      `PaperIo`, `open()` przy pierwszym skanie, potem `removeExpired()`
      i `removeDeadSessions()` zegarem co godzinę
      (`ScanFolder.cleanupInterval`), `close()` w `dispose()`. `PaperIoOptions.pageLifetime` trafia do `ScanFolder`,
      a `ScanFolder.directory` do żądania `startScan`. Czas życia strony
      liczy się od końca skanu: `removeExpired()` nie działa w trakcie
      skanu, a na końcu skanu `ScanFolder.scanEnded()` zapamiętuje
      w pamięci czas tego końca. Wiek pliku liczy się od pierwszego końca
      skanu, który nastąpił po zapisie pliku. Samych plików nie rusza.
      Ścieżka strony podana przez program pomocniczy musi wskazywać plik
      bezpośrednio w folderze skanu. Sprawdza to klient (`isFileIn`
      w `lib/src/client/host_connection.dart`): inna ścieżka łamie
      protokół, więc program pomocniczy jest zamykany, a skan kończy się
      błędem `driverFailure`. Takiego pliku plugin nie przekazuje
      aplikacji i nie usuwa.

Pliki C++ w `windows/` i wpis `pluginClass` w `pubspec.yaml` zostają do
czasu budowania programu pomocniczego przez CMake.

## 3. Test całego API w Darcie na prawdziwym programie pomocniczym

Odłożone przy planowaniu klienta w Darcie i zrobione po kroku 4
z punktu 2, bez czekania na budowanie przez CMake.

- [x] `test/host/paper_io_host_test.dart` uruchamia `paper_io_host.exe`
      z `host/src/PaperIo.Host/bin/` z wirtualnym skanerem i sprawdza całą
      drogę od API do programu pomocniczego: listę skanerów, możliwości,
      skan, ponowny skan po błędzie (zacięcie papieru), anulowanie, pusty
      podajnik, nieistniejący skaner, ustawienie spoza możliwości skanera,
      awarię procesu w trakcie skanu i `dispose()` w trakcie skanu.
- [x] Test ma się pomijać, gdy plik exe nie jest zbudowany.
- [x] Dopisać ten test do tabeli testów w `docs/project_structure.md`.

Test samego protokołu na prawdziwym programie już jest:
`test/host/host_process_test.dart`. Szukanie pliku exe i sprawdzenie, czy
jest zbudowany, ma `test/host/real_host.dart`.
