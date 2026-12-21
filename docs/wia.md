# WIA

Ten dokument opisuje, jak `paper_io` skanuje przez WIA (Windows Image
Acquisition): jak pojęcia WIA mapują się na wspólny model z
[architecture.md](architecture.md) i jakie są znane ograniczenia. Ma ten sam
układ co [twain.md](twain.md).

`paper_io` nie rozmawia z WIA samodzielnie. Robi to biblioteka NAPS2.Sdk,
działająca w programie pomocniczym.

**Stan weryfikacji:** opis powstał na podstawie API biblioteki NAPS2.Sdk 1.6.1
i jej kodu źródłowego. Nic z tego dokumentu nie zostało jeszcze sprawdzone na
fizycznym skanerze. Zdania oparte na ogólnej wiedzy o WIA, a nie na kodzie
biblioteki, są oznaczone jako „do potwierdzenia”.

## Rola WIA

WIA to technologia skanowania wbudowana w Windows. W `paper_io` jest technologią
zapasową: dla skanerów, które nie mają sterownika TWAIN albo mają wadliwy.
Którą technologię preferować dla danego skanera, decyduje aplikacja.

## Jak to działa pod spodem

```
paper_io_host.exe → NAPS2.Sdk → WIA (usługa Windows) → sterownik → skaner
```

- WIA jest obsługiwane bezpośrednio w `paper_io_host.exe`, bez procesu
  roboczego NAPS2. Jedynym wyjątkiem jest okno sterownika dla WIA 1.0, opisane
  niżej.
- Sterownik skanera nie jest ładowany do programu pomocniczego. Uruchamia go
  usługa Windows (do potwierdzenia). Awaria sterownika nie powinna więc zamykać
  nawet programu pomocniczego.
- Jeśli program pomocniczy mimo to zakończy działanie, aplikacja dostaje błąd
  kategorii „awaria sterownika”, tak jak przy TWAIN.
- Podział na sterowniki 32-bitowe i 64-bitowe nie dotyczy WIA.

Biblioteka sama wybiera wersję WIA (1.0 albo 2.0). Jeśli skan w wersji 2.0
zakończy się określonym błędem, ponawia go w wersji 1.0. `paper_io` zostawia ten
wybór bibliotece.

## Lista urządzeń

- Urządzeniem jest skaner zarejestrowany w WIA.
- **Identyfikatorem urządzenia jest identyfikator nadany przez Windows**, a nie
  nazwa. Dwa skanery tego samego modelu mają różne identyfikatory.
- Nazwa służy tylko do wyświetlania. Gdy Windows nie zna nazwy skanera,
  biblioteka podstawia ogólną nazwę „nieznany skaner”.
- Lista zawiera zwykle tylko skanery aktualnie podłączone (do potwierdzenia).

## Możliwości urządzenia

| Możliwość we wspólnym modelu | Skąd pochodzi w WIA |
|---|---|
| szyba, podajnik, dupleks | zgłasza je urządzenie |
| rozdzielczości | lista wartości albo zakres (od, do, krok) rozdzielczości poziomej |
| tryby koloru | kolor, odcienie szarości, czarno-biały |
| maksymalny obszar skanu | maksymalny rozmiar zgłaszany dla danego źródła papieru |
| producent, model | dane urządzenia |

Różnice względem TWAIN:

- **Numer seryjny nie jest dostępny.**
- **Szczegółowe możliwości bywają nieznane.** Rozdzielczości, tryby koloru i
  obszar skanu biblioteka odczytuje z elementów urządzenia o nazwach „Flatbed” i
  „Feeder”. Mają je sterowniki WIA 2.0. Dla sterowników bez takich elementów
  (starszych, WIA 1.0) znane są tylko źródła papieru, a reszta to „możliwości
  nieznane”.
- Dla dupleksu przyjmowane są wartości podajnika, tak jak w TWAIN.

## Ustawienia skanu

