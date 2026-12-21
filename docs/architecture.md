# Architektura

Ten dokument opisuje, z jakich części składa się `paper_io` i jak one ze sobą
współpracują. Zawiera decyzje wspólne dla wszystkich technologii skanowania.
Cele, którym te decyzje służą, opisuje [goals.md](goals.md).

## Najważniejsze decyzje

1. **Sterowniki skanerów działają poza procesem aplikacji**, w osobnym programie
   pomocniczym `paper_io_host.exe`.
2. **W procesie aplikacji działa wyłącznie kod w Darcie.** Plugin nie ładuje do
   aplikacji żadnej biblioteki natywnej.
3. **Silnikiem skanowania jest biblioteka NAPS2.Sdk**, schowana wewnątrz
   programu pomocniczego. Aplikacja i API w Darcie nic o niej nie wiedzą.
4. **Aplikacja widzi jeden wspólny model** (urządzenie, możliwości, ustawienia,
   zadanie skanowania, błędy), niezależny od technologii i od silnika.

## Obraz całości

```
┌──────────────── proces aplikacji ────────────────┐
│                                                  │
│  Aplikacja (np. Capturo)                         │
│        │  wywołania Darta                        │
│        ▼                                         │
│  paper_io: publiczne API                         │
│        │                                         │
│        ▼                                         │
│  paper_io: klient programu pomocniczego          │
│                                                  │
└────────┬─────────────────────────────────────────┘
         │  komunikaty przez standardowe wejście i wyjście
         ▼
┌──────────────── osobny proces ───────────────────┐
│                                                  │
│  paper_io_host.exe                               │
│        │                                         │
│        ▼                                         │
│  silnik skanowania (NAPS2.Sdk)                   │
│        │                                         │
│        ▼                                         │
│  sterowniki TWAIN i WIA  ──────►  skaner         │
│                                                  │
└──────────────────────────────────────────────────┘
```

Jeśli sterownik zawiedzie, ginie co najwyżej proces pomocniczy. Aplikacja
działa dalej i dostaje zwykły błąd.

## Części

### Publiczne API (Dart)

To jedyna część, której używa aplikacja. Pozwala:

- pobrać listę skanerów,
- sprawdzić, co wybrany skaner potrafi,
- uruchomić skan z wybranymi ustawieniami,
- odbierać strony i postęp,
- anulować skan.

API posługuje się wyłącznie wspólnym modelem. Jedynym śladem technologii jest
oznaczenie przy urządzeniu (TWAIN albo WIA), potrzebne aplikacji do wyboru
preferowanej technologii. Poza nim API nie zawiera pojęć specyficznych dla
TWAIN, WIA ani NAPS2.

### Klient programu pomocniczego (Dart)

Część wewnętrzna, niewidoczna dla aplikacji. Odpowiada za:

- uruchamianie programu pomocniczego i pilnowanie, czy żyje i odpowiada,
- zamianę wywołań API na komunikaty i odpowiedzi na wyniki,
- zamianę awarii programu pomocniczego na zwykły błąd dla aplikacji.

### Program pomocniczy (`paper_io_host.exe`)

Osobny program w C#, uruchamiany przez plugin. Nie ma okna i nie jest
uruchamiany przez użytkownika. Odpowiada za:

- przyjmowanie komunikatów od klienta,
- prowadzenie skanu przez silnik,
- kodowanie obrazów do wybranego formatu,
- odsyłanie stron, postępu i błędów.

Program jest budowany razem z aplikacją, co opisuje
[project_structure.md](project_structure.md). Jest 64-bitowy i działa na .NET
Framework 4.6.2. Windows 10 i 11 mają wbudowany .NET Framework 4.8, więc
użytkownik niczego nie doinstalowuje.

### Silnik skanowania

Silnik to część programu pomocniczego, która faktycznie rozmawia ze
sterownikami. Obecnie jest nim NAPS2.Sdk, która obsługuje TWAIN i WIA.

Silnik jest schowany za wewnętrznym interfejsem programu pomocniczego. Dzięki
temu można:

- wymienić NAPS2.Sdk na własną implementację bez zmian w API i w aplikacji,
- dodać obok kolejny silnik, na przykład dla SDK producenta skanera,
- podstawić wirtualny skaner na potrzeby testów.

## Wspólny model

