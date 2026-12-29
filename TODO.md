# TODO

## Rozbudowa przykładu i jego testów

Przykład w `example/` ma pozwalać sprawdzić plugin bez skanera, na
wirtualnych skanerach z `example/virtual_scenario.json`. Najpierw testy,
żeby kroki 4 i 5 powstawały już z pokryciem. Po każdym kroku są testy
i przegląd przed commitem.

### 1. Stały test całej drogi na wirtualnych skanerach

- [x] `example/integration_test/virtual_scanners_test.dart`: prawdziwa
      aplikacja i prawdziwy program pomocniczy w trybie
      `--engine=naps2+virtual`.
- [x] Sprawdza listę z pozycjami `(virtual)`, wynik każdego wirtualnego
      skanera, skan po awarii sterownika i strony w wybranym trybie koloru.
- [x] Ścieżki dostaje tymi samymi przełącznikami co aplikacja. Bez nich jest
      pomijany z podaniem powodu.

### 2. Jedno polecenie na wszystkie testy

- [x] `tool/test.ps1` uruchamia na końcu testy integracyjne przykładu, każdy
      plik osobnym wywołaniem: z kilkoma plikami naraz `flutter test`
      uruchamia przykład tylko dla pierwszego.
- [x] `docs/project_structure.md` opisuje testy przykładu tak, jak działają.

### 3. Testy rzeczy dodanych bez pokrycia

- [x] Zamknięcie okna podczas startu programu pomocniczego: dwa przypadki
      w `scan_flow_test.dart`, na atrapie.
- [x] Sprzątanie folderów podglądu: `example/test/preview_storage_test.dart`.
      `PreviewStorage` dostaje folder z zewnątrz.
- [x] Ustalone, dlaczego folder podglądu zostaje, gdy okno zamyka się tuż po
      nadejściu strony: plik strony jest jeszcze wczytywany do podglądu,
      więc usunięcie kończy się błędem 32 (plik w użyciu). Dla strony 7,5 MB
      trwa to do ok. 0,1 s.
- [x] Przy zamykaniu okna usuwanie folderu w użyciu jest ponawiane przez
      najwyżej sekundę. Co zostanie mimo to, usuwa następne uruchomienie.

### 4. Anulowanie skanu

- [x] Przycisk „Cancel” widoczny podczas skanowania. Strony odebrane
      wcześniej zostają w podglądzie.
- [x] Wirtualny skaner, który zawiesza się po pierwszej stronie i nie
      reaguje na anulowanie.
- [x] Testy: anulowanie na atrapie, anulowanie wolnego skanu i anulowanie
      zawieszonego, po którym działa kolejny skan.

### 5. Faktyczny tryb koloru strony

- [ ] Opis pod podglądem pokazuje tryb, w którym strona przyszła.
- [ ] Wirtualny skaner, który ignoruje żądany tryb.
- [ ] Asercja w teście z kroku 1.

### Poza planem, do osobnej decyzji

- Wybór źródła papieru i rozdzielczości w oknie przykładu.
- Dołączanie programu pomocniczego przez `windows/CMakeLists.txt`, żeby
  wystarczało samo `flutter run`
  ([opis](docs/project_structure.md#budowanie-programu-pomocniczego)).
- Skan z oknem sterownika.
