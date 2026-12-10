# CarPlay

Multi Parcels pokazuje paczki w samochodzie na dwa sposoby.

## 1. Widżet

iOS 26 pokazuje w CarPlay widżety ekranu początkowego. Mały widżet „Paczki” jest dostępny bez żadnych
dodatkowych zgód: na ekranie widżetów CarPlay wystarczy go dodać. Pokazuje paczki do odbioru i w drodze,
nigdy nie pokazuje kodów odbioru.

## 2. Aplikacja na ekranie samochodu

Apple przyznał aplikacji uprawnienie CarPlay w kategorii **Driving Task**
(`com.apple.developer.carplay-driving-task`). Kod jest w `App/CarPlay/`, a logika i teksty w
`Packages/ParcelKit/Sources/ParcelAppCore/CarPlay/` (z testami).

Co potrafi:

- lista paczek **gotowych do odbioru** (najpierw te, którym kończy się termin), z odświeżaniem,
- karta paczki: stan, termin, punkt odbioru, adres, opcjonalnie kod odbioru,
- „Prowadź do punktu” - otwiera trasę na ekranie samochodu: w aplikacji do nawigacji wybranej w ustawieniach,
  jeśli działa ona w CarPlay i jest zainstalowana, a w pozostałych przypadkach w Mapach Apple,
- „Otwórz skrytkę” - zdalne otwarcie skrytki tam, gdzie przewoźnik na to pozwala.

Paczek w drodze na ekranie samochodu nie ma celowo: kategoria Driving Task pozwala tylko na to, co pomaga
w samej jeździe. Zostają w widżecie i w telefonie.

Zasady bezpieczeństwa są takie same jak w telefonie i nie da się ich obejść z samochodu:

- skrytkę można otworzyć tylko przy automacie (do 100 m, świeża i dokładna pozycja telefonu),
- zawsze po osobnym potwierdzeniu z nazwą punktu,
- tylko gdy aplikacja w telefonie jest odblokowana (blokada Face ID obowiązuje także tutaj),
- kody odbioru są w CarPlay domyślnie ukryte - ekran samochodu widzą pasażerowie. Włącza się je
  w Ustawieniach -> CarPlay albo Ustawieniach -> Blokada aplikacji.

### Zasady Apple, których pilnuje kod

Źródło: „CarPlay Developer Guide” (developer.apple.com/carplay), część o aplikacjach Driving Task.

- Tylko systemowe szablony dozwolone w tej kategorii: lista, informacja, potwierdzenie. Inny szablon kończy się
  wyjątkiem w czasie działania.
- Najwyżej dwa szablony w głąb (lista -> karta paczki); od iOS 26.4 limit to trzy. Koordynator nie wypchnie
  drugiej karty, dopóki pierwsza jest na stosie, i nie pokaże dwóch okien potwierdzenia naraz.
- Żaden tekst nie każe sięgać po iPhone’a. Komunikaty opisują stan („Aplikacja jest zablokowana”, „Ukryty”),
  a wszystko, co widać w samochodzie, da się tam dokończyć.
- Dane odświeżają się na żądanie i przy powrocie do listy, nie częściej niż co 10 sekund na konto
  (limity `AppStore.refresh`).
- Trasa otwiera się przez `CPTemplateApplicationScene.open`, czyli na ekranie samochodu, a nie w telefonie.
- Jedna kategoria CarPlay na aplikację - Apple nie pozwala ich łączyć (pilnuje tego `tools/test_asc.py`).

### Jednorazowo w portalu Apple

Sama zgoda Apple nie wystarcza: uprawnienie trzeba jeszcze zaznaczyć przy identyfikatorze aplikacji. Tego
kroku nie da się zrobić przez API, więc CI go nie wykona.

1. developer.apple.com -> Account -> Certificates, Identifiers & Profiles -> Identifiers.
2. Wybierz identyfikator aplikacji (`com.miho120.MyMultiParcels`).
3. Zaznacz przyznane uprawnienie CarPlay - pozycję z „CarPlay” i „Driving Task” w nazwie na liście
   Capabilities, a jeśli jej tam nie ma, w zakładce Additional Capabilities - i kliknij Save.

Profili nie trzeba odświeżać ręcznie: `ci/asc.py` tworzy nowe przy każdej wysyłce.

### Jak CI sprawdza uprawnienie

`ci/asc.py` porównuje uprawnienia CarPlay z `Config/MyMultiParcels.entitlements` ze świeżym profilem:

- profil ma uprawnienie - build powstaje z aplikacją CarPlay, a `ci/testflight.sh` sprawdza, czy uprawnienie
  jest w podpisanym archiwum (komunikat „…z aplikacją CarPlay”),
- profil go nie ma - wysyłka się nie wysypuje: `ci/testflight.sh` pomija klucz w tym jednym buildzie, a przebieg
  dostaje ostrzeżenie z instrukcją z poprzedniego punktu (komunikat „…bez aplikacji CarPlay”).

Tryb `check` workflow „TestFlight” robi to samo bez budowania, więc stan uprawnienia widać w minutę i bez
minut macOS.

Przy budowaniu lokalnie z automatycznym podpisem Xcode sam pobierze profil; jeśli uprawnienie nie jest
zaznaczone w portalu, zgłosi błąd podpisu.

### Czego nie sprawdzono

Aplikacja na ekranie samochodu nie była jeszcze uruchamiana - ani w samochodzie, ani w symulatorze CarPlay
(CI buduje ją i podpisuje, ale nie ma jak dotknąć ekranu samochodu). Pierwsze uruchomienie w TestFlight jest
więc testem: lista, karta paczki, „Prowadź do punktu” i „Otwórz skrytkę” wymagają sprawdzenia w aucie albo
w symulatorze (I/O -> External Displays -> CarPlay).

Przed zgłoszeniem wersji do App Store warto dopisać w notatkach dla recenzenta, do czego służy aplikacja
w CarPlay: pokazuje paczki czekające w punktach odbioru, prowadzi do punktu i otwiera skrytkę po dojechaniu.
