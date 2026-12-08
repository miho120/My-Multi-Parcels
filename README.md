# My Multi Parcels

Natywna aplikacja iOS (tylko iPhone), która zbiera paczki z **wielu numerów telefonów** i **wielu przewoźników**
na jednej liście — bez wpisywania numerów przesyłek i bez własnego serwera.

Logujesz się do przewoźników tak jak w ich aplikacjach (numer telefonu + kod SMS albo strona logowania),
osobno dla każdego numeru. Aplikacja sama pobiera paczki, wylicza termin dostawy i powiadamia o zmianach statusu.

## Co potrafi

- **Lista paczek** w „skórkach” przewoźników: logo, kolor marki, status, pasek postępu, termin, kod odbioru.
- **Numery telefonów** z aliasem i kolorem (np. „Prywatny”, „Firma”) — kolorowa etykieta na każdej karcie;
  numer można jednym dotknięciem wyłączyć z listy.
- **Filtry, sortowanie, grupowanie**: zakres (aktywne / do odbioru / w drodze / historia), przewoźnik, numer;
  sortowanie po oczekiwanej dostawie (domyślnie), dacie nadania, ostatniej zmianie, przewoźniku, nazwie;
  grupowanie po numerze, przewoźniku, terminie albo statusie. Wszystko zapamiętywane między uruchomieniami.
- **Szczegóły paczki**: historia jako oś czasu, kod odbioru i kod QR (pełny ekran z podbitą jasnością),
  punkt odbioru z nawigacją, przybliżona mapa trasy, nadawca, własna nazwa, ukrywanie.
- **Powiadomienia** o każdej zmianie statusu, z ustawieniami na trzech poziomach: ogólne → numer → paczka.
  Do tego przypomnienie o kończącym się terminie odbioru i plakietka z liczbą paczek do odbioru.
- **Oczekiwana data dostawy**: z danych przewoźnika, a gdy ich brak — szacowana (dni robocze, polskie święta).
- **Ręczne dodawanie** paczki po numerze, z rozpoznawaniem przewoźnika.
- **Motyw** systemowy / jasny / ciemny, wygląd iOS 26 (Liquid Glass), animacje (z opcją ograniczenia ruchu).
- **iCloud**: numery, aliasy, ustawienia i paczki ręczne synchronizują się między urządzeniami.
  Tokeny logowania zostają wyłącznie w pęku kluczy urządzenia.
- **Skróty**: akcja „Odśwież paczki” do własnych automatyzacji.
- Eksport/import konfiguracji, dziennik synchronizacji, tryb demo.

## Przewoźnicy

| Przewoźnik | Paczki z konta (automatycznie) | Logowanie | Ręcznie po numerze |
|---|---|---|---|
| InPost | tak | strona InPost (numer + SMS) | tak |
| DPD | tak | numer + kod SMS | tak |
| DHL | tak | numer + kod SMS | z własnym kluczem API |
| ORLEN Paczka | tak | numer + kod SMS | tak |
| GLS | tak | strona myGLS (numer + hasło) | tylko link do strony |
| Pocztex / Poczta Polska | tak | strona Pocztex (e-mail + hasło) | tak |
| FedEx | — | — | krajowe bez klucza; międzynarodowe z kluczem |
| UPS | — | — | z własnym kluczem API |
| Allegro *(eksperymentalnie)* | zamówienia i ich przesyłki | strona Allegro (login + hasło) | — |

Klucze API (darmowe konta deweloperskie DHL / UPS / FedEx) wpisuje się w *Ustawienia → Śledzenie po numerze*.
Bez klucza paczka jest na liście z przyciskiem otwierającym stronę przewoźnika.

