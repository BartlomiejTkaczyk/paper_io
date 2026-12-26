# TWAIN

TWAIN to główna technologia dla skanerów dokumentów z podajnikiem.
Sterownik dostarcza producent skanera. Opis opiera się na API i kodzie
NAPS2.Sdk 1.6.1, bez testów na fizycznym skanerze.

## Sterowniki 32-bitowe i 64-bitowe

Sterownik i ładujący go proces muszą mieć tę samą liczbę bitów.
Część producentów dostarcza tylko sterowniki 32-bitowe. Dlatego 64-bitowy
`paper_io_host.exe` obsługuje obie ścieżki. W każdej z nich NAPS2.Sdk
korzysta z menedżera TWAIN (`twaindsm.dll`) w odpowiedniej wersji.

| Sterownik | Gdzie działa | Skutek awarii sterownika |
|---|---|---|
| 32-bitowy | w procesie roboczym `NAPS2.Worker.exe` | ginie proces roboczy, program pomocniczy działa dalej |
| 64-bitowy | w procesie roboczym, którym jest druga kopia `paper_io_host.exe` | ginie proces roboczy, program pomocniczy działa dalej |

Żaden sterownik TWAIN nie działa w samym programie pomocniczym. W NAPS2.Sdk
1.6.1 druga operacja TWAIN w tym samym procesie zawiesza się, a proces
roboczy żyje tylko przez jedną operację.

Program pomocniczy rozpoznaje zakończenie procesu roboczego w trakcie skanu
jako „awarię sterownika” i działa dalej. Następna operacja uruchamia nowy
proces roboczy (sprawdzone na obu ścieżkach).

**Zależność od wnętrza biblioteki.** NAPS2.Sdk nie daje publicznego sposobu
wskazania 64-bitowego procesu roboczego. Program pomocniczy podłącza go przez
wewnętrzne elementy biblioteki. Jeśli to się nie uda, host próbuje uruchomić
obsługę x86 przez publiczne API. Brak pliku `NAPS2.Worker.exe` wyłącza
wyłącznie ścieżkę x86. Gdy obie ścieżki są niedostępne, pozostaje WIA.
Testy w `host/test/` sprawdzają też działanie x64 bez pliku x86.

## Lista urządzeń

Urządzeniem jest zainstalowany sterownik. **Identyfikatorem jest jego nazwa.**
TWAIN nie daje trwalszego identyfikatora, więc dwa skanery tego samego
modelu mogą być nie do odróżnienia.

- `paper_io` łączy listy sterowników 32- i 64-bitowych. Przy tej samej nazwie
  pokazuje jeden wpis i wybiera wersję 32-bitową, bo tę ścieżkę biblioteka
  obsługuje publicznie. Opcja diagnostyczna `--prefer-twain64` odwraca wybór.
- NAPS2.Sdk pomija wpisy z prefiksem `WIA-`, które Windows tworzy dla
  skanerów dostępnych przez [WIA](wia.md).
- Lista obejmuje też odłączone skanery. Ich niedostępność można wykryć
  dopiero przy odczycie możliwości lub skanie.