Pojęcia, którymi posługuje się API i komunikacja z programem pomocniczym:

- **Urządzenie**: skaner widoczny przez konkretną technologię. Ma
  identyfikator, nazwę i oznaczenie technologii (TWAIN albo WIA).
- **Możliwości urządzenia**: dostępne źródła papieru (szyba, podajnik, dupleks)
  oraz, osobno dla każdego źródła, obsługiwane rozdzielczości, tryby koloru i
  maksymalny obszar skanu. Do tego dane urządzenia: producent, model i numer
  seryjny, o ile technologia je podaje.
- **Ustawienia skanu**: wybór aplikacji: źródło papieru, rozdzielczość, tryb
  koloru, format kartki, jasność, kontrast, sposób odbioru obrazu, format
  obrazu, tryb dostarczania stron oraz dwie flagi: co zrobić przy
  nieobsługiwanej rozdzielczości i co zrobić przy formacie kartki większym niż
  obszar skanu. Zestaw ustawień da się zapisać i wczytać.
- **Zadanie skanowania**: jeden uruchomiony skan. Zgłasza zdarzenia: strona
  gotowa, postęp, zakończono, błąd. Da się je anulować.
- **Strona**: obraz jednej strony razem z jej faktycznymi parametrami:
  rozdzielczością, wymiarami i trybem koloru.
- **Błąd**: kategoria błędu i opis. Kategorie opisuje sekcja „Błędy”.

Jak poszczególne technologie mapują się na ten model, opisują osobne
dokumenty: [twain.md](twain.md) i [wia.md](wia.md).

## Ustawienie, którego skaner nie obsługuje

Aplikacja może poprosić o coś, czego skaner nie potrafi. Dla dwóch ustawień
aplikacja sama wybiera przy każdym skanie, co ma się wtedy stać. Każde z nich
ma własną flagę, a flagi są od siebie niezależne.

### Flaga rozdzielczości

Dotyczy sytuacji, gdy skaner nie ma żądanej rozdzielczości, na przykład
aplikacja prosi o 300 DPI, a skaner oferuje 200 i 400.

- **Odmowa** (domyślnie). Skan się nie zaczyna, a aplikacja dostaje błąd
  kategorii „ustawienie nieobsługiwane”.
- **Najbliższa wartość.** Skan się odbywa z rozdzielczością najbliższą żądanej.

### Flaga formatu kartki

Format kartki to obszar, o którego zeskanowanie prosi aplikacja, na przykład
A4. Skaner zgłasza w swoich możliwościach maksymalny obszar skanu. Flaga
dotyczy sytuacji, gdy zadany format jest większy niż ten obszar, na przykład
aplikacja prosi o A3, a skaner skanuje najwyżej A4.

- **Odmowa** (domyślnie). Skan się nie zaczyna, a aplikacja dostaje błąd
  kategorii „ustawienie nieobsługiwane”.
- **Przycięcie.** Skan się odbywa z formatem zmniejszonym do maksymalnego
  obszaru skanu. Przycięcia dokonuje program pomocniczy przed skanem, tak samo
  dla każdej technologii.

Porównanie formatu z obszarem skanu ma małą tolerancję. Skaner może przez
zaokrąglenia zgłosić obszar minimalnie mniejszy niż standardowy format i bez
tolerancji poprawny skan byłby odrzucany.

**Plugin nie mierzy fizycznej kartki.** Porównuje tylko format zadany przez
aplikację z obszarem zgłoszonym przez skaner. Nie wykryje więc, że:

- kartka w skanerze jest większa niż zadany format: skaner zeskanuje tylko
  zadany obszar, a reszta kartki przepadnie bez sygnału,
- kartka w skanerze jest mniejsza niż zadany format: obraz będzie miał zadany
  rozmiar, z pustym marginesem.

### Zasady wspólne

- **Każda strona niesie faktyczne parametry**: rozdzielczość, wymiary i tryb
  koloru odczytane z obrazu. Aplikacja zawsze może sprawdzić, co naprawdę
  dostała.
- **Źródło papieru i tryb koloru nie mają flagi.** Jeśli z możliwości skanera
  wynika, że ich nie obsługuje, skan jest odrzucany przed rozpoczęciem.
