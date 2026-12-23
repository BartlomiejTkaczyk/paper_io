# Cele

`paper_io` to plugin Fluttera do skanowania dokumentów papierowych na Windows.
Pierwszą aplikacją jest Capturo, które skanuje wypełnione ankiety. Plugin
musi pozostać niezależny od Capturo, żeby można go było opublikować.

Najważniejszy przypadek użycia to dwustronne skanowanie wielu kartek
z podajnika. Plugin obsługuje też pojedyncze kartki z szyby.

## Dlaczego powstaje

Capturo używa dziś `flutter_twain_scanner`. Awaria sterownika może zamknąć
aplikację, zanim `try`/`catch` przechwyci błąd. Plugin nie pozwala sprawdzić
możliwości skanera i na tej podstawie wybrać ustawień. Zwraca wyłącznie
pliki w jednym formacie. Aplikacja sama nie rozwiąże tych problemów.

## Cele

1. **Odporność na awarie.** W razie problemu ze skanerem lub sterownikiem
   aplikacja działa dalej, jej okno reaguje, a kod może obsłużyć błąd.
   Trwający skan da się anulować.
2. **Kontrola ustawień.** Plugin podaje możliwości skanera, m.in. dostępne
   rozdzielczości, tryby koloru, formaty papieru, obsługę podajnika i dupleksu.
   Aplikacja wybiera ustawienia przy każdym skanie. Plugin przekazuje je
   sterownikowi wprost, bez polegania na jego ustawieniach domyślnych.
   Sterownik może jednak pominąć ustawienie bez sygnału. Każda strona zawiera
   faktyczną rozdzielczość, wymiary i tryb koloru. [Architektura](architecture.md#ustawienia-skanu)
   opisuje granice weryfikacji. Zestaw ustawień można zapisać i wczytać,
   żeby aplikacja mogła oferować nazwane profile.
3. **Wybór sposobu odbioru.** Dla każdego skanu aplikacja wybiera format
   obrazu i moment dostarczenia stron (pojedynczo w trakcie skanowania lub
   razem po zakończeniu). Obraz strony odbiera jako plik, na którym pracuje
   we własnej funkcji, albo jako dane w pamięci.
4. **Sprzątanie po sobie.** Pliki skanów należą do pluginu. Plugin usuwa
   plik strony, gdy aplikacja skończy z niego korzystać, a pozostałe pliki
   przy zamknięciu i po awarii.
5. **Zrozumiałe błędy.** Aplikacja może wyświetlić konkretny komunikat,
   np. o braku lub zacięciu papieru, odłączeniu albo zajętości skanera.
6. **Szeroka obsługa skanerów.** Plugin od początku obsługuje TWAIN i WIA.
   SDK producentów mogą dojść później.
7. **Jeden sposób użycia.** Te same wywołania i rodzaje wyników pozwalają
   aplikacji skanować bez znajomości technologii urządzenia.
8. **Domyślnie ukryte okno sterownika.** Opcja pokazania ustawień producenta
   ma niski priorytet.

## Czego paper_io nie robi

Plugin nie drukuje (Capturo używa `printing`), nie tworzy PDF-ów ze skanów
i nie obsługuje systemów innych niż Windows. Aplikacja przechowuje profile
i analizuje obrazy, w tym rozpoznaje znaczniki i kody QR.

## Po czym poznamy, że się udało

- Capturo używa `paper_io` i nie zależy już od `flutter_twain_scanner`.
- Po awarii sterownika w trakcie skanu Capturo działa i pokazuje komunikat
  o błędzie.
- Skan 100 kartek dwustronnie z podajnika kończy się bez awarii i utraty stron.
- Ten sam kod skanuje na co najmniej jednym skanerze przez TWAIN i na co
  najmniej jednym przez WIA.

## Skanery, które muszą działać

Lista wymaganych modeli pozostaje do ustalenia.
