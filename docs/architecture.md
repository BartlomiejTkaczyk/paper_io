# Architektura

`paper_io` realizuje [cele pluginu](goals.md) przez jedno API w Darcie.
W procesie aplikacji plugin używa wyłącznie Darta i nie ładuje bibliotek
natywnych. Sterowniki działają w osobnych procesach, a aplikacja otrzymuje
informację o awarii jako zwykły błąd.

## Części

```
Proces aplikacji
  Aplikacja (np. Capturo) → publiczne API → klient w Darcie
                                                ↕ stdin / stdout
Osobny proces                             paper_io_host.exe
                                                ↓
  Skaner ← sterownik TWAIN lub WIA ← silnik NAPS2.Sdk
```

- **Publiczne API** pozwala pobrać listę skanerów, odczytać możliwości,
  uruchomić i anulować skan oraz odbierać strony. Aplikacja używa
  tylko tego API. Jedynym śladem technologii jest oznaczenie przy urządzeniu.
- **Wewnętrzny klient w Darcie** uruchamia i nadzoruje program pomocniczy,
  zamienia wywołania na komunikaty, a odpowiedzi i awarie na wyniki i błędy.
- **Program pomocniczy** działa bez własnego okna. Przyjmuje żądania, prowadzi
  skan przez silnik, koduje obrazy i odsyła strony oraz błędy.
  To 64-bitowy program w C# na .NET Framework 4.6.2,
  [budowany razem z aplikacją](project_structure.md#budowanie-programu-pomocniczego).
  Na Windows 10 i 11 z wbudowanym .NET Framework 4.8 nie wymaga dodatkowej instalacji.
- **Silnik skanowania** obsługuje sterowniki przez NAPS2.Sdk. Wewnętrzny
  interfejs pozwala wymienić bibliotekę, dodać silnik dla SDK producenta
  lub podstawić wirtualny skaner bez zmian w API i aplikacji.

## Wspólny model

API i protokół używają tych samych pojęć dla [TWAIN](twain.md) i [WIA](wia.md).

- **Urządzenie** ma identyfikator, nazwę i oznaczenie technologii.
  Dla skanera dostępnego przez TWAIN i WIA aplikacja widzi dwa wpisy
  i wybiera preferowany. Łączenie po nazwie jest zawodne. Pomijamy
  [wpisy WIA tworzone przez Windows na liście TWAIN](twain.md#lista-urządzeń).
- **Możliwości** obejmują źródła papieru (szyba, podajnik, dupleks),
  a dla każdego źródła rozdzielczości, tryby koloru i maksymalny obszar
  skanu. Dupleks korzysta z możliwości podajnika. Producent, model i numer
  seryjny są dostępne, jeśli podaje je technologia.
- **Ustawienia** obejmują [parametry skanu i dwie flagi](#ustawienia-skanu).
  Ten zestaw można zapisać i wczytać. Osobno aplikacja podaje format obrazu.
- **Zadanie** odpowiada jednemu skanowi. Zgłasza gotowe strony, zakończenie
  lub błąd. Można je anulować.
- **Strona** podaje faktyczną rozdzielczość, wymiary i tryb koloru obrazu
  oraz daje do niego [jednorazowy dostęp](#droga-obrazu).
- **Błąd** zawiera [kategorię](#błędy) i opis.

## Ustawienia skanu

Przy skanie bez okna sterownika aplikacja wskazuje źródło papieru,
a plugin zawsze przekazuje format kartki. Żądana rozdzielczość jest taka
sama w obu osiach. Dostępne tryby to kolor, odcienie szarości i czarno-biały.

Dla każdego skanu aplikacja ustawia niezależnie flagi rozdzielczości
i formatu kartki. Odmowa oznacza błąd „ustawienie nieobsługiwane”
przed rozpoczęciem skanu.

| Ustawienie poza możliwościami skanera | Domyślnie | Opcja |
|---|---|---|
| Rozdzielczość, np. 300 DPI przy dostępnych 200 i 400 | Odmowa | Program pomocniczy wybiera najbliższą wartość, przy dwóch równie bliskich niższą |
| Format większy niż obszar skanu, np. A3 zamiast A4 | Odmowa | Program pomocniczy przycina format do maksymalnego obszaru przed skanem |
| Źródło papieru lub tryb koloru | Odmowa | Brak |
| Jasność lub kontrast | Próba zastosowania | Brak |

**Nieznane możliwości.** Plugin sprawdza tylko te ustawienia, dla których
skaner podał możliwości. Brak danych o źródle, kolorze, rozdzielczości lub
obszarze nie blokuje skanu niezależnie od flag.

**Format kartki** oznacza żądany obszar. Porównanie z maksymalnym obszarem
uwzględnia małą tolerancję na zaokrąglenia. Plugin nie mierzy fizycznej
kartki. Jeśli kartka jest większa, część poza obszarem przepada bez
ostrzeżenia. Jeśli jest mniejsza, obraz ma zadany rozmiar z pustym marginesem.

**Jasność i kontrast** przyjmują wartości od −1000 do 1000. Sterownik
dostaje obie wartości także przy domyślnym 0 („bez zmiany”) i stosuje je
w trakcie skanowania, jeśli je obsługuje. Brak obsługi nie powoduje błędu.
Plugin odrzuca wartości spoza zakresu przed skanem jako błąd wywołania.

**Weryfikacja wyniku.** Sterownik może po cichu pominąć nawet sprawdzone
ustawienie. Plugin kontynuuje skan. Aplikacja może porównać parametry obrazu
z żądaniem i anulować zadanie. Obraz nie potwierdza źródła papieru, jasności
ani kontrastu. Dwóch ostatnich nie ma też w możliwościach urządzenia.

## Komunikacja i cykl życia

Klient uruchamia program pomocniczy jako proces potomny przy pierwszym użyciu.
Obie strony sprawdzają wersję protokołu i komunikują się przez standardowe
wejście i wyjście. Każdy komunikat ma określoną długość. Żądania, odpowiedzi
i zdarzenia są w JSON. Obrazy nie idą tą drogą: program zapisuje je w plikach
i podaje ich ścieżki. Standardowe wyjście służy
wyłącznie protokołowi, także w bibliotekach. Diagnostyka trafia do dziennika.
Komunikaty i ich pola opisuje [protokół](protocol.md).

W danej chwili trwa najwyżej jeden skan. Program zamyka się po okresie
bezczynności lub po zakończeniu aplikacji, nawet nagłym, żeby nie blokować
skanera. Gdy przestaje odpowiadać, klient go zamyka i zgłasza błąd.
Po zamknięciu lub awarii następne wywołanie uruchamia go ponownie.

Klient sprawdza program żądaniem `ping` co 5 s, ale tylko wtedy, gdy na coś
czeka: na odpowiedź albo na koniec skanu. Gdy `ping` zostaje bez odpowiedzi
przez dwa kolejne odstępy, klient kończy proces i zgłasza awarię sterownika.
Tak samo traktuje program, który wyśle dane niezgodne z protokołem.
Przerwanego skanu klient nie powtarza.

Żądanie może minąć się z końcem programu, który sam zdecydował o zamknięciu:
po bezczynności (kod 0) albo po sterowniku, który zignorował anulowanie
(kod 4). `listDevices` i `getCapabilities` klient wysyła wtedy jeszcze raz,
do nowego procesu. `startScan` nie powtarza nigdy: brak odpowiedzi nie
dowodzi, że skan się nie zaczął, a powtórzony mógłby wciągnąć kolejne kartki.
Takie żądanie i każde inne zakończenie programu bez odpowiedzi klient zgłasza
jako awarię sterownika.

Host nadzoruje [czas operacji](protocol.md#limity-czasu) niezależnie od
odpowiedzi na `ping`. Po bezskutecznej próbie zatrzymania sterownika
kończy proces, aby następna operacja dostała świeży kontekst SDK.

## Przebieg skanu

NAPS2.Sdk otwiera urządzenie i przekazuje ustawienia. Sterownik przesyła
surowy obraz każdej strony do silnika zaraz po zeskanowaniu. Skan
z podajnika trwa do [wyczerpania papieru](#pusty-podajnik).

**Anulowanie** jest możliwe w dowolnej chwili. Dostarczone strony pozostają
ważne, a zadanie kończy się kategorią „anulowano”.

### Okno sterownika

Domyślnie jest ukryte. Na żądanie aplikacji użytkownik może wybrać ustawienia
w oknie sterownika (niski priorytet). Ustawienia skanowania z `paper_io`
i obie flagi wtedy nie obowiązują. Plugin nadal raportuje parametry stron.
Zamknięcie okna bez skanowania kończy zadanie bez stron i bez błędu.
[WIA 2.0](wia.md#okno-sterownika) dostarcza strony dopiero po zamknięciu okna.

## Droga obrazu

Program pomocniczy koduje każdą stronę w wybranym formacie i zapisuje ją
jako plik w **folderze skanów**. Pliki w tym folderze **należą do pluginu**.

Aplikacja sięga po obraz strony jeden raz, na jeden z dwóch sposobów:

- **Przez funkcję.** Aplikacja przekazuje funkcję, która dostaje ścieżkę
  pliku. Cała praca na pliku musi się skończyć przed powrotem z funkcji.
  Żeby zachować skan, aplikacja kopiuje go lub przenosi wewnątrz funkcji.
- **Jako dane w pamięci.** Plugin wczytuje plik i oddaje jego zawartość.

Zaraz potem plugin usuwa plik, także gdy funkcja aplikacji skończy się
błędem. Drugie sięgnięcie po tę samą stronę jest błędem. Stronę, której
aplikacja nie chce, może zwolnić bez odczytu.

Protokół zawsze przesyła strony pojedynczo, w kolejności skanowania.
Klient w Darcie przekazuje je aplikacji od razu lub zbiera i oddaje razem
po zakończeniu skanu.

### Folder skanów

Wszystkie skany trafiają do stałego miejsca: podfolderu `paper_io`
w systemowym folderze tymczasowym. Aplikacja nie może go zmienić.

Każda działająca instancja pluginu, czyli **sesja**, ma tam własny podfolder
o losowej nazwie (`paper_io\<sesja>`). Wszystko w tym podfolderze należy do
niej, więc sesja usuwa stamtąd pliki bez rozpoznawania ich po nazwie. Dwie
uruchomione kopie aplikacji i inne aplikacje używające pluginu nie wchodzą
sobie w drogę.

W podfolderze sesji każdy skan ma własny podfolder
(`paper_io\<sesja>\<skan>`), nazwany kolejnym numerem skanu w sesji, np.
`0001`. Strona należy do skanu, w którego podfolderze leży jej plik.

Obok podfolderu sesji leży **plik blokady** (`paper_io\<sesja>.lock`), który
sesja trzyma zablokowany przez cały czas działania. System zwalnia blokadę,
gdy proces się kończy, także po awarii. Podfolder z wolną blokadą należy
więc do sesji, której już nie ma.

Plugin usuwa:

- **plik strony** zaraz po tym, jak aplikacja z niego skorzysta lub go zwolni,
- **strony skanów swojej sesji, które skończyły się dawniej niż czas życia
  strony**, co godzinę, razem z podfolderem takiego skanu. Pusty podfolder
  zakończonego skanu znika przy najbliższym sprzątaniu, bez czekania na
  koniec czasu życia,
- **cały podfolder swojej sesji** przy zamknięciu pluginu,
- **podfoldery sesji, których już nie ma**, przy starcie, a od pierwszego
  skanu także co godzinę. To pozostałości po awarii aplikacji lub programu
  pomocniczego, także pliki zapisane tylko w części. Znikają przy najbliższym
  starcie dowolnej sesji.

W folderze `paper_io` plugin rusza tylko podfoldery i pliki blokady o nazwach
sesji. Niczego innego stamtąd nie usuwa.

Czas życia strony aplikacja ustawia w opcjach pluginu; domyślnie wynosi
24 godziny. Aplikacja, która przetwarza strony od razu, może go skrócić,
żeby szybciej zwalniać dysk. Sięgnięcie po stronę, której plik plugin już
usunął, jest błędem z informacją, że strona wygasła.

Czas życia liczy się **od końca skanu**, a stron trwającego skanu sprzątanie
nie rusza. Aplikacja, która odbiera strony razem po zakończeniu skanu,
dostaje je dopiero wtedy, więc wcześniej nie mogłaby po nie sięgnąć.
Koniec każdego skanu sesja pamięta tylko w pamięci procesu.
Sprzątanie działa co godzinę, więc krótszy czas życia nie zwalnia dysku
szybciej niż po godzinie.

Sprzątanie pomija plik, na którym właśnie pracuje funkcja aplikacji; ten
plik usuwa sama strona po zakończeniu funkcji. Pliku, którego nie da się
usunąć, bo coś trzyma go otwartym, plugin nie rusza; usunie go przy
następnym sprzątaniu.

O tym, na których plikach aplikacja pracuje, wie tylko jej własny proces.
Inne procesy widzą wyłącznie blokadę. Jeśli przy zamknięciu pluginu funkcja
aplikacji jeszcze pracuje na stronie, sesja trzyma więc blokadę do końca tej
funkcji i dopiero wtedy usuwa podfolder.

### Zużycie pamięci

Program pomocniczy przetwarza każdą stronę w obsłudze zdarzenia `PageEnd`
i zwalnia obraz po zapisie. Gdy klient wolno odbiera dane, zakodowane strony
czekają na dysku. W tym czasie SDK i sterownik TWAIN mogą nadal buforować
surowe dane w procesie roboczym i w hoście.

Podczas skanu host co około 250 ms sprawdza sumę pamięci prywatnej własnego
procesu i jego bezpośrednich procesów roboczych. Gdy pomiar przekroczy
domyślny próg 1536 MiB, host zleca anulowanie i zgłasza `outOfResources`.
Jest to próg reagowania. Pomiędzy pomiarami i podczas zatrzymywania sterownika
zużycie może wzrosnąć. Jeśli pomiar się nie powiedzie, host zapisuje ostrzeżenie
i kontynuuje skan. [Argumenty programu](../host/README.md#uruchamianie)
pozwalają zmienić próg i limit czasu.

Plugin nie trzyma obrazów w pamięci aplikacji. Aplikacja, która bierze
strony jako dane w pamięci, sama decyduje, ile ich trzyma naraz. Bez
kompresji kolorowa strona A4 w 300 DPI zajmuje około 26 MB, czyli około
5,2 GB dla 100 kartek dwustronnych. Przy dużych partiach warto brać strony
pojedynczo. Strony, po które aplikacja jeszcze nie sięgnęła, zajmują miejsce
na dysku.

## Błędy

Nazwy kategorii są robocze. Rozpoznanie przyczyny zależy od sterownika
i technologii. Poza [pustym podajnikiem](#pusty-podajnik) plugin nie zgaduje
przyczyny. Szczegóły rozpoznawania opisują [TWAIN](twain.md#błędy)
i [WIA](wia.md#błędy).

| Kategoria | TWAIN | WIA |
|---|---|---|
| brak papieru | `NoMedia` lub wniosek | pusty podajnik lub wniosek |
| zacięcie papieru | zgłoszone zacięcie | zgłoszone zacięcie |
| skaner niedostępny | brak sterownika na liście lub brak odpowiedzi przed skanem | urządzenie wyłączone, odłączone lub niewykryte |
| skaner zajęty | `MaxConnections` | skanera używa inny program |
| otwarta pokrywa | `Interlock` | zgłoszona otwarta pokrywa |
| skaner się nagrzewa | trafia do „nieznany” | skaner jeszcze niegotowy |
| błąd komunikacji | utrata odpowiedzi w trakcie skanu | przerwane połączenie lub błąd odczytu obrazu strony |
| ustawienie nieobsługiwane | odmowa przed skanem | odmowa przed skanem, w tym brak podajnika lub dupleksu |
| awaria sterownika | zakończenie lub zawieszenie programu pomocniczego albo procesu roboczego | zakończenie lub zawieszenie programu pomocniczego |
| brak zasobów | brak pamięci lub miejsca na dysku | brak pamięci lub miejsca na dysku |
| anulowano | aplikacja anulowała skan | aplikacja anulowała skan |
| nieznany | inny błąd z kodem TWAIN lub adnotacją o komunikacie sterownika | inny błąd z kodem WIA w opisie |

### Brak zasobów

Jeśli programowi pomocniczemu zabraknie pamięci lub miejsca w folderze
skanów, dostarczone strony pozostają ważne. Jeśli brak pamięci zakończy
proces, aplikacja dostanie błąd „awaria sterownika”.

### Pusty podajnik

Program pomocniczy stosuje tę samą regułę niezależnie od wyniku biblioteki.

- **Po co najmniej jednej stronie** pusty podajnik oznacza normalny koniec skanu.
- **Bez stron** pusty podajnik oznacza „brak papieru”. Program wnioskuje
  o tym także wtedy, gdy skan z podajnika zakończył się bez stron i bez błędu.

Reguła nie dotyczy anulowania („anulowano”) ani skanu z oknem sterownika,
w którym plugin nie zna wybranego źródła papieru.

## Diagnostyka i testy bez sprzętu

Program pomocniczy zapisuje dziennik w pliku wskazanym przez aplikację.
Pozwala to diagnozować problemy bez dostępu do skanera użytkownika.
Wirtualny silnik zwraca przygotowane obrazy bez sterownika i symuluje
błędy, w tym awarię programu pomocniczego. Służy do testów API, klienta
i protokołu.

## Rozmiar i licencja

- Program pomocniczy z NAPS2.Sdk zajmuje około 33 MB na dysku i powiększa
  spakowany instalator o około 13 MB. Pomiar wykonano na próbnym projekcie z
  NAPS2.Sdk 1.6.1.
- NAPS2.Sdk jest na licencji LGPL 2.1 lub nowszej. Biblioteka musi pozostać
  osobnym, wymienialnym plikiem, a do aplikacji trzeba dołączyć informację o
  licencji. Przed publikacją `paper_io` trzeba to opisać w jego dokumentacji.

## Znane braki i otwarte kwestie

- **Sprzęt.** Opisy obu technologii opierają się na API i kodzie NAPS2.Sdk
  1.6.1. Nie sprawdzono ich na fizycznych skanerach. Program pomocniczy
  sprawdzono na wirtualnym skanerze i na programowym sterowniku TWAIN
  (TWAIN2 FreeImage Software Scanner), a dla WIA tylko listę urządzeń.
- **Puste strony.** `paper_io` pozostawia wyłączone pomijanie pustych stron
  w bibliotece. NAPS2.Sdk nie wymusza jednak ich zachowania w sterowniku.
  Trzeba sprawdzić, czy sterownik nie pomija stron i nie zaburza par
  przód/tył w dupleksie.
- **Wyrównanie w podajniku.** Na sprzęcie trzeba dobrać wyrównanie obszaru
  skanu w poziomie (do lewej, do środka lub do prawej).
- **Opcje sterownika.** Plugin udostępnia tylko opisane ustawienia dostępne
  w NAPS2.Sdk. Nie obsługuje dowolnych opcji producenta.
- **Tryb czarno-biały.** Jeśli sterownik zwróci obraz w innym trybie,
  NAPS2.Sdk sama przekształca go na czarno-biały.
- **Jasność i kontrast.** Do ustalenia, czy udostępnić programową korektę
  gotowego obrazu w NAPS2.Sdk, aby uzyskać taki sam efekt na każdym skanerze.
- **TWAIN.** Do sprawdzenia pozostaje m.in. [udany skan przez sterownik 64-bitowy](twain.md#znane-ograniczenia-i-otwarte-kwestie).