| Ustawienie we wspólnym modelu | Co dzieje się w WIA |
|---|---|
| źródło: szyba | wybierany jest element „szyba” urządzenia |
| źródło: podajnik | wybierany jest podajnik, tylko przednia strona, wszystkie kartki |
| źródło: dupleks | wybierany jest podajnik, obie strony, wszystkie kartki |
| tryb koloru | kolor, odcienie szarości albo czarno-biały |
| rozdzielczość | ta sama wartość w poziomie i w pionie |
| format kartki | szerokość i wysokość obszaru skanu w pikselach |
| jasność | wartość od -1000 do 1000 przekazywana sterownikowi |
| kontrast | wartość od -1000 do 1000 przekazywana sterownikowi |

Dodatkowe zasady, takie same jak w TWAIN. Nie dotyczą skanu z oknem
sterownika, opisanego niżej:

- źródło papieru zawsze wskazuje aplikacja,
- format kartki zawsze przekazuje `paper_io`.

### Ustawienie, którego skaner nie obsługuje

Obowiązują zasady z [architecture.md](architecture.md). Dla WIA oznacza to:

- **Brak podajnika albo dupleksu wykrywa sama biblioteka** i przerywa skan
  przed jego rozpoczęciem. Aplikacja dostaje „ustawienie nieobsługiwane”.
- **Tryb koloru** jest sprawdzany przed skanem tylko wtedy, gdy możliwości
  urządzenia są znane.
- **Rozdzielczość** przy fladze „najbliższa wartość” jest zaokrąglana do
  najbliższej obsługiwanej wartości. Robi to biblioteka.
- **Format kartki** przy fladze „przycięcie” jest zmniejszany do obszaru skanu
  przez program pomocniczy, tak jak w TWAIN. Biblioteka dla WIA dodatkowo sama
  przycina format do obszaru skanu.
- **Odrzucone ustawienie nie przerywa skanu.** Gdy sterownik nie przyjmie
  którejś wartości, biblioteka zapisuje to tylko w dzienniku i skanuje dalej.
  Dlatego, tak jak w TWAIN, jedynym wiarygodnym potwierdzeniem są faktyczne
  parametry strony.
- **Jasności i kontrastu nie da się potwierdzić**, tak jak w TWAIN.

## Przebieg skanu

1. Biblioteka otwiera urządzenie i przekazuje mu ustawienia.
2. Skaner skanuje kolejne strony. Każda strona trafia do programu pomocniczego
   od razu po zeskanowaniu.
3. Skan z podajnika kończy się, gdy skaner zgłosi pusty podajnik. Jeśli
   zeskanowano co najmniej jedną stronę, jest to zwykłe zakończenie skanu, a
   nie błąd.

**Postęp.** WIA zgłasza postęp skanowania bieżącej strony w procentach.

**Anulowanie.** Skan można anulować w dowolnym momencie. Strony przekazane
przed anulowaniem pozostają ważne. Zadanie kończy się kategorią „anulowano”.

## Okno sterownika

Aplikacja może poprosić o pokazanie okna skanowania. Wtedy, tak jak w TWAIN,
ustawienia skanu z `paper_io` nie są stosowane, a faktyczne parametry stron są
nadal raportowane.

Przebieg zależy od wersji WIA:

- **WIA 2.0:** Windows pokazuje własne okno skanowania i zapisuje strony do
  plików tymczasowych. Biblioteka wczytuje je i usuwa. **Strony docierają
  dopiero po zamknięciu okna**, a nie pojedynczo w trakcie skanu.
- **WIA 1.0:** okno ustawień działa w procesie roboczym `NAPS2.Worker.exe`, po
  czym skan przebiega zwykłą drogą.

Jeśli użytkownik zamknie okno bez skanowania, skan kończy się bez stron i bez
błędu. Ta funkcja ma niski priorytet.

## Błędy