- Lista 32- i 64-bitowa mają osobne [limity czasu](protocol.md#limity-czasu).
  Lista, która nie zdążyła, liczy się jako nieudana, także gdy biblioteka
  zwróciła jej początek.

Każde odświeżenie katalogu, również przy wyszukiwaniu wcześniej zapisanego
identyfikatora, unieważnia zapamiętane możliwości sterowników TWAIN.
Możliwości skanerów WIA zostają, bo ich identyfikator zawsze wskazuje to samo
urządzenie. Ten sam identyfikator TWAIN
może po awarii jednej ścieżki wskazywać inną wersję sterownika. Skan może
wykorzystać wynik sprzed najwyżej pięciu minut. Jawne `getCapabilities`
zawsze odczytuje dane ponownie.

## Możliwości urządzenia

NAPS2.Sdk otwiera sterownik podłączonego i włączonego skanera. Jeśli otwarcie
się nie powiedzie, biblioteka zwraca puste możliwości bez błędu. Plugin
oznacza je jako **nieznane**, więc aplikacja nie uzna ich za brak obsługi.

| Możliwość we wspólnym modelu | Skąd pochodzi w TWAIN |
|---|---|
| szyba, podajnik | próba włączenia i wyłączenia podajnika w sterowniku |
| dupleks | obsługa skanowania dwustronnego zgłaszana przez sterownik |
| rozdzielczości | wartości obsługiwane jednocześnie w poziomie i w pionie |
| tryby koloru | kolor, odcienie szarości, czarno-biały |
| maksymalny obszar skanu | fizyczna szerokość i wysokość zgłaszana przez sterownik |
| producent, model, numer seryjny | dane sterownika |

Biblioteka odczytuje rozdzielczości, tryby koloru i obszar osobno dla szyby
i podajnika zgodnie ze [wspólnym modelem](architecture.md#wspólny-model).

## Ustawienia skanu

Poniższa tabela uzupełnia [wspólne zasady](architecture.md#ustawienia-skanu)
dla skanu bez okna sterownika.

| Ustawienie we wspólnym modelu | Co dzieje się w TWAIN |
|---|---|
| źródło: szyba | podajnik wyłączony, dupleks wyłączony |
| źródło: podajnik | podajnik włączony, dupleks wyłączony |
| źródło: dupleks | podajnik włączony, dupleks włączony |
| tryb: kolor | 24 bity na piksel |
| tryb: odcienie szarości | 8 bitów na piksel |
| tryb: czarno-biały | 1 bit na piksel |
| format kartki | obszar skanu liczony od górnej krawędzi |
| jasność i kontrast | wartości przekazywane bez przeliczania |

`paper_io` nie udostępnia automatycznego wyboru źródła, żeby sterownik
nie decydował o nim po cichu. Bez jawnego formatu biblioteka przyjęłaby
amerykański Letter. Przycięcie wykonuje wyłącznie program pomocniczy.
NAPS2.Sdk nie sprawdza, czy sterownik przyjął ustawienia.

## Przebieg skanu

- Podczas [zwykłego skanu](architecture.md#przebieg-skanu) plugin wyłącza
  okno postępu sterownika. Aplikacja pokazuje postęp na podstawie
  dostarczonych stron.
- Biblioteka wybiera sposób przesyłania obrazu ze sterownika. Domyślnie
  przesyła go fragmentami w pamięci.
- Przy anulowaniu biblioteka przerywa skan między stronami lub w trakcie
  przesyłania strony.

## Okno sterownika

Po włączeniu [okna sterownika](architecture.md#okno-sterownika) strony
nadal docierają pojedynczo. Okno sterownika powinno mieć okno aplikacji
jako rodzica, żeby się za nim nie chowało. Aplikacja przekazuje uchwyt
w żądaniu skanu ([`parentWindow`](protocol.md#startscan)).

## Błędy

Spośród [wspólnych kategorii](architecture.md#błędy) NAPS2.Sdk sama
rozpoznaje zacięcie papieru, niedostępność skanera i błąd komunikacji.
Program pomocniczy odczytuje z opisu ogólnego błędu TWAIN kody `NoMedia`
(brak papieru), `Interlock` (otwarta pokrywa), `MaxConnections` (skaner
zajęty) i `LowMemory` (brak zasobów). Brak pamięci w wywołaniu sterownika,
który biblioteka opakowuje jako błąd nieznany, też trafia do kategorii
`outOfResources`. Jeśli sterownik sam pokazał komunikat użytkownikowi,
plugin odnotowuje to w opisie błędu „nieznany”. Wywołanie przerwane bez
żądania programu pomocniczego, na przykład przez proces roboczy, trafia do
kategorii `driverFailure`, a nie `cancelled`.

Biblioteka może zgłosić sukces z zerem stron. Program pomocniczy stosuje
wtedy [regułę pustego podajnika](architecture.md#pusty-podajnik).

## Znane ograniczenia i otwarte kwestie

Oprócz [wspólnych ograniczeń](architecture.md#znane-braki-i-otwarte-kwestie)
pozostają kwestie specyficzne dla TWAIN.

- **Menedżer TWAIN.** Do ustalenia, czy dołączać obie wersje `twaindsm.dll`,
  czy korzystać z plików instalowanych przez sterowniki.
- **Sterowniki 64-bitowe.** Lista urządzeń i odczyt możliwości działają.
  Udanego skanu nie sprawdzono. Jedyny dostępny sterownik 64-bitowy (testowy
  TWAIN2 FreeImage Software Scanner) kończy proces błędem pamięci przy
  rozpoczęciu skanu, także w samym NAPS2.Sdk bez `paper_io`.
- **Skala szarości.** NAPS2.Sdk przechowuje skan w odcieniach szarości jako
  obraz 24-bitowy. Program pomocniczy zamienia go na 8-bitowy, jeśli wszystkie
  piksele są szare, chyba że aplikacja zamówiła kolor.
- **Kody w opisie błędu.** Po każdej aktualizacji NAPS2.Sdk należy sprawdzić,
  czy format opisu nadal pozwala odczytać te kody.
