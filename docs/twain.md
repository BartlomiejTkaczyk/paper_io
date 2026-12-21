# TWAIN

Ten dokument opisuje, jak `paper_io` skanuje przez TWAIN: jak pojęcia TWAIN
mapują się na wspólny model z [architecture.md](architecture.md) i jakie są
znane ograniczenia.

`paper_io` nie rozmawia ze sterownikami TWAIN samodzielnie. Robi to biblioteka
NAPS2.Sdk, działająca w programie pomocniczym.

**Stan weryfikacji:** opis powstał na podstawie API biblioteki NAPS2.Sdk 1.6.1
i jej kodu źródłowego. Nic z tego dokumentu nie zostało jeszcze sprawdzone na
fizycznym skanerze.

## Rola TWAIN

TWAIN to główna technologia dla skanerów dokumentów z podajnikiem, czyli dla
głównego przypadku użycia `paper_io`. Sterownik TWAIN dostarcza producent
skanera.

## Jak to działa pod spodem

Sterownik TWAIN jest 32-bitowy albo 64-bitowy i może go załadować tylko program
o tej samej liczbie bitów. `paper_io_host.exe` jest 64-bitowy i obsługuje oba
rodzaje dwiema drogami:

```
sterownik 32-bitowy:
  paper_io_host.exe → NAPS2.Sdk → NAPS2.Worker.exe (32 bity) → menedżer TWAIN → sterownik

sterownik 64-bitowy:
  paper_io_host.exe → NAPS2.Sdk → menedżer TWAIN → sterownik
```

| Sterownik | Gdzie działa | Skutek awarii sterownika |
|---|---|---|
| 32-bitowy | w procesie roboczym `NAPS2.Worker.exe` | ginie proces roboczy, program pomocniczy działa dalej |
| 64-bitowy | bezpośrednio w `paper_io_host.exe` | ginie program pomocniczy, plugin uruchomi go ponownie |

W obu przypadkach aplikacja działa dalej i dostaje błąd kategorii „awaria
sterownika”.

Menedżer TWAIN to biblioteka `twaindsm.dll`, pośrednik między programem a
sterownikami. Występuje w wersji 32-bitowej i 64-bitowej.

## Lista urządzeń

- Urządzeniem jest sterownik TWAIN zainstalowany w systemie.
- **Identyfikatorem urządzenia jest nazwa sterownika.** TWAIN nie daje innego,
  trwalszego identyfikatora.
- Lista powstaje z dwóch źródeł: sterowników 32-bitowych i 64-bitowych.
- **Jeśli ta sama nazwa występuje w obu, `paper_io` pokazuje jeden wpis i używa
  sterownika 32-bitowego**, bo jest lepiej odizolowany.
- Windows udostępnia skanery WIA także na liście TWAIN, jako wpisy o nazwie
  zaczynającej się od „WIA-”. Biblioteka je pomija. Te skanery są dostępne
  przez WIA, opisane w [wia.md](wia.md).

Konsekwencje identyfikacji po nazwie:

- Lista zawiera także skanery, które nie są w danej chwili podłączone. To, że
  skaner jest niedostępny, wychodzi dopiero przy odczycie możliwości albo przy
  skanie.
- Dwa skanery tego samego modelu mogą być widoczne jako jeden wpis.

## Możliwości urządzenia

Żeby odczytać możliwości, biblioteka otwiera sterownik, więc skaner musi być
podłączony i włączony.

| Możliwość we wspólnym modelu | Skąd pochodzi w TWAIN |
|---|---|
| szyba, podajnik | próba włączenia i wyłączenia podajnika w sterowniku |
| dupleks | obsługa skanowania dwustronnego zgłaszana przez sterownik |
| rozdzielczości | wartości obsługiwane jednocześnie w poziomie i w pionie |
| tryby koloru | kolor, odcienie szarości, czarno-biały |
| maksymalny obszar skanu | fizyczna szerokość i wysokość zgłaszana przez sterownik |
| producent, model, numer seryjny | dane sterownika |

Rozdzielczości, tryby koloru i obszar skanu są odczytywane osobno dla szyby i
dla podajnika. Dla dupleksu przyjmowane są wartości podajnika.

