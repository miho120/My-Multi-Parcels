# CarPlay

Multi Parcels pokazuje paczki w samochodzie na dwa sposoby.

## 1. Widżet

iOS 26 pokazuje w CarPlay widżety ekranu początkowego. Mały widżet „Paczki” jest dostępny bez żadnych
dodatkowych zgód: na ekranie widżetów CarPlay wystarczy go dodać. Pokazuje paczki do odbioru i w drodze,
nigdy nie pokazuje kodów odbioru.

## 2. Aplikacja na ekranie samochodu

Apple przyznał aplikacji uprawnienie CarPlay w kategorii **Driving Task**
(`com.apple.developer.carplay-driving-task`). Kod jest w `ios/App/CarPlay/`, a logika i teksty w
`shared/ParcelKit/Sources/ParcelAppCore/CarPlay/` (z testami).

Co potrafi:

- lista **aktywnych paczek** - ta sama co „Aktywne” w telefonie, w sekcjach według statusu: „Do odbioru”
  (najpierw te, którym kończy się termin), „Wymaga uwagi”, „W doręczeniu”, „W drodze” i dalsze - z odświeżaniem,
- przy więcej niż jednym numerze każdy wiersz zaczyna się od nazwy numeru, do którego należy paczka
  („Prywatny · InPost · W drodze”); paczka udostępniona przez kogoś zawsze pokazuje, od kogo jest.
  Nazwa stoi na początku, bo koniec linii ekran samochodu ucina,
- paczka czekająca w punkcie ma w drugiej linii punkt i jego adres: „Prywatny · WAW123M · Polna 5 · do jutra, 18:00”.
  Linia jest krótka, więc adres zajmuje miejsce nazwy przewoźnika, którą i tak pokazuje logo przy wierszu
  (przy wyłączonych znakach marek nazwa zostaje). Adres to sama ulica z numerem; miasto dochodzi tylko wtedy,
  gdy paczki czekają w różnych miastach, a kod pocztowy jest dopiero na karcie paczki. Termin stoi na końcu
  i ma krótką formę bez słowa „Odbierz”, które mówi już nagłówek sekcji („dziś do 17:00”, „do jutra, 18:00”,
  „do pt. 12:00”, `DayFormatter.pickupDeadlineShort`); gdy mimo to się nie zmieści, pilność widać po kolejności,
- karta paczki: stan, termin, punkt odbioru, adres, opcjonalnie kod odbioru, numer telefonu (przy kilku numerach),
- „Prowadź do punktu” - otwiera trasę na ekranie samochodu: w aplikacji do nawigacji wybranej w ustawieniach,
  jeśli działa ona w CarPlay i jest zainstalowana, a w pozostałych przypadkach w Mapach Apple,
- „Otwórz skrytkę” - zdalne otwarcie skrytki tam, gdzie przewoźnik na to pozwala.

Filtry, szukanie i grupowanie ustawione na liście w telefonie nie zmieniają listy w aucie; paczek wysłanych,
ukrytych i zakończonych na niej nie ma. Ekran samochodu mieści tyle wierszy i sekcji, ile pozwala system
(`CPListTemplate.maximumItemCount` i `maximumSectionCount`). Gdy paczek jest więcej, odpadają te z końca, czyli
najmniej pilne; gdy sekcji jest więcej, końcowe łączą się w „Pozostałe” (`CarPlayModel.content`). Paczki do
odbioru są zawsze na górze.

Uwaga do recenzji Apple: kategoria Driving Task jest pomyślana dla zadań związanych z jazdą. Odbiór paczki
i dojazd do punktu mieszczą się w niej wprost; sama lista paczek w drodze jest na granicy. Jeśli recenzja to
zakwestionuje, wystarczy w `AppStore.carPlayContent` zawęzić listę do sekcji „Do odbioru”.

Zasady bezpieczeństwa są takie same jak w telefonie i nie da się ich obejść z samochodu:

- skrytkę można otworzyć tylko przy automacie (do 100 m, świeża i dokładna pozycja telefonu),
- zawsze po osobnym potwierdzeniu z nazwą punktu,
- tylko gdy aplikacja w telefonie jest odblokowana (blokada Face ID obowiązuje także tutaj),
- kody odbioru są w CarPlay domyślnie ukryte - ekran samochodu widzą pasażerowie. Włącza się je
  w Ustawieniach -> CarPlay albo Ustawieniach -> Blokada aplikacji.

## 3. Powiadomienia na ekranie samochodu

Zwykłe powiadomienia aplikacji iOS pokazuje w CarPlay dopiero wtedy, gdy spełnione są trzy warunki naraz:

1. aplikacja ma uprawnienie CarPlay (dla kategorii Driving Task powiadomienia działają od iOS 18.4) - czyli
   build musi być podpisany profilem z tym uprawnieniem, patrz „Jednorazowo w portalu Apple”,
2. prośba o zgodę na powiadomienia zawiera opcję `.carPlay` (`SystemNotificationPoster.requestAuthorization`;
   zgoda udzielona starszej wersji jest uzupełniana przy starcie, bez ponownego pytania),
3. powiadomienie ma kategorię z `allowInCarPlay` (`SystemNotificationPoster.carCategory`).

