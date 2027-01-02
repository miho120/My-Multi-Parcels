# My Multi Parcels

Natywna aplikacja na iPhone'a, iPhone'a Duo, iPada oraz telefony i tablety z Androidem, która zbiera paczki z **wielu numerów telefonów** i **wielu przewoźników**
na jednej liście — bez wpisywania numerów przesyłek i bez własnego serwera.

Logujesz się do przewoźników tak jak w ich aplikacjach (numer telefonu + kod SMS albo strona logowania),
osobno dla każdego numeru. Aplikacja sama pobiera paczki, wylicza termin dostawy i powiadamia o zmianach statusu.

| Platforma | Kod i dystrybucja |
| --- | --- |
| Android | [Kotlin i Compose, kompilacja, testy](android/README.md) · [Google Play](store/google/README.md) · [Klucz .p12 i sekrety GitHub krok po kroku](store/google/SIGNING.md) |
| iOS i iPadOS | [SwiftUI](ios/App/) · [WidgetKit](ios/Widget/) · [App Store](store/apple/README.md) · [instrukcja Xcode](#budowanie) |
| Wspólne | [Integracje, modele i reguły](shared/ParcelKit/) · [tłumaczenia](shared/Localization/) · [ikona aplikacji i logotypy przewoźników](shared/Assets/) |

## Po zmianie układu repozytorium

[Mapa katalogów](#architektura) wskazuje położenie kodu obu aplikacji, wspólnych zasobów i materiałów sklepów.
Po pobraniu zmian wykonaj kroki dla swojej platformy.

- **Dla iOS** przenieś lokalny plik `Config/Local.xcconfig` do `ios/Config/Local.xcconfig`, jeśli go masz.
  Git pomija ten plik. Jeśli w nowym miejscu masz już konfigurację, porównaj oba pliki i zachowaj własne ustawienia.
  Następnie otwórz ponownie projekt `ios/MyMultiParcels.xcodeproj` w Xcode.
- **Dla Androida** ponownie zbuduj biblioteki natywne poleceniem `bash android/native/build.sh`
  z katalogu głównego na Linuksie lub pobierz aktualny artefakt `parcel-native` zgodnie z [instrukcją](android/README.md#uruchomienie).
  W Android Studio otwórz katalog `android/`.

## Wersja bezpłatna i Multi Parcels Pro

Za darmo możesz dodać **1 numer telefonu, 3 integracje z przewoźnikami i 1 własne miejsce**.
Przypomnienia przy punktach odbioru też są bezpłatne. **Pro** pozwala dodać kolejne numery i integracje
oraz zapisać do **8 miejsc**. Ofertę otworzysz na górze *Ustawień* lub wybierając opcję z oznaczeniem **Pro**.

| Plan w Polsce | Na start, do 31 stycznia 2027 włącznie | Dla nowych subskrybentów od 1 lutego 2027 |
|---|---|---|
| Miesięczny | 5,99 zł | 9,99 zł |
| Roczny | 29,99 zł | 59,99 zł |

Jeśli rozpoczniesz subskrypcję w cenie na start, zachowasz ją przy kolejnych odnowieniach tego samego planu.
Po przerwie o możliwości powrotu do tej ceny decyduje Apple. Uprawnionym osobom przysługuje **14 dni bez opłat**.
Oba plany mają jeden wspólny okres próbny. Po jego zakończeniu subskrypcja odnawia się automatycznie,
chyba że ją anulujesz.

Po wygaśnięciu Pro aplikacja zachowuje dane. Nadal odświeża trzy najstarsze integracje pierwszego numeru
i przypomina o paczkach przy punktach odbioru oraz w pierwszym zapisanym miejscu.
[Cennik i testowanie zakupów w StoreKit](docs/PRO.md).

## Co potrafi

- **Lista paczek**: gęste, płaskie wiersze pogrupowane według statusu — znak przewoźnika,
  nazwa, znak statusu, termin i kod odbioru widoczny od razu. Paczka czekająca w punkcie ma pod spodem cienki
  pasek czasu na odbiór (także w szczegółach, pod terminem): skraca się wraz z upływem czasu, a jego kolor
  przechodzi płynnie od zielonego przez bursztynowy (została doba) do czerwonego (termin).
- **Paczki wysłane**: osobna lista „Wysłane” obok „Odbierane” — przesyłki nadane z Twoich kont u przewoźników
  oraz numery dodane ręcznie (zwroty, sprzedaż). Szczegóły niżej.
- **Numery telefonów** z aliasem i kolorem (np. „Prywatny”, „Firma”) — znacznik z kolorową kropką przy każdej paczce;
  numer można jednym dotknięciem wyłączyć z listy. Przy każdym koncie przewoźnika licznik paczek w drodze
  (bez ukrytych, chyba że włączysz ich liczenie); plakietkę zakładki — liczbę kont wymagających ponownego
  logowania — da się wyłączyć w *Ustawienia → Zakładka Konta*.
- **Odbiorca** jest opcjonalny. Włącz *Ustawienia → Lista paczek → Pokazuj odbiorcę paczki*,
  aby zobaczyć imię lub nazwę na liście i w szczegółach oraz wyszukać paczki danej osoby.
  Informacja pochodzi z połączonego konta, jeśli dostawca ją udostępnia.
- **Skanowanie etykiet** działa w formularzu dodawania paczki. Stuknij ikonę kodu kreskowego
  przy numerze przesyłki i skieruj aparat na wybrany kod. Sprawdź odczyt i przewoźnika przed zapisaniem.
  Obraz jest przetwarzany na urządzeniu. Numer można też wpisać ręcznie.
- **Filtry, sortowanie, grupowanie**: zakres (aktywne / do odbioru / w drodze / historia), przewoźnik, numer;
  sortowanie po oczekiwanej dostawie (domyślnie), dacie nadania, ostatniej zmianie, przewoźniku, nazwie;
  grupowanie po numerze, przewoźniku, terminie albo statusie. Wszystko zapamiętywane między uruchomieniami.
- **[Dostępność](docs/ACCESSIBILITY.md)** na iPhonie i iPadzie obejmuje m.in. odczyt kodu znak po znaku, większy tekst, zwiększony kontrast i obsługę mapy bez przeciągania.
- **[Co nowego](docs/RELEASES.md)** pokazuje po aktualizacji zmiany od ostatniej używanej wersji. Pełna historia jest w ustawieniach.
- **Duże ekrany**: na iPadzie i na otwartym iPhonie Duo lista i szczegóły paczki stoją obok siebie, a ustawienia
  mają menu po lewej i wybraną stronę po prawej. iPhone działa też poziomo. O układzie decyduje szerokość okna,
  nie rodzaj urządzenia, więc wąskie okno iPada (Split View, Stage Manager) wygląda jak telefon.
- **Szczegóły paczki**: historia jako oś czasu, kod odbioru i kod QR (pełny ekran z opcjonalnym zwiększeniem jasności),
  punkt odbioru z nawigacją, przybliżona mapa trasy, nadawca, własna nazwa, ukrywanie.
  „Nawiguj” otwiera trasę w wybranej aplikacji z zainstalowanych (Mapy Apple, Google Maps, Waze, Sygic,
  TomTom GO, Citymapper, Moovit) — domyślną ustawia się w ustawieniach albo aplikacja pyta za każdym razem.
  Mapa trasy obejmuje też miejscowości spoza Polski zapisane w historii przesyłki („Koeln, Germany”).
- **Zdalne otwieranie skrytki** (InPost Paczkomat, DHL BOX): przycisk w szczegółach paczki gotowej do odbioru.
  Działa dopiero wtedy, gdy stoisz przy automacie, i zawsze po potwierdzeniu. Szczegóły niżej.
  Po zamknięciu skrytki możesz wybrać „Zgłoś reklamację”. Potwierdzenie otwiera formularz przewoźnika.
  Samodzielnie wybierasz, co przekazać i czy wysłać zgłoszenie.
- **Powiadomienia** o każdej zmianie statusu, z ustawieniami na trzech poziomach: ogólne → numer → paczka.
  Do tego przypomnienie o kończącym się terminie odbioru i plakietka z liczbą paczek do odbioru.
- **Przypomnienia o miejscu** — przy punkcie odbioru i we własnych miejscach, np. w domu lub w pracy.
  Każdemu miejscu nadasz nazwę i ustawisz promień. Szczegóły niżej.
- **Oczekiwana data dostawy** pochodzi w pierwszej kolejności od przewoźnika. Jeśli jej brakuje, aplikacja
  szacuje termin od odbioru przez kuriera. Przy nadaniu w punkcie po godzinie granicznej zakłada odbiór
  w kolejny dzień roboczy. Późniejszy skan odbioru lub sortowni może skorygować tę datę.
  Strefę [InPost](https://inpost.pl/godziny-odbiorow) ustalamy lokalnie z kodu punktu nadania
  (13:00–16:00). Dla [Pocztex](https://www.pocztex.pl/faq/) przyjmujemy standardowe 15:00.
  Dla pozostałych przewoźników i nieznanej strefy InPost przyjmujemy orientacyjnie 14:00 czasu polskiego.
  Pomijamy polskie święta i weekendy, z wyjątkiem sobotnich dostaw do DPD Pickup, ORLEN Paczki
  i automatów DHL BOX oraz terminów i wydań do doręczenia potwierdzonych przez przewoźnika.
  Na liście stoi jako etykieta po prawej stronie wiersza („Jutro”, „Dziś 12:00–15:00”, „Szac. jutro”): wypełniona,
  gdy termin podał przewoźnik, z samym obrysem, gdy to szacunek. Etykietę można wyłączyć w ustawieniach
  (*Lista paczek → Etykieta z terminem dostawy*) — termin wraca wtedy do linii statusu.
- **Ręczne dodawanie** paczki po numerze, z rozpoznawaniem przewoźnika — jako odbieranej albo wysyłanej.
- **Własny system wizualny** (opis: [docs/DESIGN.md](docs/DESIGN.md)): neutralna, prawie monochromatyczna baza,
  kolor tylko tam, gdzie coś znaczy, barwy przewoźników jako akcent. Motyw systemowy / jasny / ciemny,
  natywne paski iOS 26, animacje (z opcją ograniczenia ruchu).
- **iCloud**: numery, aliasy, ustawienia i paczki ręczne synchronizują się między urządzeniami.
  Synchronizacja konfiguracji pomija tokeny. [Szyfrowana kopia kont](docs/BACKUPS.md) wymaga osobnego włączenia.
- **Widżety** na ekran początkowy (mały, średni, duży) i ekran blokady: paczki do odbioru i w drodze
  ze wszystkich numerów, z etykietą numeru i terminem; stuknięcie otwiera paczkę w aplikacji.
- **Skróty**: akcja „Odśwież paczki” do własnych automatyzacji.
- **Udostępnianie paczki** innej osobie: plik `.mmparcel` (AirDrop, WhatsApp, Wiadomości, e-mail), zwykły tekst
  albo kod QR. Odbiorca otwiera plik w swoim Multi Parcels i paczka trafia na jego listę — z kodem odbioru
  albo bez, zależnie od wyboru nadawcy. Na liście paczek jej znacznikiem jest numer telefonu osoby, która ją
  udostępniła; w zakładce „Konta” ten numer się nie pojawia. Wiadomość z paczką można też wkleić
  w „Dodaj paczkę”.
- **Blokada aplikacji**: otwarcie dopiero po Face ID / Touch ID (z kodem urządzenia w zapasie), pusty ekran
  w przełączniku aplikacji, osobne przełączniki dla kodów odbioru w powiadomieniach i w CarPlay.
- **CarPlay**: widżet „Paczki” oraz aplikacja na ekranie samochodu (uprawnienie Driving Task): aktywne paczki
  w sekcjach jak w telefonie (najpierw do odbioru, potem w doręczeniu i w drodze), przy kilku numerach z nazwą
  numeru, do którego należy paczka, przy paczce do odbioru z punktem i jego adresem, karta paczki, trasa do punktu
  w wybranej aplikacji do nawigacji, otwarcie skrytki; powiadomienia
  o odbiorze (paczka czeka, punkt w pobliżu, kończący się termin) także na ekranie samochodu. Uprawnienie
  trzeba raz zaznaczyć przy identyfikatorze aplikacji w portalu Apple — patrz [docs/CARPLAY.md](docs/CARPLAY.md).
- **23 języki**: polski, angielski, ukraiński, czeski, słowacki, niemiecki, francuski, hiszpański, włoski,
  portugalski, niderlandzki, szwedzki, duński, fiński, grecki, węgierski, rumuński, bułgarski, chorwacki,
  słoweński, litewski, łotewski i estoński. Domyślnie język systemu. Język i kraj wybierzesz w samouczku
  lub w *Ustawienia → Język i kraj*. Na razie dostępna jest Polska.
  Zobacz, [jak dodawać i sprawdzać tłumaczenia](shared/Localization/README.md).
- **Samouczek** przy pierwszym uruchomieniu pomaga dodać numer, zalogować się do przewoźnika, włączyć
  powiadomienia i wskazać pierwsze miejsce na mapie. Można go pominąć i odtworzyć z *Ustawienia → O aplikacji*.
  Blokady aplikacji w samouczku nie ma — włącza się ją w *Ustawienia → Blokada aplikacji*.
- **Ustawienia w kategoriach**: powiadomienia, przypomnienia o miejscu, lista paczek, sprawdzanie, wygląd,
  język i kraj, blokada, zakładka Konta, CarPlay, dane i iCloud, o aplikacji.
- W **Ustawienia → Zgłoś pomysł lub błąd** zobaczysz najpierw [tablicę pomysłów](https://homelabs.userjot.com/pl/feedback).
  Możesz zagłosować na pomysły innych, zaproponować funkcję lub zgłosić problem bez zakładania konta.
  Wpisy są publiczne. Pomiń dane osobowe, numery przesyłek i kody odbioru.
  Przeglądarka otwiera tablicę dopiero po dotknięciu tej opcji. Aplikacja nie dołącza danych paczek.
- **Kontakt i opinie** w ustawieniach otwiera wiadomość do [hello@home-labs.pl](mailto:hello@home-labs.pl).
  Jeśli nie masz aplikacji pocztowej, możesz skopiować adres.
- **Oceń aplikację** w ustawieniach otwiera App Store. Aplikacja sama prosi o ocenę najwyżej raz na instalację,
  po trzech dniach korzystania z listy paczek i powrocie ze szczegółów doręczonej przesyłki.
  O pokazaniu okna decyduje iOS. W TestFlight i w trybie demonstracyjnym aplikacja pomija tę prośbę.
- Eksport/import konfiguracji, dziennik synchronizacji, tryb demonstracyjny (*Ustawienia → O aplikacji*).

Instrukcje publikacji i przygotowania grafik znajdziesz w przewodnikach dla [App Store](store/apple/README.md) i [Google Play](store/google/README.md).

## Przewoźnicy

| Przewoźnik | Paczki z konta (automatycznie) | Logowanie | Ręcznie po numerze |
|---|---|---|---|
| InPost | tak | strona InPost (numer + SMS) | tak |
| DPD | tak | numer + kod SMS | tak |
| DHL | tak | numer + kod SMS | tak — strona DHL; klucz API jako zapas |
| ORLEN Paczka | tak | numer + kod SMS | tak |
| GLS | tak | strona myGLS (numer + hasło) | tylko link do strony |
| Pocztex / Poczta Polska | tak | strona Pocztex (e-mail + hasło) | tak |
| FedEx | — | — | tak — krajowe wprost, międzynarodowe przez stronę FedEx; klucz API jako zapas |
| UPS | — | — | tak — strona UPS; klucz API jako zapas |
| Allegro *(eksperymentalnie)* | zamówienia i ich przesyłki | strona Allegro (login + hasło) | — |

Przy pierwszym logowaniu może być potrzebna rejestracja i weryfikacja w aplikacji lub na stronie dostawcy.
Podczas konfiguracji i w zakładce Konta wybierz „Jak połączyć konto?”, aby sprawdzić kolejne kroki.

**Pocztex.** Gdy paczka czeka na odbiór, po odświeżeniu połączonego konta zobaczysz w szczegółach
PIN, kod kreskowy i adres punktu, jeżeli przewoźnik je udostępnił. Stuknij kod kreskowy, aby go powiększyć
do skanowania. Gdy brakuje PIN-u lub adresu, możesz uzupełnić je z SMS-a.

Przy dodawaniu konta DHL aplikacja sprawdza, czy można już wysłać kod SMS. Jeśli DHL wymaga dokończenia
konfiguracji, wybierz „Otwórz stronę przewoźnika”, zweryfikuj ten sam numer na [mojdhl.pl](https://mojdhl.pl/),
a potem wróć do aplikacji i ponownie wybierz „Wyślij kod SMS”.

Sesje kont odnawiają się same. DHL wydaje krótko żyjący token, więc aplikacja odświeża go tak jak strona
mojdhl.pl: z wyprzedzeniem (po 80 % czasu życia), a po wygaśnięciu przez `auth/refresh` i awaryjnie `auth/recover`.
Ponowne logowanie kodem SMS jest potrzebne dopiero wtedy, gdy serwer odmówi obu.

**UPS, DHL i FedEx po numerze działają bez kluczy API.** Aplikacja otwiera publiczną stronę śledzenia przewoźnika
w zwykłym `WKWebView` (niewidocznym, z jego własnym przedstawieniem się) i czyta odpowiedź, którą strona sama
pobiera, żeby pokazać status. Nie podszywa się pod inną przeglądarkę i nie obchodzi zabezpieczeń: jeśli strona
odmówi, ta droga po prostu się nie udaje. Dwie konsekwencje:

- strona jest sprawdzana **tylko przy otwartej aplikacji** (w tle system wstrzymuje przeglądarkę) — paczka
  odłożona w tle jest sprawdzana od razu po otwarciu;
- kształt tych odpowiedzi nie jest udokumentowany, więc po zmianie strony śledzenie może przestać działać —
  przyczynę widać w *Ustawienia → Dziennik synchronizacji* (wpisy „WWW” z listą zapytań strony).

**Klucze API są zapasem** (darmowe konta deweloperskie DHL / UPS / FedEx, *Ustawienia → Śledzenie po numerze*):
z kluczem paczka jest sprawdzana także w tle i wtedy, gdy strona przewoźnika nie odpowie. Kolejność źródeł to
strona przewoźnika → oficjalne API; dla FedEx najpierw krajowy endpoint bez klucza (działa też w tle).

Aplikacja korzysta z **nieoficjalnych API** — tych samych, których używają aplikacje przewoźników
(na podstawie integracji Home Assistant [Inpost-Paczkomaty](https://github.com/Home-Labs-PL/Inpost-Paczkomaty)
i [polish_shipment_tracking](https://github.com/stirante/polish_shipment_tracking)). Mogą się zmienić bez uprzedzenia;
wtedy pomaga *Ustawienia → Dziennik synchronizacji*.

### Paczki wysłane

Zakładka *Paczki* ma dwie listy: **Odbierane** i **Wysłane**. Na drugą trafiają przesyłki, które nadajesz Ty.

| Przewoźnik | Wysłane z konta | Uwagi |
|---|---|---|
| InPost | tak | lista „nadane” z aplikacji InPost; przed nadaniem widać **kod nadania** |
| DHL | tak | zakładka „wysłane” z mojdhl.pl |
| ORLEN Paczka | tak | ta sama lista co odbierane — paczki, których odbiorcą nie jest Twój numer, trafiają do wysłanych |
| Pocztex | tak | kierunek rozpoznawany z danych przesyłki |
| DPD | prawdopodobnie | zapytanie zbudowane przez analogię do listy odbieranych; niepotwierdzone na prawdziwym koncie |
| GLS, Allegro | nie | konto pokazuje tylko paczki do Ciebie |
| dowolny | ręcznie | *Dodaj paczkę → Wysyłam* i numer przesyłki |

- Statusy czytane są z perspektywy nadawcy: „Do nadania” (z kodem nadania), „W drodze”, „Czeka na odbiorcę”, „Doręczona”.
- Kod odbioru odbiorcy nie jest pokazywany nadawcy. Plakietka na ikonie i widżet liczą tylko paczki do odbioru.
- Powiadomienia o paczkach wysłanych mają własny przełącznik: *Ustawienia → Powiadomienia → Paczki wysłane*.
- Gdy przewoźnik chwilowo nie odda listy wysłanych, lista odbieranych działa dalej, a wysłane paczki nie znikają;
  przyczyna jest w *Ustawienia → Dziennik synchronizacji*.

### Allegro (eksperymentalnie)

Allegro nie ma API dla kupujących, więc aplikacja — tak jak integracja Home Assistant — korzysta z sesji strony:
logujesz się na stronie Allegro we wbudowanej przeglądarce, a ciasteczko sesji trafia do pęku kluczy.
Konto dodajesz jak przewoźnika: *Konta → Dodaj przewoźnika → Allegro*.

- Każda przesyłka zamówienia pojawia się jako paczka właściwego przewoźnika (InPost, DPD, UPS…) z nazwą kupionego
  przedmiotu i sprzedawcą — także u przewoźników, do których nie da się zalogować, i jeszcze przed nadaniem
  („zamówienie w przygotowaniu”).
- Gdy tę samą przesyłkę zwraca konto przewoźnika, zostaje jeden wpis: dane przewoźnika (dokładniejsze)
  uzupełnione o nazwę przedmiotu z Allegro.
- Allegro pokazuje 25 ostatnich zamówień; sesja wygasa co jakiś czas i wtedy aplikacja poprosi o ponowne logowanie.
  Strona może też poprosić o captcha — to normalne przy logowaniu w aplikacji.

## Budowanie

Wersję na Androida zbudujesz według [instrukcji dla Android Studio i Gradle](android/README.md#uruchomienie).

Do pracy nad wersją na iOS potrzebujesz Xcode 27 (projekt otworzy się też w Xcode 26), iOS 26 lub nowszego oraz płatnego konta Apple Developer do obsługi iCloud i TestFlight.

1. Przy pierwszym uruchomieniu skopiuj przykład ustawień podpisywania. Wykonaj polecenie z katalogu głównego repozytorium.
   ```sh
   cp -n ios/Config/Local.xcconfig.example ios/Config/Local.xcconfig
   ```
2. W `ios/Config/Local.xcconfig` wpisz swój identyfikator zespołu (`DEVELOPMENT_TEAM`). Plik jest w `.gitignore`,
   więc `git pull` nie będzie z nim kolidował.
3. Otwórz `ios/MyMultiParcels.xcodeproj`, wybierz swój telefon i uruchom (⌘R).
   Xcode sam utworzy profile z uprawnieniami iCloud (key-value storage) i grupy aplikacji.
4. TestFlight: *Product → Archive → Distribute App → TestFlight (Internal Only)* — albo bez Xcode,
   prosto z GitHuba: [TestFlight z CI](#testflight-z-ci).
   Build TestFlight działa 90 dni — aplikacja przypomni tydzień przed końcem.

Projekt ma dwa cele: aplikację i rozszerzenie z widżetem (`MyMultiParcelsWidget`, osadzane w aplikacji).
Aplikacja przekazuje widżetowi listę paczek przez **grupę aplikacji** `group.com.miho120.MyMultiParcels`:

- Jeśli Xcode zgłosi, że profil nie obejmuje grupy aplikacji: zaznacz cel *MyMultiParcels*, otwórz
  *Signing & Capabilities → App Groups* i odśwież listę (albo zaznacz grupę) — Xcode zarejestruje ją na Twoim
  koncie. To samo dla celu *MyMultiParcelsWidget*.
- Własny identyfikator aplikacji? W `ios/Config/Local.xcconfig` ustaw razem `PRODUCT_BUNDLE_IDENTIFIER`
  i `APP_GROUP_IDENTIFIER` (np. `group.pl.twojanazwa.MyMultiParcels`). Widżet dostaje identyfikator aplikacji
  z końcówką `.Widget` automatycznie.

Tryb demo (przykładowe dane, bez sieci): uruchom z argumentami `-demo 1`
(*Product → Scheme → Edit Scheme → Run → Arguments*). Dodatkowy argument `-screen <nazwa>` otwiera od razu wybrany
ekran (lista nazw: `ios/App/Demo/DemoDirector.swift`) — tak powstają zrzuty ekranu w CI.

### Czy API przewoźników nadal działają?

Integracje korzystają z nieoficjalnych API, więc warto umieć szybko sprawdzić, czy coś się nie zmieniło:

- w aplikacji: *Ustawienia → Dziennik synchronizacji → Sprawdź połączenia*,
- z terminala (macOS albo Linux): `swift run --package-path shared/ParcelKit parcelctl probe`.

Sprawdzane są wyłącznie publiczne kroki — strony logowania, serwery API bez tokenu, wyzwanie proof-of-work DHL,
token aplikacji ORLEN i śledzenie po numerze. Test niczego nie loguje i nie wysyła SMS-ów.
`parcelctl track <przewoźnik> <numer>` śledzi przesyłkę tym samym kodem co aplikacja — z wyjątkiem stron
UPS / DHL / FedEx, które wymagają przeglądarki aplikacji (w terminalu te numery działają tylko z kluczem API).
Skrypt, którym aplikacja podgląda odpowiedzi tych stron, ma własny test w Chromium: `node tools/test_page_hook.js`.

## TestFlight z CI

Workflow **TestFlight** (`.github/workflows/testflight.yml`) archiwizuje aplikację, podpisuje ją i wysyła do
TestFlight — bez Maca i bez Xcode po Twojej stronie. Z Apple rozmawia **kluczem API App Store Connect**:
certyfikat dystrybucyjny i profile tworzy sam przez API, więc w sekretach nie ma żadnych plików `.p12` ani
`.mobileprovision`.

### Konfiguracja (jednorazowo, ok. 15 minut)

Wymagane płatne konto Apple Developer.

1. **Identyfikator aplikacji** — pomiń, jeśli choć raz uruchomiłeś aplikację z Xcode na swoim iPhonie.
   [developer.apple.com](https://developer.apple.com/account) → *Certificates, IDs & Profiles → Identifiers → +*
   → *App IDs → App* → Bundle ID (Explicit): `com.miho120.MyMultiParcels`.
   Identyfikator widżetu (`….Widget`) i uprawnienia (App Groups, iCloud) dopisze samo CI.
2. **Grupa aplikacji** — pomiń przy tym samym warunku (Xcode zrobił to sam). API Apple nie pozwala przypisać
   grupy do identyfikatora, więc to jedyna rzecz do wyklikania; test wstępny powie, jeśli jej brakuje:
   - *Identifiers* → filtr *App Groups* → **+** → identyfikator `group.com.miho120.MyMultiParcels`;
   - *Identifiers* → `com.miho120.MyMultiParcels` → *App Groups → Configure* → zaznacz grupę → *Save*;
   - to samo dla `com.miho120.MyMultiParcels.Widget` (pojawi się po pierwszym uruchomieniu workflow,
     choćby w trybie `check`).
3. **Aplikacja w App Store Connect**: [appstoreconnect.apple.com](https://appstoreconnect.apple.com) →
   *Apps → + → New App* → platforma iOS, nazwa (musi być unikalna w całym App Store, np. „Multi Parcels miho”),
   język polski, Bundle ID z kroku 1, SKU dowolne.
4. **Klucz API**: App Store Connect → *Users and Access → Integrations → App Store Connect API → Team Keys → +*
   → nazwa „GitHub CI”, dostęp **Admin** (tworzenie certyfikatów dystrybucyjnych) → pobierz
   `AuthKey_XXXXXXXXXX.p8` — da się to zrobić tylko raz. Zanotuj **Key ID** (kolumna na liście kluczy)
   i **Issuer ID** (nad listą).
5. **Team ID**: developer.apple.com → *Membership details* → 10 znaków.
6. **Sekrety w GitHub**: repozytorium → *Settings → Secrets and variables → Actions → New repository secret*:

   | Sekret | Wartość |
   | --- | --- |
   | `ASC_KEY_ID` | Key ID z kroku 4 |
   | `ASC_ISSUER_ID` | Issuer ID z kroku 4 |
   | `ASC_KEY_P8` | cała treść pliku `.p8`, razem z liniami `BEGIN PRIVATE KEY` i `END PRIVATE KEY` |
   | `APPLE_TEAM_ID` | Team ID z kroku 5 |

   Wartości wpisuj tylko tam — nie wklejaj ich do czatu, zgłoszeń ani commitów.
7. **Wysyłka do TestFlight jest automatyczna** po zmianach na `main` w aplikacji iOS, widżecie,
   źródłach pakietu ParcelKit, zasobach, tłumaczeniach lub historii wersji. Zmiany dotyczące wyłącznie
   Androida, dokumentacji lub testów pakietu pomijają wysyłkę. Aby powtórzyć ją ręcznie, wybierz
   *Actions → TestFlight → Run workflow → upload* albo użyj znacznika `[testflight]` w commicie na `main`.
   Gdy kolejka Xcode 27 jest niedostępna, znaczniki `[testflight] [xcode-26]` wybierają zapasowy runner dla testów wewnętrznych.
   Tryb `check` sprawdza konfigurację i stan ostatniej kompilacji bez uruchamiania macOS.
8. **Testerzy**: App Store Connect → aplikacja → *TestFlight → Internal Testing → +* → utwórz grupę, dodaj siebie
   i włącz automatyczną dystrybucję. Na iPhonie zainstaluj TestFlight i przyjmij zaproszenie; kolejne buildy
  pojawią się same. Po wysyłce CI czeka do 30 minut na przetworzenie konkretnego numeru przez Apple,
  sprawdza stan testów i uzupełnia puste instrukcje. Jeśli Apple potrzebuje więcej czasu, ponów
  wyłącznie *App Store Connect (szkic) → testing* z tym samym numerem wersji i kompilacji.

Własny identyfikator aplikacji? Ustaw **zmienne** repozytorium (*Settings → Secrets and variables → Actions →
Variables*): `APP_BUNDLE_ID` i `APP_GROUP_ID` (np. `pl.twojanazwa.MyMultiParcels`
i `group.pl.twojanazwa.MyMultiParcels`) — zawsze obie razem.

### Wymiana kompilacji iOS w trakcie recenzji

1. Wybierz *TestFlight → archive* na `main` lub dodaj `[store-archive]` do commita na `main`.
   Powstanie kompilacja sklepowa w TestFlight. Obecne zgłoszenie pozostanie w kolejce.
2. Po weryfikacji nowej kompilacji uruchom *App Store (wymiana wydania)* na `main`. Podaj wersję,
   nowy numer kompilacji (`build`) i numer kompilacji w dotychczasowym zgłoszeniu (`previous_build`).
   Domyślny tryb `check` tylko odczytuje stan w Apple.
3. Tryb **replace-and-submit** wycofa wskazane zgłoszenie, przygotuje aktualizację tej samej wersji
   i wyśle ją do oceny. Wycofanie może wydłużyć oczekiwanie. Po akceptacji Apple wyda aktualizację
   wszystkim użytkownikom od razu, bez etapów. Zwykły push na `main` nie wysyła aplikacji do recenzji.

### Jak to działa

- Zadanie **Test wstępny** (Linux, kilkanaście sekund) sprawdza komplet sekretów, poprawność klucza i to, czy
  aplikacja istnieje w App Store Connect, a potem robi **próbę generalną podpisu**: rejestruje brakujące
  identyfikatory i uprawnienia, przygotowuje certyfikat dystrybucyjny, tworzy profile App Store, sprawdza, czy
  zawierają grupę aplikacji i iCloud — i profile usuwa. Dopiero potem rusza runner macOS, więc błąd konfiguracji
  nie kosztuje minut macOS. Przy okazji mówi, czy profil ma uprawnienie CarPlay: jeśli nie, build i tak wyjdzie,
  tylko bez aplikacji na ekranie samochodu (ostrzeżenie podaje, co kliknąć — [docs/CARPLAY.md](docs/CARPLAY.md)).
- Zadanie **Archiwum i wysyłka** (`ci/ios/testflight.sh`): certyfikat z zapisu i świeże profile, tym razem do użycia
  (tymczasowy pęk kluczy), `xcodebuild archive` w konfiguracji `Release` z podpisem ręcznym, kontrola uprawnień
  w archiwum (bez grupy aplikacji i iCloud build nie wychodzi), eksport pliku `.ipa` i wysyłka (`altool`;
  gdy nie potwierdzi wysyłki — `xcodebuild`). Po nieudanym przebiegu pełne logi są w artefakcie
  `testflight-logs` (3 dni).
- Tryb **crashes** (Actions → TestFlight → Run workflow → `crashes`; sam Linux) wypisuje w adnotacjach przebiegu
  ostatnie zapisy awarii przesłane z TestFlight: rodzaj wyjątku i ślad stosu, bez adresu e-mail i identyfikatorów
  urządzenia. Zapis trafia do Apple dopiero, gdy tester po awarii wybierze „Udostępnij” w oknie TestFlight.
- Xcode nie loguje się do Apple i niczym nie zarządza — podpisuje lokalnie tym, co przygotował `ci/ios/asc.py`.
  Styl podpisu jest w `ios/Config/Signing.xcconfig` (`Automatic` dla pracy w Xcode); CI nadpisuje go na `Manual`
  w generowanym `Local.xcconfig`.
- Numer builda to znacznik czasu UTC (`yymmddHHMM`), więc każda wysyłka ma numer wyższy od poprzedniej.
  Wersję (`MARKETING_VERSION`) zmienia się w projekcie.
- Domyślnie build trafia tylko do testów wewnętrznych (`testFlightInternalTestingOnly`).
  Oba znaczniki `[testflight] [distribution]` w commicie na main przygotowują archiwum także do App Store
  oraz [szkic do recenzji](store/apple/README.md). Ostatni krok wysłania należy do wydawcy.
- **Certyfikat „Apple Distribution” jest jeden i trwały.** Test wstępny tworzy go przy pierwszym przebiegu
  i zapisuje w gałęzi `ci-signing` tego repozytorium: certyfikat, metadane i klucz prywatny **zaszyfrowany**
  (PKCS#8, AES-256). Hasło jest wyprowadzane z sekretu `ASC_KEY_P8` w trakcie przebiegu i nigdzie nie jest
  zapisane — plik otworzy tylko ktoś, kto ma ten sekret, a taki ktoś i tak może tworzyć certyfikaty na koncie.
  Kolejne przebiegi biorą certyfikat z zapisu, więc Apple nie wysyła maili „has revoked your certificate”.
  Nowy certyfikat powstaje tylko wtedy, gdy stary zniknął z konta, zostało mu mniej niż 30 dni ważności
  (raz w roku) albo zmienił się klucz API — przy wymianie stary jest unieważniany i przychodzi jeden mail.
- Profile (`MMP CI …`) powstają na czas przebiegu i są usuwane, także gdy zadanie zostanie przerwane. Twoich
  certyfikatów i profili workflow nie dotyka. Konto mieści 3 certyfikaty dystrybucyjne: jeśli masz już komplet,
  test wstępny to zgłosi. Żeby zacząć od zera, usuń gałąź `ci-signing` i certyfikat w developer.apple.com →
  *Certificates*.
- Błędy wracają jako adnotacje przebiegu, po polsku i z numerem kroku powyżej. Najczęstsze przy pierwszej
  wysyłce: grupa aplikacji nieprzypisana do identyfikatora (krok 2), brak aplikacji w App Store Connect (krok 3),
  klucz bez roli Admin (krok 4).

### Koszt

Repozytorium jest prywatne, więc minuty runnera macOS liczą się ×10: jedna wysyłka to ok. 5–8 minut, czyli
50–80 z 2000 darmowych minut miesięcznie. Dlatego workflow nie startuje przy każdym commicie. Commit
z `[ios-device]` uruchamia sam build `Release` na urządzenie, bez podpisu i bez konta Apple — sprawdza
kompilację wydania.

Alternatywa bez minut GitHuba: **Xcode Cloud** (25 godzin miesięcznie w cenie konta Apple Developer, bez
sekretów). Konfiguruje się go w Xcode (menu *Integrate → Create Workflow*): akcja *Archive* z dystrybucją
*TestFlight (Internal Testing Only)*.

## Ręczne oznaczenie odbioru

Jeśli paczka jest już w Twoich rękach, a na liście nadal widnieje jako czekająca, wybierz **Oznacz jako odebraną**.
Możesz to zrobić z listy albo w szczegółach paczki. Opcja jest dostępna dla przesyłek czekających na odbiór
oraz wydanych do doręczenia pod adres. W trybie demonstracyjnym można ją sprawdzić na paczce ORLEN z Vinted.

Paczka otrzyma etykietę **Odebrano · czeka na potwierdzenie**. Zniknie z filtra „Do odbioru”, przypomnień,
licznika, widżetów i listy w samochodzie. Oznaczenie jest lokalne na tym urządzeniu. Aplikacja nadal sprawdza
przesyłkę i nie wysyła potwierdzenia do przewoźnika. Do czasu rozstrzygnięcia możesz użyć **Cofnij oznaczenie**.
Po potwierdzeniu doręczenia pojawi się status od przewoźnika. Zwrot, anulowanie lub problem również zastąpią
tymczasową etykietę, żeby zachować widoczność informacji wymagających uwagi.

## Zdalne otwieranie skrytki

Przy paczce gotowej do odbioru w szczegółach pojawia się przycisk **Otwórz skrytkę zdalnie** — jeśli przewoźnik
pozwala na taki odbiór tej paczki i aplikacja zna położenie automatu.

| Sieć | Zdalne otwieranie | Dlaczego |
|---|---|---|
| InPost Paczkomat | tak | to samo polecenie z konta, którego używa aplikacja InPost |
| DHL BOX | tak | jak wyżej; DHL sam sprawdza odległość i pozwala na 3 otwarcia |
| DPD Pickup (automaty) | nie | skrytkę otwiera się przez Bluetooth z aplikacji DPD |
| Allegro One Box | nie | jak wyżej — Bluetooth z aplikacji Allegro |
| ORLEN Paczka | w aplikacji przewoźnika | z Multi Parcels można też odebrać przesyłkę, pokazując czytnikowi jej oryginalny kod QR |

Dla sieci bez zdalnego otwierania aplikacja jak dotąd pokazuje kod odbioru i kod QR.

### ORLEN Paczka bez wpisywania cyfr

1. Zapisz na telefonie obraz lub zrzut ekranu z jednym **kodem QR odbioru** z wiadomości lub aplikacji ORLEN Paczka.
2. W Multi Parcels otwórz przesyłkę czekającą w automacie ORLEN, wybierz **Dodaj kod QR ze zdjęcia** i wskaż obraz.
3. Porównaj numer przesyłki z wiadomością i potwierdź zapis. Aplikacja nie potrafi sama zweryfikować, do której paczki należy kod.
4. Na automacie wybierz **Odbierz paczkę** i przyłóż powiększony QR do czytnika, zgodnie z [instrukcją ORLEN](https://www.orlenpaczka.pl/automaty-paczkowe/).

Multi Parcels odczytuje QR na urządzeniu. W danych paczki zapisuje tylko odczytaną treść. Nie zapisuje zdjęcia, nie tworzy
kodu z PIN-u ani nie otwiera odnośników zawartych w QR. Kod z obrazu nie trafia do widżetów, udostępniania paczki ani eksportu
konfiguracji. Możesz go usunąć ze szczegółów paczki. Zdjęcie źródłowe pozostaje w Twojej galerii. Jeśli QR jest nieczytelny,
użyj kodu odbioru lub aplikacji ORLEN.

Na Androidzie skrót otwiera zainstalowaną aplikację ORLEN Paczka lub jej kartę
w Google Play. Na iOS przejdź do karty w App Store i stuknij „Otwórz”. Przy automacie wybierz w ORLEN Paczce
właściwą przesyłkę i „Otwórz zdalnie” zgodnie z [instrukcją ORLEN](https://www.orlenpaczka.pl/faq/).
Skrót nie przekazuje numeru paczki, kodu, sesji ani lokalizacji. Powrót nie zmienia statusu odbioru.
[Publiczne API](https://www.orlenpaczka.pl/integracja-z-orlen-paczka/) nie opisuje bezpośredniego otwierania.
O warunki integracji partnerskiej można zapytać przez [formularz ORLEN](https://www.orlenpaczka.pl/formularz-integracje/).

Zabezpieczenia:

- przycisk na ekranie otwierania jest aktywny dopiero **do 100 m od automatu**, przy świeżym (do 15 s) odczycie
  pozycji o dokładności co najmniej 50 m; aplikacja wysyła przewoźnikowi rzeczywistą pozycję telefonu — nigdy zmyśloną,
- przed wysłaniem polecenia zawsze jest **pytanie z nazwą automatu**,
- po otwarciu aplikacja pokazuje numer i położenie skrytki i sama wykrywa zamknięcie drzwiczek; po zamknięciu
  tylko kończy sesję u przewoźnika — odbiór zapisuje sam automat, aplikacja niczego więcej nie wysyła,
- dopóki skrytka stoi otworem, ekranu nie da się przypadkiem zamknąć,
- działa tylko dla Twoich paczek z zalogowanego konta — nie dla numerów dodanych ręcznie.

Funkcja korzysta z nieoficjalnych wywołań (opisanych w otwartych projektach społeczności). Otwarcie skrytki InPost
zadziałało na prawdziwym automacie; zakończenie odbioru po poprawce z 10.12.2026 i cały przebieg DHL **nie są
jeszcze sprawdzone na prawdziwym automacie** — pierwszy raz wypróbuj je, mając pod ręką kod odbioru. Gdyby
przewoźnik odrzucił polecenie, aplikacja pokaże powód, a paczkę odbierzesz kodem.

Aplikacja wysyła wyłącznie wywołania z publicznie opisanego przebiegu odbioru. Wcześniejsze wydania (do builda
2612101620) po zamknięciu skrytki InPost wysyłały dodatkowo `compartment/claim`, co okazało się **zgłoszeniem
reklamacji przy automacie** (skrytka otwierała się ponownie, paczka dostawała status „zareklamowana”). To wywołanie
zostało usunięte, a test pilnuje, żeby żaden adres spoza listy nie mógł wrócić.

## Przypomnienia o miejscu

*Ustawienia → Przypomnienia o miejscu* — dwie niezależne opcje, obie domyślnie wyłączone:

- **W pobliżu punktu odbioru** — gdy telefon znajdzie się w wybranej odległości (200 m – 2 km) od punktu, w którym
  czeka paczka. Jedno przypomnienie na punkt, z listą paczek i terminem odbioru.
- **Gdy dotrę na miejsce** — gdy masz paczki do odbioru i zbliżysz się do zapisanego miejsca.
  Wybierz *Dodaj miejsce*, nadaj mu nazwę i wskaż punkt na mapie. Możesz też wyszukać adres lub użyć bieżącej
  pozycji. Suwakiem ustaw promień (100 m – 2 km) i wybierz *Zapisz*. Dotychczasowy „Dom” pozostaje na liście
  z ustawionym wcześniej promieniem.

Jak to działa i czego się spodziewać:

- okolic pilnuje **system** — aplikacja nie śledzi pozycji i nie musi być otwarta. Wystarcza zgoda na lokalizację
  „Podczas używania aplikacji”, ale **dokładną**: przy lokalizacji przybliżonej iOS okolic nie obserwuje,
- po włączeniu powiadomień i dokładnej lokalizacji w samouczku możesz wybrać **„Zezwalaj zawsze”**.
  Ta zgoda jest opcjonalna. Później zmienisz ją w *Ustawienia → Przypomnienia o miejscu*,
- przypomnienie pojawia się przy **wejściu** w okolicę i powtarza przy każdym kolejnym, dopóki paczka czeka;
  przy jeździe samochodem system zauważa wjazd z opóźnieniem, więc warto wybrać większą odległość,
- aplikacja zgłasza do 12 punktów odbioru, zaczynając od najbliższych terminów, i do 8 własnych miejsc.
  Gdy miejsce pokrywa się z punktem odbioru, dostaniesz jedno powiadomienie,
- położenie punktu podają InPost, DHL, DPD i Allegro; paczki bez współrzędnych liczą się tylko do przypomnienia
  w zapisanych miejscach,
- lista czekających paczek aktualizuje się przy odświeżaniu — po odbiorze przypomnienie znika przy najbliższym
  sprawdzeniu paczek,
- obowiązują zwykłe ustawienia powiadomień: wyciszony numer albo paczka nie przypominają o sobie.

## Pierwsze uruchomienie — lista kontrolna

1. Zakładka **Konta** → dodaj numer, nadaj nazwę i kolor.
2. **Zaloguj do przewoźnika** dla każdego numeru (InPost, DPD, DHL, ORLEN, GLS, Pocztex; opcjonalnie Allegro).
3. Zezwól na powiadomienia; w *Ustawienia → Powiadomienia* wyślij powiadomienie testowe.
4. Wróć do zakładki **Paczki** i pociągnij listę w dół, żeby odświeżyć.
5. W *Ustawienia → Sprawdzanie paczek* ustaw odstępy odświeżania.
6. (Zalecane) W aplikacji **Skróty** dodaj automatyzację z akcją „Odśwież paczki” — patrz niżej.
7. Dodaj **widżet**: przytrzymaj ekran początkowy → *Edytuj* → *Dodaj widżet* → Multi Parcels
   (podgląd i instrukcja: *Ustawienia → Widżety*).

Logowań nie dało się przetestować automatycznie (wymagają Twoich kodów SMS i haseł). Są przeniesione z działających
integracji i pokryte testami na nagranych odpowiedziach; gdyby któreś nie zadziałało, przyczynę pokaże dziennik
synchronizacji.

## Sprawdzanie paczek

Na liście paczek widać, ile źródeł odpowiedziało, a w zakładce Konta widać trwające sprawdzanie każdej integracji. Jedno źródło to jedno konto przewoźnika albo osobno śledzona paczka. W trakcie odświeżania nadal można czytać poprzednią listę.

InPost po pierwszym odczycie przekazuje zmiany od ostatniej zakończonej strony. Aplikacja zapisuje znaczniki lokalnie, oddzielnie dla każdego konta oraz dla przesyłek odbieranych i nadanych. Brak paczki w odpowiedzi przyrostowej nie usuwa jej z listy. Gdy brakuje znacznika lub przewoźnik go odrzuci, aplikacja wraca do pełnego pobrania.

DPD, DHL, GLS, ORLEN Paczka, Pocztex i Allegro nadal przekazują listy. Aplikacja oszczędza zapytania o szczegóły zakończonych przesyłek, jeśli może potwierdzić zgodność wpisu z poprzednim odczytem z tego samego konta. Dla aktywnych dostaw nadal sprawdza m.in. zmiany kodu i kontaktu do kuriera.

Pełne sprawdzenie następuje przy najbliższym odświeżeniu po 24 godzinach od poprzedniego pełnego odczytu. Możesz też uruchomić je od razu dla konkretnej integracji w zakładce Konta. Pociągnięcie listy paczek sprawdza zmiany z zachowaniem tych samych oszczędności.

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

Widżet działa na tej samej zasadzie: nowe statusy dostaje wtedy, gdy aplikacja je pobierze, ale terminy
(„dziś”, „jutro”, „termin odbioru minął”) przelicza sam co godzinę, a doręczone paczki same z niego znikają.

## Architektura

| Katalog | Zawartość |
| --- | --- |
| [ios](ios/) | Projekt Xcode, interfejs SwiftUI w `ios/App/`, rozszerzenie WidgetKit w `ios/Widget/`, wspólne widoki obu celów w `ios/Shared/` i ustawienia podpisu w `ios/Config/`. |
| [android](android/) | Projekt Gradle, interfejs Kotlin i Jetpack Compose w `app/`, połączenie z pakietem Swift przez JNI w `native/`. |
| [shared/ParcelKit](shared/ParcelKit/) | Modele i integracje w `Sources/ParcelKit/`, stan aplikacji i reguły w `Sources/ParcelAppCore/`, narzędzie `parcelctl` oraz testy w `Tests/`. |
| [shared/Localization](shared/Localization/) | Tłumaczenia interfejsu używane przez obie platformy. |
| [shared/Assets](shared/Assets/) | Ikona aplikacji i logotypy przewoźników. |
| [store/apple](store/apple/) i [store/google](store/google/) | Materiały sklepów i instrukcje dystrybucji. |
| [store/website](store/website/) | Publiczna strona z pomocą, polityką prywatności i linkiem `/download/`. Arkusz stylów i skrypty pochodzą z [store/website-src](store/website-src/). Odznaka Google Play pojawia się dopiero po ustawieniu `google_play_public` w [store/apple/config.json](store/apple/config.json) i ponownym zbudowaniu strony. |
| [ci/ios](ci/ios/), [ci/android](ci/android/) i [.github/workflows](.github/workflows/) | Automatyzacja kompilacji, testów i publikacji. |
| [tools](tools/) i [docs](docs/) | Generatory, narzędzia do kontroli projektu i dokumentacja, w tym [zasady wyglądu](docs/DESIGN.md). |

Wspólny pakiet Swift możesz zbudować i przetestować także na Linuksie.

```sh
cd shared/ParcelKit
swift build -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors
swift test
```

GitHub Actions sprawdza pakiet na Linuksie. [Workflow Android](.github/workflows/android.yml) buduje aplikację
i uruchamia testy urządzeniowe po zmianach dotyczących Androida. Kompilację iOS na macOS uruchomisz ręcznie
albo przez `[ios]` lub `[ios-shots]` w komunikacie commita. `[ios-shots:list,detail]` ogranicza zrzuty do wymienionych ekranów,
`[ios-device]` buduje konfigurację `Release` na urządzenie (bez podpisu). Wysyłka do TestFlight to osobny
workflow — [TestFlight z CI](#testflight-z-ci).

## Prywatność

- Brak własnego serwera i śledzenia reklamowego. Zakupy i odnowienia subskrypcji obsługuje Apple przez StoreKit.
  Zbiorcze statystyki użycia w App Store Connect zależą od zgód użytkowników i progów prywatności Apple.
- Tokeny, ciasteczka sesji i klucze API pozostają w lokalnym pęku kluczy. Tylko po włączeniu szyfrowanej kopii
  trafiają w zaszyfrowanej postaci do iCloud i pliku eksportu. Dziennik i zwykła synchronizacja ich nie zawierają.
- *Ustawienia → Dziennik synchronizacji → Wydajność i błędy* pokazuje liczbę błędów HTTP, czas żądań (p95)
  i ostatnie pomiary MetricKit, m.in. zużycie pamięci, awarie i zawieszenia. Pomiary zostają na urządzeniu.
  *Więcej → Kopiuj same pomiary* pozwala je udostępnić bez szczegółów dziennika.
  [Opis pomiarów i raportów Apple](docs/METRICS.md).
- Strony śledzenia UPS / DHL / FedEx są otwierane we wbudowanej przeglądarce z osobnym magazynem danych. Strona
  dostaje tylko numer przesyłki i zachowuje się jak w Safari — łącznie z własnymi skryptami i ciasteczkami przewoźnika.
- Lokalizacja: aplikacja odczytuje pozycję przy zdalnym otwieraniu skrytki i wybieraniu miejsca na mapie.
  Przewoźnik dostaje pozycję w chwili otwierania skrytki. Nazwy, adresy i promienie zapisanych miejsc pozostają
  na urządzeniu w `places.json`, poza iCloud i eksportem konfiguracji. Podpowiedzi adresów i opis miejsca pod pinezką podają
  Mapy Apple: trafia tam wpisywany tekst, oglądana okolica i współrzędne wskazanego punktu.
- Mapa trasy: miejscowości spoza Polski z historii przesyłki („miasto, kraj”) aplikacja wyszukuje w Mapach Apple —
  trafia tam sama nazwa, bez numeru przesyłki. Wynik zostaje w pliku na urządzeniu (`placebook.json`), więc o to
  samo miejsce nie pyta drugi raz; nie trafia do iCloud ani do eksportu.
  Przypomnień o miejscu pilnuje system; aplikacja nie dowiaduje się, gdzie jesteś.
- Widżet dostaje tylko aktywne paczki — bez kodów odbioru, kodów QR, telefonów kurierów i danych logowania.
  Nazwy paczek są oznaczone jako wrażliwe: przy zablokowanym telefonie system może je zasłonić
  (*Ustawienia iOS → Face ID i kod → Dostęp przy zablokowanym ekranie*).

## Uwagi

Aplikacja powstała do użytku prywatnego. Nazwy i logotypy przewoźników są znakami towarowymi ich właścicieli
i służą wyłącznie do oznaczenia przesyłek danego przewoźnika. Dane miejscowości do mapy pochodzą z
[GeoNames](https://www.geonames.org/) (CC BY 4.0).