Jeśli sterownika nie da się otworzyć, biblioteka nie zgłasza błędu, tylko
zwraca puste możliwości. `paper_io` przekazuje to aplikacji jako „możliwości
nieznane”, a nie jako „skaner nic nie potrafi”.

## Ustawienia skanu

| Ustawienie we wspólnym modelu | Co dzieje się w TWAIN |
|---|---|
| źródło: szyba | podajnik wyłączony, dupleks wyłączony |
| źródło: podajnik | podajnik włączony, dupleks wyłączony |
| źródło: dupleks | podajnik włączony, dupleks włączony |
| tryb: kolor | 24 bity na piksel |
| tryb: odcienie szarości | 8 bitów na piksel |
| tryb: czarno-biały | 1 bit na piksel |
| rozdzielczość | ta sama wartość w poziomie i w pionie |
| format kartki | obszar skanu liczony od górnej krawędzi |
| jasność | wartość od -1000 do 1000 przekazywana sterownikowi bez przeliczania |
| kontrast | wartość od -1000 do 1000 przekazywana sterownikowi bez przeliczania |

Dodatkowe zasady. Nie dotyczą skanu z oknem sterownika, opisanego niżej:

- **Źródło papieru zawsze wskazuje aplikacja.** Biblioteka ma tryb
  „automatycznie”, ale `paper_io` go nie udostępnia, bo oznacza on cichą
  decyzję sterownika.
- **Format kartki zawsze przekazuje `paper_io`.** Biblioteka przy braku formatu
  przyjmuje amerykański Letter.
- **Okno postępu sterownika jest wyłączane.** Postęp pokazuje aplikacja.
- **Sposób przesyłania obrazu ze sterownika wybiera biblioteka.** Domyślnie
  jest to przesyłanie w pamięci, fragmentami.

### Ustawienie, którego skaner nie obsługuje

Obowiązują zasady z [architecture.md](architecture.md): osobna flaga dla
rozdzielczości i osobna dla formatu kartki, a każda strona niesie faktyczne
parametry. Dla TWAIN oznacza to:

- **Źródło papieru i tryb koloru** są sprawdzane przed skanem tylko wtedy, gdy
  możliwości urządzenia są znane.
- **Rozdzielczość** przy fladze „najbliższa wartość” jest zaokrąglana do
  najbliższej wartości obsługiwanej przez sterownik. Robi to biblioteka.
- **Format kartki** przy fladze „przycięcie” jest zmniejszany do obszaru skanu
  przez program pomocniczy, zanim trafi do biblioteki. Sama biblioteka nie
  przycina formatu dla TWAIN.
- **Faktyczne parametry strony** (rozdzielczość, wymiary, tryb koloru) są
  odczytywane z obrazu przekazanego przez sterownik.
- Biblioteka ustawia wartości w sterowniku i nie sprawdza, czy zostały
  przyjęte. Dlatego jedynym wiarygodnym potwierdzeniem są faktyczne parametry
  strony.
- **Jasności i kontrastu nie da się potwierdzić**: nie ma ich w możliwościach
  urządzenia ani w faktycznych parametrach strony. Sterownik, który ich nie
  obsługuje, pomija je bez błędu.

## Przebieg skanu

1. Biblioteka otwiera sterownik i przekazuje mu ustawienia.
2. Sterownik skanuje kolejne strony. Każda strona trafia do programu
   pomocniczego od razu po zeskanowaniu.
3. Gdy podajnik się opróżni, sterownik kończy skan.

**Anulowanie.** Skan można anulować w dowolnym momencie. Biblioteka przerywa go
między stronami albo przerywa trwające przesyłanie strony. Strony przekazane
przed anulowaniem pozostają ważne. Zadanie kończy się kategorią „anulowano”.

## Okno sterownika

Aplikacja może poprosić o pokazanie okna ustawień producenta. Wtedy:

- **ustawienia skanu z `paper_io` nie są stosowane**: o wszystkim decyduje
  użytkownik w oknie sterownika,
- flagi rozdzielczości i formatu kartki nie mają zastosowania,
- faktyczne parametry stron są nadal raportowane,
- skan bez żadnej strony kończy się bez błędu: plugin nie wie, jakie źródło
  papieru wybrał użytkownik, więc nie wnioskuje o braku papieru.