- **Sprawdzane jest tylko to, co wiadomo.** Jeśli skaner nie podał którejś ze
  swoich możliwości (źródeł papieru, trybów koloru, rozdzielczości albo obszaru
  skanu), plugin nie ma z czym porównać ustawienia. Skan się wtedy odbywa
  niezależnie od flag.
- **Sterownik może pominąć ustawienie bez sygnału.** Dotyczy to także
  ustawień, które przeszły sprawdzenie. Plugin nie przerywa wtedy skanu.
  Aplikacja widzi różnicę w faktycznych parametrach strony i może sama
  anulować skan.
- **Nie wszystko widać w parametrach strony.** Potwierdzają one rozdzielczość,
  wymiary i tryb koloru. Nie potwierdzają źródła papieru, jasności ani
  kontrastu.
- **Jasności i kontrastu nie da się sprawdzić.** Opisuje to następna sekcja.

## Jasność i kontrast

- Każde z ustawień przyjmuje wartość od -1000 do 1000. Wartość 0 oznacza „bez
  zmiany” i jest wartością domyślną.
- Jasność i kontrast stosuje sterownik skanera w trakcie skanowania.
- Wartość jest przekazywana sterownikowi zawsze, także gdy wynosi 0. Dzięki
  temu ustawienia domyślne sterownika nie decydują o wyniku.
- **Nie da się potwierdzić, że skaner je zastosował.** Skaner nie podaje, czy
  obsługuje jasność i kontrast, a faktyczne parametry strony ich nie zawierają.
  Skaner, który ich nie obsługuje, pomija je bez błędu. Dlatego nie są one
  powodem odmowy.
- Wartość spoza zakresu jest błędem wywołania i jest odrzucana przed skanem.

## Komunikacja między aplikacją a programem pomocniczym

Klient uruchamia program pomocniczy jako proces potomny i rozmawia z nim przez
jego standardowe wejście i wyjście.

- Komunikaty sterujące (żądania, odpowiedzi, zdarzenia) są tekstowe, w formacie
  JSON.
- Dane obrazu są przesyłane binarnie, bez zamiany na tekst.
- Każdy komunikat ma określoną długość, więc odbiorca wie, gdzie się kończy.
- Protokół ma numer wersji. Klient i program pomocniczy sprawdzają go przy
  starcie.
- Standardowe wyjście programu pomocniczego służy wyłącznie protokołowi. Nic
  innego nie może na nie pisać, także biblioteki. Komunikaty diagnostyczne
  trafiają do dziennika.

Dokładna lista komunikatów i ich pól jest do ustalenia.

## Cykl życia programu pomocniczego

- Startuje przy pierwszym użyciu pluginu, nie przy starcie aplikacji.
- Po okresie bezczynności zamyka się sam.
- Zamyka się, gdy aplikacja zakończy działanie, także gdy zakończy je nagle.
  Dzięki temu nie zostaje osierocony proces, który blokuje skaner.
- Jeśli przestanie odpowiadać, klient go zamyka i zgłasza błąd.
- Po awarii albo zamknięciu następne wywołanie uruchamia go od nowa.
- W danej chwili trwa najwyżej jeden skan.

## Droga obrazu

1. Sterownik przekazuje silnikowi surowy obraz strony.
2. Program pomocniczy koduje go do formatu wybranego przez aplikację.
3. **Program pomocniczy zawsze zapisuje zakodowaną stronę do pliku**, zanim
   cokolwiek wyśle.
4. Zależnie od wybranego sposobu odbioru:
   - **przez pliki:** plik powstaje od razu w folderze wskazanym przez
     aplikację, a aplikacja dostaje jego ścieżkę,
   - **w pamięci:** plik jest tymczasowy. Program pomocniczy przesyła z niego
     dane obrazu do aplikacji i usuwa go po dostarczeniu.
5. Protokół zawsze przesyła strony pojedynczo, w kolejności skanowania.

Kodowanie odbywa się w programie pomocniczym, więc nie obciąża aplikacji.

Lista obsługiwanych formatów obrazu jest do ustalenia.

### Zużycie pamięci

- **Program pomocniczy nie trzyma skanu w pamięci.** Strona trafia do pliku
  zaraz po zakodowaniu. W pamięci jest tylko strona właśnie przetwarzana.