Kategorię dostają tylko powiadomienia o odbiorze (`LocalNotification.showsInCar`): paczka czeka w punkcie,
punkt odbioru w pobliżu, powrót do domu z czekającymi paczkami, kończący się termin odbioru - oraz powiadomienie
próbne z ustawień. Zmiany statusu w drodze, doręczenia i paczki wysłane zostają w telefonie: Apple pozwala
pokazywać w aucie tylko to, co przydaje się w czasie jazdy. Powiadomienie z kodem odbioru w treści trafia na
ekran samochodu tylko przy włączonych „Kodach odbioru w CarPlay”.

Użytkownik steruje tym w Ustawieniach iPhone’a -> Powiadomienia -> Multi Parcels (przełącznik CarPlay).
Ustawienia -> CarPlay w aplikacji pokazują stan tego przełącznika: „Włączone”, „Wyłączone” albo „Niedostępne”
(system nie oferuje aplikacji powiadomień w CarPlay - brak zgody na powiadomienia albo build bez uprawnienia).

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

### Scena CarPlay i jej kontrole

CarPlay bierze klasę sceny i delegata z manifestu scen aplikacji, dlatego scena jest zadeklarowana
w `ios/Config/Info.plist` (`UIApplicationSceneManifest`, rola `CPTemplateApplicationSceneSessionRoleApplication`:
klasa `CPTemplateApplicationScene`, delegat `CarPlaySceneDelegate`). Bez tego wpisu system nie ma komu przekazać
ekranu samochodu i zamyka aplikację zaraz po otwarciu. `AppDelegate` zwraca tę samą konfigurację z klasami
ustawionymi wprost.

- `tools/check_scene_manifest.py` sprawdza wpis w źródłach (Linux, każdy push), w zbudowanej aplikacji
  (`ci/ios/ios.sh`) i w archiwum przed wysyłką do TestFlight (`ci/ios/testflight.sh`).
- Próba ekranu w symulatorze (`CarPlaySelfCheck`, przy zrzucie `settings-carplay`): czy system znajduje scenę
  i delegata po nazwach z manifestu oraz czy lista, karta każdej paczki demo i okno potwierdzenia składają się
  z prawdziwych szablonów CarPlay bez wyjątku i bez złamania zasad kategorii. Stos szablonów udaje atrapa
  (`CarPlayRehearsal`) - prawdziwego ekranu CarPlay symulator z Xcode 27 nie ma, potrzebny jest iPhone.
- Ustawienia -> Dziennik -> „Ostatnia awaria” pokazuje komunikat wyjątku, który zamknął aplikację (zapis awarii
  Apple go nie zawiera), i kroki ostatniego uruchomienia w CarPlay: pytanie o konfigurację sceny, połączenie
  sceny, ekran startowy, narysowana lista. Zostają na telefonie; trafiają do raportu kopiowanego z Dziennika.
- Zapisy awarii przesłane z TestFlight czyta tryb `crashes` workflow TestFlight (sam Linux).

### Jednorazowo w portalu Apple

Sama zgoda Apple nie wystarcza: uprawnienie trzeba jeszcze zaznaczyć przy identyfikatorze aplikacji. Tego
kroku nie da się zrobić przez API, więc CI go nie wykona.

1. developer.apple.com -> Account -> Certificates, Identifiers & Profiles -> Identifiers.
2. Wybierz identyfikator aplikacji (`com.miho120.MyMultiParcels`).
3. Zaznacz przyznane uprawnienie CarPlay - pozycję z „CarPlay” i „Driving Task” w nazwie na liście
   Capabilities, a jeśli jej tam nie ma, w zakładce Additional Capabilities - i kliknij Save.

Profili nie trzeba odświeżać ręcznie: `ci/ios/asc.py` tworzy nowe przy każdej wysyłce.

### Jak CI sprawdza uprawnienie

`ci/ios/asc.py` porównuje uprawnienia CarPlay z `ios/Config/MyMultiParcels.entitlements` ze świeżym profilem:

- profil ma uprawnienie - build powstaje z aplikacją CarPlay, a `ci/ios/testflight.sh` sprawdza, czy uprawnienie
  jest w podpisanym archiwum (komunikat „…z aplikacją CarPlay”),
- profil go nie ma - wysyłka się nie wysypuje: `ci/ios/testflight.sh` pomija klucz w tym jednym buildzie, a przebieg
  dostaje ostrzeżenie z instrukcją z poprzedniego punktu (komunikat „…bez aplikacji CarPlay”).

Tryb `check` workflow „TestFlight” robi to samo bez budowania, więc stan uprawnienia widać w minutę i bez
minut macOS.

Przy budowaniu lokalnie z automatycznym podpisem Xcode sam pobierze profil; jeśli uprawnienie nie jest
zaznaczone w portalu, zgłosi błąd podpisu.

### Czego nie sprawdzono

Aplikacja na ekranie samochodu nie była jeszcze uruchamiana - ani w samochodzie, ani w symulatorze CarPlay
(CI buduje ją i podpisuje, ale nie ma jak dotknąć ekranu samochodu). Pierwsze uruchomienie w TestFlight jest
więc testem: lista, karta paczki, „Prowadź do punktu” i „Otwórz skrytkę” wymagają sprawdzenia w aucie albo
w symulatorze (I/O -> External Displays -> CarPlay). To samo dotyczy powiadomień: kod spełnia warunki opisane
przez Apple, ale tego, czy pojawiają się na ekranie auta, nie dało się sprawdzić bez samochodu.

Przed zgłoszeniem wersji do App Store warto dopisać w notatkach dla recenzenta, do czego służy aplikacja
w CarPlay: pokazuje paczki czekające w punktach odbioru, prowadzi do punktu i otwiera skrytkę po dojechaniu.