Okno sterownika powinno mieć okno aplikacji jako rodzica, żeby nie chowało się
pod nim. Sposób przekazania uchwytu okna jest do ustalenia. Ta funkcja ma niski
priorytet.

## Błędy

| Sytuacja w TWAIN | Kategoria błędu |
|---|---|
| sterownik zgłasza zacięcie papieru | zacięcie papieru |
| sterownik zgłasza brak nośnika (kod `NoMedia`), zanim zeskanował jakąkolwiek stronę | brak papieru |
| sterownik zgłasza brak nośnika po co najmniej jednej stronie | to nie błąd: zwykłe zakończenie skanu |
| skan z podajnika zakończył się bez żadnej strony i bez błędu | brak papieru (wniosek, nie sygnał od skanera) |
| sterownik zgłasza otwartą pokrywę (kod `Interlock`) | otwarta pokrywa |
| sterownika nie ma na liście | skaner niedostępny |
| skaner nie odpowiada przed rozpoczęciem skanu | skaner niedostępny |
| skaner przestaje odpowiadać w trakcie skanu | błąd komunikacji |
| żądane ustawienie nie mieści się w możliwościach skanera i skan został odrzucony | ustawienie nieobsługiwane |
| proces ze sterownikiem zakończył działanie albo nie odpowiada | awaria sterownika |
| aplikacja anulowała skan | anulowano |
| sterownik sam pokazał użytkownikowi komunikat o błędzie | nieznany, z adnotacją w opisie |
| każdy inny błąd TWAIN | nieznany, z kodem błędu TWAIN w opisie |

**Skąd pochodzą kategorie.** Biblioteka sama rozpoznaje tylko zacięcie
papieru, skaner niedostępny i błąd komunikacji. Pozostałe błędy TWAIN zgłasza
jako jeden ogólny błąd z nazwą kodu TWAIN w opisie. Program pomocniczy odczytuje
tę nazwę i na jej podstawie rozpoznaje brak nośnika i otwartą pokrywę.

**Pusty podajnik.** Obowiązuje reguła z [architecture.md](architecture.md):
po co najmniej jednej stronie pusty podajnik to zwykły koniec skanu, a bez
żadnej strony to błąd „brak papieru”. Biblioteka kończy skan bez stron jako
udany, z zerem stron, więc regułę stosuje program pomocniczy.

**TWAIN nie rozróżnia** zajętego skanera ani nagrzewania skanera. Te sytuacje
trafiają do kategorii „nieznany”.

## Znane ograniczenia i otwarte kwestie

- **Puste strony.** Biblioteka nie nakazuje sterownikowi zachowania pustych
  stron. Jeśli sterownik domyślnie je pomija, strona zniknie ze skanu i
  rozjadą się pary przód/tył. Trzeba to sprawdzić na prawdziwych skanerach.
  Własne pomijanie pustych stron w bibliotece jest domyślnie wyłączone i
  `paper_io` go nie włącza.
- **Menedżer TWAIN.** Do ustalenia, czy `paper_io` dołącza własne pliki
  `twaindsm.dll` (32 i 64 bity), czy polega na tych zainstalowanych w systemie
  przez sterowniki skanerów.
- **Sterowniki 64-bitowe.** Droga 64-bitowa wynika z kodu biblioteki, ale nie
  została uruchomiona.
- **Nietypowe opcje sterownika.** Dostępne są tylko ustawienia z tabeli
  powyżej.
- **Położenie kartki w poziomie.** Biblioteka ma ustawienie wyrównania obszaru
  skanu do lewej, do środka albo do prawej. Właściwą wartość dla podajnika
  trzeba dobrać na prawdziwym skanerze.
- **Identyfikacja po nazwie.** Nie da się odróżnić dwóch skanerów tego samego
  modelu.
- **Śmierć procesu roboczego.** Nie zostało sprawdzone, jak biblioteka zgłasza
  zakończenie procesu `NAPS2.Worker.exe` w trakcie skanu. Program pomocniczy
  musi to rozpoznać, żeby zgłosić „awarię sterownika”.
- **Kody błędów odczytywane z opisu.** Brak nośnika i otwarta pokrywa są
  rozpoznawane po nazwie kodu TWAIN w opisie błędu biblioteki. Po każdej
  aktualizacji NAPS2.Sdk trzeba sprawdzić, czy format opisu się nie zmienił.