| Sytuacja w WIA | Kategoria błędu |
|---|---|
| skaner zgłasza pusty podajnik, zanim zeskanował jakąkolwiek stronę | brak papieru |
| skaner zgłasza pusty podajnik po co najmniej jednej stronie | to nie błąd: zwykłe zakończenie skanu |
| skan z podajnika zakończył się bez żadnej strony | brak papieru (wniosek, nie sygnał od skanera) |
| skaner zgłasza zacięcie papieru | zacięcie papieru |
| urządzenie nie zostało znalezione albo jest wyłączone | skaner niedostępny |
| skaner zgłasza, że jest zajęty | skaner zajęty |
| skaner zgłasza otwartą pokrywę | otwarta pokrywa |
| skaner zgłasza, że się nagrzewa | skaner się nagrzewa |
| skaner zgłasza błąd komunikacji | błąd komunikacji |
| obrazu strony nie da się odczytać | błąd komunikacji |
| skaner nie ma podajnika albo dupleksu | ustawienie nieobsługiwane |
| żądane ustawienie nie mieści się w możliwościach skanera i skan został odrzucony | ustawienie nieobsługiwane |
| program pomocniczy zakończył działanie albo nie odpowiada | awaria sterownika |
| aplikacja anulowała skan | anulowano |
| każdy inny błąd WIA | nieznany, z kodem błędu WIA w opisie |

WIA rozróżnia wszystkie kategorie ze wspólnego modelu.

**Pusty podajnik.** Obowiązuje reguła z [architecture.md](architecture.md):
po co najmniej jednej stronie pusty podajnik to zwykły koniec skanu, a bez
żadnej strony to błąd „brak papieru”.

- Skan z podajnika bez żadnej strony biblioteka sama zgłasza jako pusty
  podajnik. Z zewnątrz nie da się odróżnić tego wniosku od sygnału zgłoszonego
  przez skaner.
- Program pomocniczy pilnuje drugiej części reguły: pusty podajnik zgłoszony
  po co najmniej jednej stronie traktuje jako zwykłe zakończenie skanu.

## Najważniejsze różnice względem TWAIN

| | TWAIN | WIA |
|---|---|---|
| rola | główna technologia | technologia zapasowa |
| identyfikator urządzenia | nazwa sterownika | trwały identyfikator z Windows |
| szczegółowe możliwości | znane, gdy skaner jest podłączony | znane tylko dla sterowników WIA 2.0 |
| kategorie błędów | część | wszystkie |
| odrzucone ustawienie | nie jest sprawdzane | trafia tylko do dziennika |
| strony przy oknie sterownika | pojedynczo | w WIA 2.0 dopiero po zamknięciu okna |

## Znane ograniczenia i otwarte kwestie

- **Puste strony.** Ta sama niewiadoma co w TWAIN: biblioteka nie nakazuje
  sterownikowi zachowania pustych stron. Trzeba to sprawdzić na prawdziwych
  skanerach.
- **Strona bez danych jest pomijana.** Jeśli WIA przekaże stronę bez żadnych
  danych, biblioteka zapisuje to w dzienniku i pomija stronę. Przy skanie
  dwustronnym rozjechałyby się wtedy pary przód/tył. Do sprawdzenia, czy
  zdarza się to w praktyce.
- **Przeliczanie jasności i kontrastu.** Biblioteka przekazuje sterownikowi
  wartość razem z zakresem od -1000 do 1000. Jak dokładnie przelicza ją na
  zakres sterownika, nie zostało sprawdzone.
- **Położenie kartki w poziomie.** Ta sama kwestia co w TWAIN: wyrównanie
  obszaru skanu trzeba dobrać na prawdziwym skanerze. Biblioteka ma dla WIA
  dodatkową opcję korygującą szerokość obszaru, której `paper_io` na razie nie
  używa.
- **Starsze sterowniki.** Dla sterowników WIA 1.0 szczegółowe możliwości są
  nieznane, więc plugin nie ma czego sprawdzać przed skanem.
- **Nietypowe opcje sterownika.** Dostępne są tylko ustawienia z tabeli powyżej.