- **Wolny odbiorca nie zatrzymuje skanera.** Gdy aplikacja odbiera strony
  wolniej, niż skaner je produkuje, kolejne strony czekają w plikach na dysku.
  Pamięć programu pomocniczego przy tym nie rośnie.
- **Tryb „wszystkie strony razem” to zebranie stron po stronie Darta.** Klient
  odbiera strony pojedynczo i przekazuje je aplikacji razem po zakończeniu
  skanu.
- **Odbiór w pamięci ma jawny koszt.** Pamięć aplikacji rośnie o sumę
  zakodowanych stron, które aplikacja trzyma. Dla formatu bez kompresji to
  około 26 MB na kolorową stronę A4 w 300 DPI, czyli około 5,2 GB dla 100
  kartek skanowanych dwustronnie. Dla dużych plików kartek zalecany jest
  odbiór przez pliki.

### Pliki tymczasowe

- Powstają tylko przy odbiorze w pamięci. Przy odbiorze przez pliki strona od
  razu trafia do folderu docelowego.
- Leżą w folderze wskazanym przez aplikację. Domyślnie jest to własny
  podfolder w systemowym folderze tymczasowym.
- Plik jest usuwany po dostarczeniu strony do aplikacji. Pozostałe pliki są
  usuwane po zakończeniu albo anulowaniu skanu.
- Przy starcie program pomocniczy usuwa pliki, które zostały po wcześniejszej
  awarii.
- Oznacza to, że dane skanu trafiają na dysk także przy odbiorze w pamięci.

## Błędy

Każdy błąd dociera do aplikacji z kategorią. Kategorie są wspólne dla
wszystkich technologii. Nazwy poniżej są robocze.

| Kategoria | Znaczenie |
|---|---|
| brak papieru | podajnik jest pusty |
| zacięcie papieru | papier utknął w skanerze |
| skaner niedostępny | skaner jest wyłączony, odłączony albo nie został znaleziony |
| skaner zajęty | skaner jest używany przez inny program |
| otwarta pokrywa | pokrywa skanera jest otwarta |
| skaner się nagrzewa | skaner nie jest jeszcze gotowy |
| błąd komunikacji | połączenie ze skanerem zostało przerwane |
| ustawienie nieobsługiwane | skaner nie obsługuje żądanego ustawienia, na przykład dupleksu |
| awaria sterownika | proces, w którym działał sterownik, zakończył działanie albo przestał odpowiadać: program pomocniczy albo proces roboczy NAPS2.Sdk |
| brak zasobów | zabrakło pamięci albo miejsca na dysku |
| anulowano | skan został anulowany przez aplikację |
| nieznany | sterownik zgłosił błąd, którego nie da się zaklasyfikować |

To, czy błąd zostanie poprawnie zaklasyfikowany, zależy od technologii i od
sterownika skanera. Nie każda technologia rozróżnia wszystkie kategorie:
TWAIN rozróżnia ich mniej niż WIA. Słaby sterownik może też zgłaszać różne
problemy jako błąd nieznany. Szczegóły opisują dokumenty poszczególnych
technologii.

Plugin nie zgaduje przyczyny błędu. Jeśli technologia jej nie podaje, błąd
trafia do kategorii „nieznany”. Jest jeden wyjątek, opisany poniżej.

### Brak zasobów

Błąd „brak zasobów” oznacza, że programowi pomocniczemu zabrakło pamięci albo
miejsca na dysku: w folderze docelowym albo w folderze plików tymczasowych.
Strony dostarczone przed błędem pozostają ważne.

Braku pamięci nie zawsze da się obsłużyć. Jeśli program pomocniczy zakończy
przez niego działanie, aplikacja dostanie błąd „awaria sterownika”.

### Pusty podajnik: koniec skanu albo błąd

Pusty podajnik jest zarówno zwykłym sygnałem końca skanu, jak i możliwym
błędem. O tym, co oznacza, decyduje liczba zeskanowanych stron:

- **Zeskanowano co najmniej jedną stronę:** skan kończy się normalnie, bez
  błędu, także gdy skaner albo biblioteka zgłosi przy tym pusty podajnik.
- **Nie zeskanowano żadnej strony:** aplikacja dostaje błąd „brak papieru”,
  także wtedy, gdy skaner sam tego nie zgłosił. W tym drugim przypadku „brak
  papieru” jest wnioskiem, a nie sygnałem od skanera.

