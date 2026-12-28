# Program pomocniczy `paper_io_host.exe`

Program w C#, który prowadzi skanowanie poza procesem aplikacji. Rolę opisuje
[architektura](../docs/architecture.md), komunikaty [protokół](../docs/protocol.md).

## Budowanie i testy

Wymaga .NET SDK. Program celuje w .NET Framework 4.6.2, 64 bity.

```
dotnet build host/PaperIo.Host.sln
dotnet test  host/PaperIo.Host.sln
```

Testy nie potrzebują skanera. Część z nich uruchamia zbudowany
`paper_io_host.exe` z wirtualnym skanerem i rozmawia z nim przez protokół.
Dwa uruchamiają go z prawdziwym silnikiem. Pierwszy pyta o listę skanerów
tego komputera. Drugi skanuje testowym sterownikiem organizacji TWAIN
(TWAIN2 FreeImage Software Scanner) i jest pomijany, gdy sterownika nie ma.

## Uruchamianie

Program nie ma okna i czeka na żądania na standardowym wejściu. Wszystko,
czego potrzebuje zwykły klient, przychodzi w żądaniu `hello`. Wiersz poleceń
służy do testów, diagnostyki i zmiany domyślnych limitów.

| Argument | Znaczenie |
|---|---|
| `--engine=naps2` | prawdziwe sterowniki TWAIN i WIA (domyślnie) |
| `--engine=virtual` | wirtualne skanery, bez sterowników |
| `--engine=naps2+virtual` | prawdziwe i wirtualne skanery na jednej liście |
| `--virtual-scenario=<plik>` | opis wirtualnych skanerów; bez niego trzy wbudowane |
| `--prefer-twain64` | dla sterownika TWAIN w obu wersjach wybiera 64-bitową |
| `--scan-memory-mib=<liczba>` | próg pamięci prywatnej hosta i workerów podczas skanu, domyślnie 1536 MiB |
| `--scan-timeout-seconds=<liczba>` | dopuszczalny czas bez postępu i bez nowej strony, domyślnie 120 s, pomijany przy oknie sterownika |
| `--list-timeout-seconds=<liczba>` | czas na listę urządzeń dla każdego źródła (TWAIN x86, TWAIN x64, WIA), domyślnie 20 s; także na odszukanie identyfikatora TWAIN przed odczytem możliwości i przed skanem z oknem sterownika |
| `--caps-timeout-seconds=<liczba>` | czas na odczyt możliwości, domyślnie 30 s; odszukanie identyfikatora TWAIN ma osobny limit |
| `worker <pid>` | tryb procesu roboczego; tak NAPS2.Sdk uruchamia drugą kopię programu dla [64-bitowych sterowników TWAIN](../docs/twain.md#sterowniki-32-bitowe-i-64-bitowe) |

Do ręcznych prób służy `tool/host_probe.py`, np.
`python tool/host_probe.py list`.

Dziennik trafia do pliku z `hello`. 64-bitowy proces roboczy pisze do pliku
obok, z `.worker64` przed rozszerzeniem. Po skanie wpis
`Peak sampled private memory` podaje największą zaobserwowaną sumę pamięci
prywatnej hosta i workerów, o ile skan trwał wystarczająco długo na pomiar.
Argumenty limitów przyjmują dodatnie liczby całkowite. Inna wartość kończy
program kodem 64, tak jak nieznany argument.
[Opis limitów](../docs/protocol.md#limity-czasu) wyjaśnia zakończenie
procesu z kodem 4.

## Wirtualne skanery

Wbudowane: `virtual-duplex` (skan bez błędów), `virtual-empty-feeder`
(pusty podajnik) i `virtual-paper-jam` (zacięcie po dwóch stronach).

Z `--engine=naps2+virtual` lista zawiera skanery tego komputera, a po nich
wirtualne. Żądanie dla skanera ze scenariusza trafia do wirtualnego silnika,
każde inne do sterowników. Gdy sterowników nie da się odpytać, lista zawiera
same wirtualne skanery. Aplikacja odróżnia wirtualne skanery po
identyfikatorze, więc w scenariuszu dla tego trybu warto zaczynać go od
`virtual-`, jak we wbudowanych.

Plik scenariusza opisuje własne skanery:

```json
{
  "listFailure": null,
  "listDelayMs": 0,
  "devices": [
    {
      "id": "a",
      "name": "Skaner A",
      "technology": "twain",
      "capabilities": { "paperSources": ["flatbed", "feeder"], "feeder": { "resolutions": [200, 300] } },
      "capabilitiesFailure": null,
      "scan": { "sheets": 5, "failAfterPages": 2, "failure": { "category": "paperJam", "message": "jam" } }
    }
  ]
}
```

`capabilities` ma kształt wyniku `getCapabilities`. Brak pola oznacza
„nieznane”. `listFailure`, `capabilitiesFailure` i `failure` mają pola
`category` i `message`. `listDelayMs` opóźnia każdą listę urządzeń, jak wolny
sterownik.

| Pole `scan` | Znaczenie |
|---|---|
| `sheets` | kartki w podajniku, domyślnie 3; szyba daje zawsze jedną stronę, dupleks dwie na kartkę |
| `driverUiPages` | liczba stron przy oknie sterownika; domyślnie jak `sheets` |
| `pageDelayMs` | przerwa przed każdą stroną |
| `failAfterPages`, `failure` | błąd po tylu dostarczonych stronach; bez `failAfterPages` przed pierwszą |
| `crashAfterPages` | nagłe zakończenie programu pomocniczego |
| `hangAfterPages` | zawieszenie; z `ignoreCancel: true` nie reaguje też na anulowanie |
| `actualResolution`, `actualColorMode` | sterownik po cichu ignoruje żądane ustawienie |
