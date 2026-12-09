# CarPlay

Multi Parcels pokazuje paczki w samochodzie na dwa sposoby.

## 1. Widżet (działa od razu)

iOS 26 pokazuje w CarPlay widżety ekranu początkowego. Mały widżet „Paczki” jest dostępny bez żadnych
dodatkowych zgód: na ekranie widżetów CarPlay wystarczy go dodać. Pokazuje paczki do odbioru i w drodze,
nigdy nie pokazuje kodów odbioru.

## 2. Aplikacja na ekranie samochodu (wymaga zgody Apple)

Kod jest gotowy (`App/CarPlay/`), ale ikona aplikacji pojawi się w aucie dopiero wtedy, gdy Apple przyzna
uprawnienie CarPlay. Do tego czasu ta część jest uśpiona i w niczym nie przeszkadza.

Co potrafi:

- lista paczek pogrupowana według stanu (do odbioru, w doręczeniu, w drodze) z odświeżaniem,
- karta paczki: stan, punkt odbioru, termin, opcjonalnie kod odbioru,
- „Prowadź do punktu” - otwiera nawigację w Mapach,
- „Otwórz skrytkę” - zdalne otwarcie skrytki tam, gdzie przewoźnik na to pozwala.

Zasady bezpieczeństwa są takie same jak w telefonie i nie da się ich obejść z samochodu:

- skrytkę można otworzyć tylko przy automacie (do 100 m, świeża i dokładna pozycja telefonu),
- zawsze po osobnym potwierdzeniu z nazwą punktu,
- tylko gdy aplikacja w telefonie jest odblokowana (blokada Face ID obowiązuje także tutaj),
- kody odbioru są w CarPlay domyślnie ukryte - ekran samochodu widzą pasażerowie. Włącza się je
  w Ustawieniach -> CarPlay albo Ustawieniach -> Blokada aplikacji.

### Jak uzyskać uprawnienie

1. Wejdź na stronę Apple „CarPlay - Request Entitlement” (developer.apple.com/contact/carplay) i złóż wniosek
   z konta, które publikuje aplikację.
2. Kategoria: **Driving Task**. Uzasadnienie: aplikacja pomaga kierowcy w zadaniu związanym z jazdą -
   pokazuje, które paczki czekają w punktach odbioru po drodze, prowadzi do punktu i otwiera skrytkę po
   dojechaniu na miejsce. Interfejs to wyłącznie systemowe szablony (lista, karta informacji, potwierdzenie).
3. Apple odpowiada e-mailem, zwykle po kilku dniach do kilku tygodni. Może odmówić albo zaproponować inną
   kategorię.

### Po uzyskaniu zgody

1. W portalu deweloperskim włącz uprawnienie CarPlay dla identyfikatora aplikacji i odśwież profil.
2. Dodaj do `Config/MyMultiParcels.entitlements` klucz `com.apple.developer.carplay-driving-task` o wartości
   `true`.
3. Zbuduj i wyślij nową wersję. Scena CarPlay jest już zarejestrowana w `AppDelegate`
   (`application(_:configurationForConnecting:options:)`), więc nic więcej nie trzeba zmieniać.
4. Sprawdź w symulatorze (I/O -> External Displays -> CarPlay) albo w samochodzie.

Uprawnienia nie ma w repozytorium celowo: dodane przed zgodą Apple zablokowałoby podpisywanie aplikacji.

### Czego nie sprawdzono

Ta część nie była uruchamiana na urządzeniu ani w symulatorze - bez uprawnienia system nie tworzy sceny
CarPlay. Po uzyskaniu zgody trzeba ją przetestować przed publikacją.
