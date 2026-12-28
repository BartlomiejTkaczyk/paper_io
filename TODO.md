# TODO

## 1. Test pakowania programu pomocniczego z aplikacją

Żaden test nie sprawdza, że zbudowana aplikacja Windows znajduje i uruchamia
dołączony `paper_io_host.exe`. Test `PaperIo` na prawdziwym programie
(`test/host/paper_io_host_test.dart`) podaje ścieżkę przez `hostExecutable`,
a `test/client/host_locator_test.dart` sprawdza samą ścieżkę. Oba przejdą
także wtedy, gdy program nie trafi do folderu aplikacji.

Test nie przejdzie, dopóki nie ma reguły instalacji: `windows/CMakeLists.txt`
to nadal szablon Fluttera i nie kopiuje `paper_io_host/` obok pliku exe
aplikacji. To otwarta kwestia z `docs/project_structure.md`.

- [ ] Reguła instalacji CMake dla `paper_io_host/`.
- [ ] Test w `example/integration_test/`: `PaperIo` z
      `hostArguments: ['--engine=virtual']` i bez `hostExecutable`;
      `listDevices()` zwraca `virtual-duplex`. Bez skanu, chodzi tylko
      o znalezienie i uruchomienie programu.
- [ ] Trzeci krok w `tool/test.ps1`: `flutter test` w folderze głównym nie
      uruchamia testów z `example/`, a ten wymaga zbudowania aplikacji.
- [ ] Tabela testów w `docs/project_structure.md` wymienia już testy
      integracyjne w `example/`, których jeszcze nie ma.
