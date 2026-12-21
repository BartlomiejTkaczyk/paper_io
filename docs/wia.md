# WIA

WIA (Windows Image Acquisition) jest wbudowana w Windows. W `paper_io`
pełni rolę zapasową, gdy sterownik [TWAIN](twain.md) nie działa lub go brakuje.
Preferowaną technologię wybiera aplikacja.

Opis opiera się na API i kodzie NAPS2.Sdk 1.6.1, bez testów na fizycznym
skanerze. Informacje wynikające z ogólnej wiedzy o WIA oznaczono jako
„do potwierdzenia”.

## Jak to działa pod spodem

```
paper_io_host.exe → NAPS2.Sdk → WIA (usługa Windows) → sterownik → skaner
```

Program pomocniczy obsługuje WIA bez podziału na sterowniki 32- i 64-bitowe.
Procesu roboczego NAPS2 wymaga tylko [okno WIA 1.0](#okno-sterownika).
Usługa Windows uruchamia sterownik (do potwierdzenia), więc jego awaria
nie powinna zamknąć programu pomocniczego.

NAPS2.Sdk wybiera wersję WIA. Po określonym błędzie skanu w wersji 2.0
biblioteka ponawia go w wersji 1.0.

## Lista urządzeń

Urządzeniem jest skaner zarejestrowany w WIA. **Trwały identyfikator nadany
przez Windows** pozwala odróżnić dwa skanery tego samego modelu. Nazwa służy
tylko do wyświetlania. W razie jej braku biblioteka wyświetla „nieznany skaner”.
Lista może zawierać niedostępny skaner sieciowy (zaobserwowano).

## Możliwości urządzenia

| Możliwość we wspólnym modelu | Skąd pochodzi w WIA |
|---|---|
| szyba, podajnik, dupleks | zgłasza je urządzenie |
| rozdzielczości | lista wartości albo zakres (od, do, krok) rozdzielczości poziomej |
| tryby koloru | kolor, odcienie szarości, czarno-biały |
| maksymalny obszar skanu | maksymalny rozmiar zgłaszany dla danego źródła papieru |
| producent, model | dane urządzenia, bez numeru seryjnego |

NAPS2.Sdk odczytuje rozdzielczości, tryby koloru i obszar skanu z elementów
`Flatbed` i `Feeder` w WIA 2.0. W starszych sterownikach WIA 1.0 bez tych
elementów znane są tylko źródła papieru. Pozostałe możliwości są nieznane
i plugin nie może ich sprawdzić przed skanem. Dupleks korzysta z danych
podajnika zgodnie ze [wspólnym modelem](architecture.md#wspólny-model).

## Ustawienia skanu

Poniższa tabela uzupełnia [wspólne zasady](architecture.md#ustawienia-skanu)
dla skanu bez okna sterownika.

| Ustawienie we wspólnym modelu | Co dzieje się w WIA |
|---|---|
| źródło: szyba | wybierany jest element „szyba” urządzenia |
| źródło: podajnik | wybierany jest podajnik, tylko przednia strona, wszystkie kartki |
| źródło: dupleks | wybierany jest podajnik, obie strony, wszystkie kartki |
| format kartki | szerokość i wysokość obszaru skanu w pikselach |
| jasność i kontrast | wartość przekazywana wraz z zakresem od −1000 do 1000 |

NAPS2.Sdk wykrywa brak wymaganego podajnika lub dupleksu przed skanem.
Dodatkowo sama ogranicza format do obszaru skanu. Jeśli sterownik odrzuci
przekazywaną wartość, biblioteka zapisuje to w dzienniku i kontynuuje skan.

## Przebieg skanu

W [zwykłym skanie](architecture.md#przebieg-skanu) WIA podaje postęp
bieżącej strony w procentach.

## Okno sterownika

Przy [włączonym oknie](architecture.md#okno-sterownika) przebieg zależy
od wersji WIA.

- **WIA 2.0.** Windows pokazuje własne okno i zapisuje strony do plików
  tymczasowych. **Dopiero po zamknięciu okna** biblioteka wczytuje obrazy
  i usuwa pliki.
- **WIA 1.0.** Okno ustawień działa w procesie `NAPS2.Worker.exe`.
  Po jego zamknięciu skan przebiega zwykłą drogą.

## Błędy

WIA pozwala rozpoznać wszystkie kategorie ze [wspólnej tabeli](architecture.md#błędy),
w tym zajętość i nagrzewanie skanera.

Gdy skan z podajnika kończy się bez stron, NAPS2.Sdk sama zgłasza pusty
podajnik. Program pomocniczy nie odróżni tego wniosku od sygnału skanera.
W obu przypadkach stosuje [regułę pustego podajnika](architecture.md#pusty-podajnik).

## Znane ograniczenia i otwarte kwestie

- **Strona bez danych.** Biblioteka odnotowuje w dzienniku i pomija stronę,
  dla której WIA nie przesłała danych. Może to zaburzyć pary przód/tył
  w dupleksie. Trzeba sprawdzić, czy zdarza się to na sprzęcie, niezależnie
  od [pomijania pustych stron](architecture.md#znane-braki-i-otwarte-kwestie).
- **Niedostępny skaner.** Dla skanera sieciowego, z którym Windows nie mógł
  się połączyć, odczyt możliwości zakończył się błędem „nieznany” zamiast
  „skaner niedostępny”. Biblioteka nie dostała od WIA rozpoznawalnego kodu.
- **Jasność i kontrast.** Nie sprawdzono, jak biblioteka przelicza wartości
  na zakres sterownika.
- **Szerokość obszaru skanu.** Oprócz wyrównania w poziomie biblioteka
  oferuje korektę szerokości dla WIA. `paper_io` na razie z niej nie korzysta.