Reguła jest taka sama dla każdej technologii. Pilnuje jej program pomocniczy,
niezależnie od tego, co zgłosi biblioteka. Nie obowiązuje, gdy:

- skan został anulowany: wtedy kategorią jest „anulowano”,
- pokazano okno sterownika: plugin nie wie wtedy, jakie źródło papieru wybrał
  użytkownik.

## Sterowniki 32-bitowe i 64-bitowe

Sterownik TWAIN może załadować tylko program o tej samej liczbie bitów, a
część producentów dostarcza wyłącznie sterowniki 32-bitowe. `paper_io`
obsługuje oba rodzaje:

- **Sterowniki 32-bitowe** działają w 32-bitowym procesie roboczym NAPS2.Sdk
  (`NAPS2.Worker.exe`), dołączanym razem z programem pomocniczym.
- **Sterowniki 64-bitowe** działają bezpośrednio w programie pomocniczym.

Jeśli skaner ma oba sterowniki, `paper_io` pokazuje jeden wpis i używa
sterownika 32-bitowego. Szczegóły opisuje [twain.md](twain.md).

## Ten sam skaner widoczny dwa razy

Jedno fizyczne urządzenie bywa dostępne jednocześnie przez TWAIN i przez WIA.
`paper_io` pokazuje wtedy dwa wpisy, każdy z oznaczeniem technologii, i nie
próbuje ich łączyć: dopasowanie po nazwie jest zawodne. Którą technologię
preferować, decyduje aplikacja.

Nie dotyczy to wpisów, które Windows sam tworzy na liście TWAIN dla skanerów
WIA. Te wpisy są pomijane, więc taki skaner jest widoczny tylko raz, przez WIA.

## Diagnostyka

Program pomocniczy zapisuje dziennik do pliku. Dziennik ma pozwolić zbadać
problem ze skanerem na komputerze użytkownika, bez dostępu do tego skanera.
Położenie pliku wskazuje aplikacja.

## Testy bez sprzętu

Program pomocniczy ma wirtualny skaner: silnik, który nie korzysta z żadnego
sterownika i zwraca przygotowane obrazy. Potrafi też symulować błędy, w tym
awarię programu pomocniczego. Pozwala to testować API, klienta i protokół bez
fizycznego skanera.

## Rozmiar i licencja

- Program pomocniczy z NAPS2.Sdk zajmuje około 33 MB na dysku i powiększa
  spakowany instalator o około 13 MB. Pomiar wykonano na próbnym projekcie z
  NAPS2.Sdk 1.6.1.
- NAPS2.Sdk jest na licencji LGPL 2.1 lub nowszej. Biblioteka musi pozostać
  osobnym, wymienialnym plikiem, a do aplikacji trzeba dołączyć informację o
  licencji. Przed publikacją `paper_io` trzeba to opisać w jego dokumentacji.

## Znane braki i otwarte kwestie

- **Nietypowe opcje sterownika.** Dostępne są tylko ustawienia, które
  przewiduje NAPS2.Sdk. Dowolne opcje konkretnego sterownika nie są osiągalne.
- **Wykrywanie śmierci procesu roboczego.** Nie zostało sprawdzone, jak
  NAPS2.Sdk zgłasza zakończenie swojego procesu roboczego. Od tego zależy, czy
  program pomocniczy rozpozna je jako „awarię sterownika”, czy jako błąd
  nieznany.
- **Tryb czarno-biały.** Gdy sterownik zwróci obraz w innym trybie, NAPS2.Sdk
  sama zamienia go na czarno-biały. Wynik jest więc zawsze czarno-biały, ale o
  sposobie zamiany decyduje biblioteka, a nie skaner.
- **Jasność i kontrast nakładane programowo.** NAPS2.Sdk potrafi zamiast
  sterownika nałożyć jasność i kontrast na gotowy obraz. Wynik byłby wtedy taki
  sam na każdym skanerze. Do ustalenia, czy `paper_io` ma to udostępniać.
- **Protokół.** Dokładna lista komunikatów jest do ustalenia.
- **Formaty obrazu.** Lista jest do ustalenia.
- **Działanie na prawdziwych skanerach.** Możliwości NAPS2.Sdk sprawdzono w jej
  API i kodzie źródłowym, nie na fizycznym urządzeniu.