Aplikacja korzysta z **nieoficjalnych API** — tych samych, których używają aplikacje przewoźników
(na podstawie integracji Home Assistant [Inpost-Paczkomaty](https://github.com/Home-Labs-PL/Inpost-Paczkomaty)
i [polish_shipment_tracking](https://github.com/stirante/polish_shipment_tracking)). Mogą się zmienić bez uprzedzenia;
wtedy pomaga *Ustawienia → Dziennik synchronizacji*.

### Allegro (eksperymentalnie)

Allegro nie ma API dla kupujących, więc aplikacja — tak jak integracja Home Assistant — korzysta z sesji strony:
logujesz się na stronie Allegro we wbudowanej przeglądarce, a ciasteczko sesji trafia do pęku kluczy.
Konto dodajesz jak przewoźnika: *Numery → Dodaj przewoźnika → Allegro*.

- Każda przesyłka zamówienia pojawia się jako paczka właściwego przewoźnika (InPost, DPD, UPS…) z nazwą kupionego
  przedmiotu i sprzedawcą — także u przewoźników, do których nie da się zalogować, i jeszcze przed nadaniem
  („zamówienie w przygotowaniu”).
- Gdy tę samą przesyłkę zwraca konto przewoźnika, zostaje jeden wpis: dane przewoźnika (dokładniejsze)
  uzupełnione o nazwę przedmiotu z Allegro.
- Allegro pokazuje 25 ostatnich zamówień; sesja wygasa co jakiś czas i wtedy aplikacja poprosi o ponowne logowanie.
  Strona może też poprosić o captcha — to normalne przy logowaniu w aplikacji.

## Budowanie

Wymagania: Xcode 27 (projekt otworzy się też w Xcode 26), iOS 26 lub nowszy, płatne konto Apple Developer
(iCloud i TestFlight).

1. Sklonuj repozytorium i skopiuj plik z ustawieniami podpisywania:
   ```sh
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   ```
2. W `Config/Local.xcconfig` wpisz swój identyfikator zespołu (`DEVELOPMENT_TEAM`) i — jeśli chcesz — własny
   `PRODUCT_BUNDLE_IDENTIFIER`. Plik jest w `.gitignore`, więc `git pull` nie będzie z nim kolidował.
3. Otwórz `MyMultiParcels.xcodeproj`, wybierz swój telefon i uruchom (⌘R).
   Xcode sam utworzy profil z uprawnieniem iCloud (key-value storage).
4. TestFlight: *Product → Archive → Distribute App → TestFlight (Internal Only)*.
   Build TestFlight działa 90 dni — aplikacja przypomni tydzień przed końcem.

Tryb demo (przykładowe dane, bez sieci): uruchom z argumentami `-demo 1`
(*Product → Scheme → Edit Scheme → Run → Arguments*). Dodatkowy argument `-screen <nazwa>` otwiera od razu wybrany
ekran (lista nazw: `App/Demo/DemoDirector.swift`) — tak powstają zrzuty ekranu w CI.

### Czy API przewoźników nadal działają?

Integracje korzystają z nieoficjalnych API, więc warto umieć szybko sprawdzić, czy coś się nie zmieniło:

- w aplikacji: *Ustawienia → Dziennik synchronizacji → Sprawdź połączenia*,
- z terminala (macOS albo Linux): `swift run --package-path Packages/ParcelKit parcelctl probe`.

Sprawdzane są wyłącznie publiczne kroki — strony logowania, serwery API bez tokenu, wyzwanie proof-of-work DHL,
token aplikacji ORLEN i śledzenie po numerze. Test niczego nie loguje i nie wysyła SMS-ów.
`parcelctl track <przewoźnik> <numer>` śledzi przesyłkę tym samym kodem co aplikacja.

## Pierwsze uruchomienie — lista kontrolna

1. Zakładka **Numery** → dodaj numer, nadaj nazwę i kolor.
2. **Zaloguj do przewoźnika** dla każdego numeru (InPost, DPD, DHL, ORLEN, GLS, Pocztex; opcjonalnie Allegro).
3. Zezwól na powiadomienia; w *Ustawienia → Powiadomienia* wyślij powiadomienie testowe.
4. Wróć do zakładki **Paczki** i pociągnij listę w dół, żeby odświeżyć.
5. W *Ustawienia → Sprawdzanie paczek* ustaw odstępy odświeżania.
6. (Zalecane) W aplikacji **Skróty** dodaj automatyzację z akcją „Odśwież paczki” — patrz niżej.

Logowań nie dało się przetestować automatycznie (wymagają Twoich kodów SMS i haseł). Są przeniesione z działających
integracji i pokryte testami na nagranych odpowiedziach; gdyby któreś nie zadziałało, przyczynę pokaże dziennik
synchronizacji.

## Powiadomienia bez serwera — ograniczenia

Aplikacja nie ma backendu, więc nie dostaje prawdziwych powiadomień push. Zmiany wykrywa, gdy:

- jest otwarta (odświeża co ustawiony odstęp),
- iOS obudzi ją w tle — system sam decyduje kiedy, zwykle kilka razy dziennie; po wymuszonym zamknięciu aplikacji
  (przesunięcie w górę w przełączniku aplikacji) albo w trybie niskiego zużycia energii — wcale,
- uruchomi ją automatyzacja ze **Skrótów**.

Automatyzacje, które wyraźnie poprawiają szybkość powiadomień (*Skróty → Automatyzacja → Nowa*):

- **Wiadomość** od nadawcy „InPost” / „DPD” / „DHL”… → akcja „Odśwież paczki” (uruchamiaj od razu),
- **Pora dnia** — np. co godzinę między 8:00 a 20:00,
- **Ładowarka** podłączona, **CarPlay** połączone, przyjście do domu.

Przypomnienia o terminie odbioru są planowane z wyprzedzeniem i działają także bez sieci.

## Architektura

```
MyMultiParcels.xcodeproj   projekt pisany ręcznie (folder synchronizowany App/, lokalny pakiet)
Config/                    Info.plist, entitlements, Signing.xcconfig (+ lokalny Local.xcconfig)
App/                       widoki SwiftUI i cienkie adaptery iOS (Keychain, iCloud, powiadomienia, zadania w tle)
Packages/ParcelKit/
  Sources/ParcelKit        modele, HTTP, krypto, przewoźnicy, śledzenie po numerze, termin dostawy, geografia
  Sources/ParcelAppCore    stan aplikacji, lista, scalanie, powiadomienia, synchronizacja iCloud, dane demo
  Sources/parcelctl        narzędzie wiersza poleceń
  Tests/                   testy na nagranych odpowiedziach przewoźników
ci/, .github/workflows/    budowanie i testy
```

Cała logika jest w pakiecie Swift bez zależności zewnętrznych — kompiluje się i testuje także na Linuksie:

```sh
cd Packages/ParcelKit
swift build -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors
swift test
```

CI: testy pakietu na Linuksie przy każdym pushu; budowanie aplikacji na macOS tylko na żądanie
(ręcznie albo gdy komunikat commita zawiera `[ios]` / `[ios-shots]`), bo w prywatnym repozytorium minuty macOS
liczą się dziesięciokrotnie. `[ios-shots:list,detail]` ogranicza zrzuty do wymienionych ekranów.

## Prywatność

- Brak serwera, analityki i śledzenia. Aplikacja łączy się wyłącznie z serwerami przewoźników (i Allegro, jeśli dodasz konto).
- Tokeny, ciasteczka sesji i klucze API są w pęku kluczy urządzenia (bez synchronizacji iCloud) i nie trafiają
  do eksportu konfiguracji ani do dziennika.
- Dziennik synchronizacji zapisuje tylko metodę, adres, kod odpowiedzi i czas żądań; numery telefonów są maskowane.

## Uwagi

Aplikacja powstała do użytku prywatnego. Nazwy i logotypy przewoźników są znakami towarowymi ich właścicieli
i służą wyłącznie do oznaczenia przesyłek danego przewoźnika. Dane miejscowości do mapy pochodzą z
[GeoNames](https://www.geonames.org/) (CC BY 4.0).
