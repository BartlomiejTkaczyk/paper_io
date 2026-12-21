# Cele

Ten dokument opisuje, do czego służy `paper_io` i co ma osiągnąć. Jest celowo
nietechniczny. Sposób realizacji celów opisują pozostałe dokumenty w tym
folderze.

## Czym jest paper_io

`paper_io` to plugin Fluttera do skanowania papierowych dokumentów na Windows.
Daje aplikacji jeden sposób pracy ze skanerem, niezależnie od technologii, przez
którą skaner jest dostępny.

Pierwszą aplikacją, która z niego korzysta, jest Capturo: skanuje pliki
wypełnionych arkuszy ankiet. Sam plugin nie może w żaden sposób zależeć od
Capturo, żeby dało się go później opublikować.

## Dlaczego powstaje

Capturo skanuje obecnie przez `flutter_twain_scanner`. Ten plugin ma problemy,
których nie da się naprawić po stronie aplikacji:

- **Potrafi zamknąć całą aplikację.** Gdy sterownik skanera zawiedzie,
  aplikacja znika. Owinięcie wywołania w `try`/`catch` nie pomaga, bo awaria
  nigdy nie dociera do kodu aplikacji jako błąd.
- **Aplikacja nie może swobodnie wybrać ustawień skanu.** Nie da się sprawdzić,
  co skaner obsługuje, a potem wybrać ustawień dla skanu.
- **Aplikacja nie może wybrać, jak odbiera skan.** Skany zawsze przychodzą jako
  pliki, w jednym, stałym formacie obrazu.

## Cele

### 1. Problem ze skanerem nigdy nie zamyka aplikacji

Cokolwiek stanie się w skanerze albo jego sterowniku, aplikacja działa dalej, a
jej okno reaguje. Awaria dociera do aplikacji jako zwykły błąd, który można
obsłużyć. Trwający skan da się anulować.

### 2. O ustawieniach skanu decyduje aplikacja

Plugin mówi aplikacji, co dany skaner potrafi: na przykład jakie rozdzielczości,
tryby koloru i formaty papieru obsługuje, czy ma podajnik i czy skanuje
dwustronnie. Aplikacja wybiera ustawienia i przekazuje je pluginowi razem z
żądaniem skanu. Plugin przekazuje sterownikowi każde z nich wprost, a przy
każdej stronie podaje jej faktyczne parametry: rozdzielczość, wymiary i tryb
koloru.

Zestaw ustawień da się łatwo zapisać i wczytać, żeby aplikacja mogła oferować
nazwane profile skanowania. Przechowywanie profili to zadanie aplikacji, nie
pluginu.

Plugin nie zostawia żadnego ze swoich ustawień wartościom domyślnym
sterownika. Nie każde ustawienie da się jednak potwierdzić: skaner może część z
nich pominąć bez sygnału. Dokumenty techniczne wymieniają wprost, czego nie da
się potwierdzić.

### 3. Aplikacja decyduje, jak odbiera skan

Dla każdego skanu aplikacja wybiera:

- **Dokąd trafia obraz:** do pliku na dysku albo jako dane w pamięci.
- **Format obrazu.**
- **Kiedy przychodzą strony:** pojedynczo, w miarę skanowania, albo wszystkie
  razem po zakończeniu skanu.

### 4. Błędy są zrozumiałe

Aplikacja potrafi rozróżnić problemy, na przykład: brak papieru w podajniku,
zacięcie papieru, skaner odłączony, skaner zajęty. Dzięki temu może pokazać
użytkownikowi konkretny komunikat zamiast ogólnego.

### 5. Działa z możliwie wieloma skanerami

Plugin od początku obsługuje TWAIN i WIA. SDK producentów skanerów mogą dojść
później.

### 6. Jeden sposób użycia, niezależnie od technologii

Aplikacja używa tych samych wywołań i dostaje te same rodzaje wyników dla
każdego skanera. Nie musi wiedzieć, której technologii używa dany skaner.

### 7. Okno sterownika jest domyślnie ukryte

Skanowanie przebiega bez pokazywania okna ustawień producenta. Pokazanie go
jest dostępne jako opcja. Ta opcja ma niski priorytet.

## Główny przypadek użycia

Główny przypadek użycia to skanowanie pliku kartek przez podajnik dokumentów,
dwustronnie. Skanowanie pojedynczych kartek z szyby jest obsługiwane, ale
drugorzędne.

## Czego paper_io nie robi

- **Drukowanie.** Capturo nadal używa pakietu `printing`.
- **Odczytywanie treści skanu.** Rozpoznawanie znaczników, kody QR i każda inna
  analiza obrazu należą do aplikacji.
- **Tworzenie plików PDF ze skanów.**
- **Przechowywanie profili skanowania.**
- **Systemy inne niż Windows.**

## Po czym poznamy, że się udało

- Capturo skanuje przez `paper_io`, a `flutter_twain_scanner` jest z niego
  usunięty.
- Awaria sterownika skanera w trakcie skanu zostawia Capturo uruchomione i
  pokazuje komunikat o błędzie.
- Plik 100 kartek jest skanowany dwustronnie przez podajnik bez wywrotki i bez
  zgubionej strony.
- Ten sam kod aplikacji skanuje na co najmniej jednym skanerze przez TWAIN i na
  co najmniej jednym przez WIA.

## Skanery, które muszą działać

Do ustalenia. Lista modeli skanerów, z którymi `paper_io` musi działać, zostanie
tu dopisana.
