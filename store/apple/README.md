# Publikacja w App Store

Wszystko, czego potrzeba do strony aplikacji w sklepie: teksty w 23 językach, grafiki, strona WWW z polityką
prywatności i lista kroków do wykonania w App Store Connect.

## Co tu jest

| Katalog | Zawartość |
| --- | --- |
| `listing/<język>/` | Teksty: `name`, `subtitle`, `promo`, `keywords`, `description`, `whats_new`, hasła plansz (`captions.json`) i teksty strony WWW (`site.json`). Wzorcem jest `pl`. |
| `screenshots/` | Generator grafik: 7 plansz w każdym języku i w trzech formatach - iPhone 6,9 cala (1320 x 2868), iPad 13 cali (2064 x 2752) i iPhone Duo, ekran wewnętrzny (2853 x 2007). Wynik w `screenshots/out/` (poza repozytorium). |
| [store/website](../website/) | Gotowa strona WWW (opis, polityka prywatności, pomoc) we wszystkich językach. Wystarczy wgrać na dowolny hosting plików statycznych. |
| [store/website-src](../website-src/) | Arkusz stylów strony. |
| `config.json` | Adres kontaktowy, adres strony, link i numer aplikacji w App Store, pakiet Google Play, flaga `google_play_public`, data polityki prywatności, informacja, czy aplikacja jest darmowa. |
| `fastlane/` | Układ katalogów dla `fastlane deliver` (generowany, poza repozytorium). |

## Polecenia

Uruchamiaj polecenia z katalogu głównego repozytorium.

```sh
python3 tools/store.py check                 # limity App Store, myślniki, komplet plików (działa też w CI)
node store/apple/screenshots/compose.js       # grafiki we wszystkich językach -> store/apple/screenshots/out
node store/apple/screenshots/compose.js --lang pl,en --slides 1,2 --format ipad,duo
python3 tools/store.py site                  # buduje store/website
python3 tools/store.py export                # store/apple/fastlane/metadata i screenshots
```

Generator grafik potrzebuje Node z Playwright (Chromium), Pythona z Pillow oraz krojów Inter i JetBrains Mono
(oba na licencji OFL). To samo robi ręcznie uruchamiany workflow **App Store (grafiki i teksty)** - wynik
jest artefaktem `app-store-listing`.

## Zasady tekstów

- Krótko, zwyczajnie, bez haseł reklamowych. Jedyny myślnik to łącznik `-`.
- Nazwy przewoźników tylko w opisie (wskazanie, czyje paczki można śledzić). Nigdy w nazwie, podtytule,
  słowach kluczowych ani tekście promocyjnym - tego pilnuje `store.py check`.
- Limity: nazwa 30, podtytuł 30, tekst promocyjny 170, słowa kluczowe 100, opis 4000 znaków.

## Wyszukiwanie w App Store (ASO)

Sklep szuka po trzech polach tekstowych - nazwie, podtytule i ukrytych słowach kluczowych - oraz po kategorii.
Tekst promocyjny się nie liczy, a opisu sklep nie przeszukuje (czyta go za to Google).

- **Nazwa** to marka i krótka fraza po dwukropku: `Multi Parcels: śledź paczki`. Razem najwyżej 30 znaków.
- **Podtytuł** pokazuje, co daje połączenie kont przewoźników. W Polsce to `Wielu kurierów, jedna lista`.
- **Słowa kluczowe** - 100 znaków, przecinki bez spacji, bez słów z nazwy i podtytułu (sklep i tak je zna),
  bez nazw firm. W języku polskim różne formy tego samego słowa są osobnymi słowami (`przesyłka`,
  `przesyłki`, `przesyłek`).
- **Sklep w Polsce przeszukuje dwie wersje językowe naraz: polską i angielską (U.K.).** Dlatego polskie
  i angielskie pola mają różne słowa - razem dają dwa razy więcej miejsca. Angielska (U.K.) wersja liczy się
  też w prawie wszystkich innych krajach.
- **Hasła na planszach** powtarzają frazy z nazwy i podtytułu. Nie jest pewne, czy Apple czyta tekst z grafik,
  ale nic to nie kosztuje, a plansze i tak są pierwszą rzeczą, którą widać w wynikach.
- Pierwsze trzy plansze widać w wynikach wyszukiwania bez wchodzenia na stronę aplikacji, więc są to: lista
  paczek, „paczki dodają się same” i przypomnienia o odbiorze (ekran blokady z powiadomieniami: w pobliżu
  automatu, przed terminem, po powrocie do domu). Dalej: kod odbioru, widżety, udostępnianie, prywatność.
- Po trzech dniach korzystania z paczek i powrocie ze szczegółów doręczonej przesyłki aplikacja raz
  wywołuje systemową prośbę o ocenę. O jej pokazaniu decyduje iOS. W TestFlight system jej nie wyświetla.
  Ręczne otwarcie formularza w ustawieniach wyłącza automatyczną prośbę na tej instalacji.

`store.py check` pilnuje limitów, powtórzeń, nazw firm i tego, żeby słowa kluczowe wykorzystywały miejsce.

## Wyszukiwanie w Google (SEO strony WWW)

Każda wersja językowa strony ma własny tytuł, opis i nagłówek (`site.json` -> `seo`), napisane frazami,
które ludzie wpisują w wyszukiwarkę. Generator dodaje resztę sam:

- adres kanoniczny i powiązanie wersji językowych (`hreflang`, z angielską jako domyślną),
- dane strukturalne schema.org: aplikacja (`SoftwareApplication`) i pytania z pomocy (`FAQPage`),
- podgląd linku w komunikatorach i mediach społecznościowych (obraz 1200 x 630 z trzech pierwszych plansz),
- `sitemap.xml` i `robots.txt`,
- baner „Otwórz w App Store” w Safari na iPhonie (gdy w `config.json` jest `app_store_id`),
- stronę główną z pełną treścią zamiast samego przekierowania.

Adres kanoniczny, `hreflang`, podgląd linku i mapa witryny wymagają pełnych adresów, więc pojawiają się
dopiero po wpisaniu `site_url` w `config.json`. Strona nie ma zewnętrznych skryptów, czcionek ani narzędzi
śledzących - ładuje się szybko, co też liczy się w wynikach.

Po wgraniu strony warto dodać ją w Google Search Console i wskazać tam `sitemap.xml`.

## Języki

Aplikacja i strona WWW: 23 języki. App Store Connect nie ma strony produktu po bułgarsku, litewsku, łotewsku
ani estońsku - w tych krajach sklep pokaże wersję angielską, a sama aplikacja i tak działa w tych językach.
Angielski jest eksportowany jako `en-GB` i `en-US`, portugalski jako `pt-PT`.

## Grafiki

Plansze to własne rysunki: ramki urządzeń (telefon, tablet, otwarty telefon składany), ikony, mapa i tło są
narysowane od zera, a przewoźników oznaczają kafelki z literami zamiast logo. Ekrany odwzorowują prawdziwy
wygląd aplikacji, a teksty interfejsu pochodzą z jej tłumaczeń.

| Format | Rozmiar | Katalog | Co pokazuje |
| --- | --- | --- | --- |
| iPhone 6,9 cala | 1320 x 2868 | `out/<język>/` | układ telefonu |
| iPad 13 cali | 2064 x 2752 | `out/<język>/ipad/` | lista i szczegóły obok siebie, pasek zakładek u góry |
| iPhone Duo (ekran wewnętrzny, poziomo) | 2853 x 2007 | `out/<język>/duo/` | to samo na otwartym telefonie; paski systemowe pionowo przy prawej krawędzi, blokada przez Touch ID |

Plansze iPada są obowiązkowe, odkąd aplikacja działa na iPadzie. [Apple](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
wymaga zrzutów iPhone'a Duo od kwietnia 2027 dla aplikacji używających SDK iOS 27.1 lub nowszego.
`store.py export` umieszcza plansze iPhone'a i iPada w `fastlane/screenshots/<wersja>/` (iPad z przedrostkiem
`ipad-`), a plansze Duo osobno w `fastlane/screenshots-duo/<wersja>/`. Skrypt wysyła trzy zestawy przez
App Store Connect API. Dla Duo używa typu [`APP_IPHONE_DUO`](https://github.com/fastlane/fastlane/blob/master/spaceship/lib/spaceship/connect_api/models/app_screenshot_set.rb).

### Nagłówek i wyniki wyszukiwania

Nagłówek `product/header.png` ma 3840 × 1646 px. Kadr wyszukiwania w `product/search/` ma
1920 × 1280 px i pokazuje lokalne powiadomienie w języku strony. Obie wersje angielskie korzystają z jednego pliku.
Generator wymaga Open Sans i Playwright z Chromium. Uruchom `node store/apple/screenshots/search.js`.
Po sprawdzeniu grafik zapisz pliki PNG RGB w repozytorium. Zakres `assets` sprawdza istniejące przypisania,
uzupełnia wolne miejsca i potwierdza wynik w Apple. Aktualizacja poprzedniego wzoru wymaga zgodności sumy kontrolnej. Ręcznie dodane grafiki pozostają bez zmian.

### Galerie urządzeń

Aby dodać wyłącznie galerie iPhone'a Duo, wybierz zakres `duo` w **App Store Connect (szkic)**.
Wersja musi mieć już wszystkie 20 lokalizacji. Skrypt sprawdza po siedem plansz na lokalizację
i przesyła brakujące pliki. Zachowuje metadane, wcześniejsze galerie iPhone'a i iPada oraz powiązanie
z buildem. Nie uruchamia wymiany planszy 03. Te same kroki można wykonać z wiersza poleceń.

```sh
node store/apple/screenshots/compose.js --format duo
python3 tools/store.py export --duo-only
python3 ci/ios/listing.py --version 1.0 --duo-only
```

Apple wymaga, żeby grafiki pokazywały aplikację w działaniu. Przed wysłaniem do recenzji warto podmienić
makiety na prawdziwe zrzuty z symulatora:

```sh
APP_LANG=de BRAND_LOGOS=0 FULL_SIZE=1 APPEARANCES=light DEVICE_NAME="iPhone 17 Pro Max" \
  SCREENS="list detail numbers share" ci/ios/screenshots.sh <App.app> <bundle id> raw/de
node store/apple/screenshots/compose.js --lang de --raw raw
```

`compose.js --raw` wstawia w ramkę telefonu plik `raw/<język>/<ekran>-light.png`, a gdy go nie ma, zostawia
makietę. Plansze iPada i iPhone'a Duo zawsze powstają z makiet. Zrzuty z tych urządzeń robi ten sam skrypt
z `DEVICE_MATCH="iPad Pro 13"` albo `DEVICE_MATCH="Duo"` (i `ORIENTATION=landscape` dla poziomu).

Symulator iPhone'a Duo startuje zamknięty, a `simctl` (Xcode 27.2) nie potrafi go otworzyć - robi to tylko
Device Hub. Skrypt zapisuje więc oba ekrany (`*-d1.png` zewnętrzny, `*-d3.png` wewnętrzny), ale wewnętrzny jest
czarny, dopóki ktoś nie otworzy symulatora ręcznie. Dlatego plansze Duo są makietami zgodnymi z wytycznymi
Apple dla otwartego telefonu, a nie zrzutami.

Aby zmienić tylko nazwy, podtytuły i słowa kluczowe w istniejących wersjach językowych,
wybierz zakres `names` zadania **App Store Connect (szkic)**. Skrypt porówna zapisane
pola z eksportem. Galerie, opisy, powiązanie kompilacji i subskrypcje pozostaną bez zmian.

Do zmiany samego tekstu promocyjnego użyj zakresu `promo`. Teksty z `listing/<język>/promo.txt`
mogą mieć do 170 znaków. Po zapisie skrypt odczytuje pole `promotionalText` z App Store Connect
i porównuje je z eksportem dla każdej lokalizacji szkicu.

## Instrukcje do testów

W zadaniu **App Store Connect (szkic)** wybierz zakres `testing`, wersję i numer builda z TestFlight.
Skrypt sprawdza stan wewnętrznych testów, następnie wypełnia puste pola „Co testować” tekstami
z `store/apple/testing/<wersja>/<język sklepu>.txt`. Zachowuje wpisane już instrukcje.
Nie zmienia grup testerów, nie wysyła zaproszeń ani nie zgłasza kompilacji do zewnętrznych testów.

## Szkic do recenzji w App Store Connect

### Aktualizacja opublikowanej aplikacji

1. Zawsze zaktualizuj punkty w `shared/Releases/` przed wydaniem. Uruchom `python3 tools/release_history.py generate`, aby odświeżyć katalog aplikacji oraz pliki `store/apple/listing/<język>/whats_new.txt`. Sprawdź wynik przez `python3 tools/release_history.py check`.
2. Na gałęzi `main` uruchom **TestFlight** w trybie `store`. Archiwum będzie można przypisać do wersji w App Store. Zwykły tryb `upload` jest przeznaczony dla zespołu testów wewnętrznych.
3. Workflow przygotuje szkic tej aktualizacji z ręcznym wydaniem, opisami zmian, danymi App Review i wskazaną kompilacją. Zachowa istniejące galerie, opisy aplikacji, ceny i subskrypcje. Jeśli Apple potrzebuje więcej czasu na przetworzenie pliku, uruchom **App Store Connect (szkic)** w zakresie `update` z numerami wersji i kompilacji z poprzedniego kroku.
4. W App Store Connect sprawdź szkic i wybierz **Submit for Review**. Gdy Apple zatwierdzi wersję z ręcznym wydaniem, udostępnij ją przyciskiem **Release This Version**.

### Kraje dystrybucji

W GitHub Actions wybierz **App Store · kraje dystrybucji** na gałęzi `main`.
Dostępność dotyczy również aktualnie wydanej aplikacji. Zmiana rynków nie wysyła szkicu do recenzji.

- `check` odczytuje ceny pobrania i subskrypcji, dostępność obu planów Pro, dwutygodniowe okresy próbne i statusy poszczególnych sklepów.
- `apply` rozszerza istniejące plany Pro i uzupełnia brakujące oferty próbne. Po sprawdzeniu cenników włącza pobieranie we wszystkich aktualnych sklepach Apple. Ponowienie uzupełnia brakujące wpisy.

Zachowujemy lokalne ceny Apple i polski harmonogram promocji. Każdy uprawniony użytkownik może skorzystać z jednej próby w grupie Pro.
Stan `AVAILABLE` oznacza dostępność publiczną. Inne statusy mogą oznaczać przetwarzanie zmiany lub wymóg dodatkowych dokumentów w danym kraju.
Gdy Apple doda kolejne terytorium, ponów kontrolę i uzupełnij jego dostępność oraz okres próbny.
Kraj w ustawieniach aplikacji określa obsługiwanych przewoźników i pozostaje niezależny od kraju konta Apple.

### Pełna konfiguracja

Po zmianach aplikacji iOS na `main` workflow TestFlight automatycznie wysyła kompilację do testów
wewnętrznych. Zakres `testing` sprawdza jej dostępność i uzupełnia instrukcje dla testerów.
Zgłoszenie do recenzji i wydanie produkcyjne pozostają ręczne.

Oba znaczniki `[testflight] [distribution]` w commicie na `main` przygotowują również szkic w sklepie.
Samo `[testflight]` wymusza testy nawet przy braku zmian w aplikacji. Przy ponowieniu dla istniejącego builda wybierz w Actions workflow
szkicu, wersję, numer builda i zakres. `review` przypisuje build po uzyskaniu stanu VALID,
`subscriptions` ustawia polskie plany, `listing` wysyła materiały, `draft` dodaje gotowe pozycje
do szkicu, a `all` wykonuje całość. Dodatkowy znacznik `[refresh]` uruchamia zakres `refresh`,
który aktualizuje teksty, grafiki strony produktu, subskrypcje, build i szkic z zachowaniem galerii.
Zakres `texts` zmienia tylko teksty istniejących stron. Żaden z tych kroków nie wysyła aplikacji do recenzji.

- Zrzut z symulatora do recenzji planów zapisujemy w `store/apple/review/paywall.png`. Po zmianie ekranu
  wygeneruj go przez `[ios-shots:paywall] [ios-look:light] [ios-on:max]` i sprawdź przed podmianą.
- Pola kontaktowe pochodzą z App Review lub TestFlight. Jeśli ich tam nie ma, użyj sekretów
  `REVIEW_FIRST_NAME`, `REVIEW_LAST_NAME`, `REVIEW_PHONE`. Publiczną informację o prawach autorskich
  można ustawić zmienną `APP_COPYRIGHT`. Nie wpisuj telefonu ani danych dostępowych do repozytorium.
- Po zakończeniu sprawdź stan umów, oświadczenia o prywatności, prawach do treści i status DSA w panelu
  Apple. Skrypt nie akceptuje umów ani nie składa tych deklaracji w imieniu właściciela.

## Lista kroków

1. **Kontakt i polityka prywatności** są w `config.json` i `listing/<język>/site.json`.
   Po zmianie uruchom `python3 tools/store.py site` i zapisz wygenerowane pliki HTML oraz Markdown.
   Aplikacja otwiera politykę pod adresem `https://multiparcels.home-labs.pl/<język>/privacy.html`.
2. **Adresy dla Apple** pochodzą z `site_url`. Linki prowadzą do strony aplikacji, polityki prywatności
   i pomocy w języku danej wersji sklepu. Po zmianie strony zaktualizuj w GitOps rewizję repozytorium
   z katalogiem `store/website`. Dostępność opublikowanych stron sprawdzisz przez `python3 ci/ios/check_site.py`.
3. **Teksty i grafiki** trafiają do edytowalnej wersji w App Store Connect przez
   `python3 ci/ios/listing.py --version 1.0` po wykonaniu `node store/apple/screenshots/compose.js --format iphone,ipad,duo`
   i `python3 tools/store.py export`. Skrypt używa tych samych sekretów co TestFlight.
   Wymaga siedmiu plansz każdego formatu dla wszystkich języków sklepu. Wznawia przerwany zestaw,
   zgłasza konflikt z innymi plikami i nie wysyła wersji do recenzji. Poprzednią planszę 03 z oznaczeniem
   Pro zastępuje dopiero po porównaniu sumy kontrolnej z poprzednim eksportem, potwierdzeniu nowego
   pliku i kolejności w galerii przez Apple.
   Pole „Co nowego” trafia tylko do aktualizacji. Zakresy `listing` i `all` obejmują wszystkie trzy formaty.
4. **Multi Parcels Pro** to opcjonalna subskrypcja miesięczna lub roczna na dodatkowe numery
   i integracje oraz maksymalnie osiem zapisanych miejsc. Bez subskrypcji można korzystać z jednego
   numeru, trzech integracji, przypomnień przy punktach odbioru i jednego zapisanego miejsca. Pobranie aplikacji
   pozostaje bezpłatne (`free: true`). Warunki i link do standardowej umowy Apple są w opisach.
   Ceny i okres próbny dla uprawnionych osób określa konfiguracja subskrypcji.
5. **Prywatność aplikacji.** MetricKit działa na urządzeniu. Udostępnianiem analiz i raportów
   o awariach zarządza Apple. Wiadomości na adres pomocy wysyła sam użytkownik.
   Przy deklaracji prywatności w App Store Connect uwzględnij też zasady obsługi tych wiadomości.
6. **Szyfrowanie.** Aplikacja używa tylko szyfrowania systemowego (HTTPS) - w projekcie jest już
   `ITSAppUsesNonExemptEncryption = NO`.
7. **Status przedsiębiorcy (DSA).** Żeby aplikacja była dostępna w Unii Europejskiej, w App Store Connect
   trzeba zadeklarować, czy jesteś przedsiębiorcą.
8. **Informacje dla recenzenta.** Logowanie do przewoźników wymaga polskiego numeru telefonu i kodu SMS,
   więc recenzent nie zaloguje się sam. Wpisz w uwagach:
   - Ustawienia -> O aplikacji -> „Tryb demonstracyjny”, potem ponowne uruchomienie aplikacji: przykładowe
     paczki, wszystkie ekrany, bez sieci.
   - Bez konta działa też dodawanie paczki po numerze przesyłki (Paczki -> +).
9. **CarPlay.** Patrz `docs/CARPLAY.md` - widżety działają od razu, pełny ekran CarPlay wymaga zgody Apple.
10. **Po publikacji.** `app_store_url` i `app_store_id` są już w `config.json`. Po zmianie strony
    uruchom `python3 tools/store.py site`, zapisz `store/website` i w GitOps przypnij pełny SHA commita
    z `main` w `apps/home-labs-www/multiparcels/values.yaml`. Przycisk App Store prowadzi wtedy do sklepu,
    a Safari na iPhonie pokazuje baner aplikacji. Jeśli aplikacja będzie płatna, zmień `free` na `false`.
11. **Google Play na stronie.** Dopóki publiczna karta w Google Play nie działa, zostaw
    `"google_play_public": false` w `store/apple/config.json`. Strona pokazuje wtedy „Android wkrótce”
    zamiast odznaki Play, a `https://multiparcels.home-labs.pl/download/` na Androidzie nie otwiera
    martwego linku. Gdy produkcja w Google Play będzie dostępna, ustaw `"google_play_public": true`,
    zbuduj stronę ponownie (`python3 tools/store.py site`) i wdróż nowy commit. Wtedy pojawią się
    odznaki Play, a `/download/` na Androidzie przekieruje do
    `https://play.google.com/store/apps/details?id=pl.homelabs.multiparcels`.
    Adresy reklamowe: `/download/` oraz wersje językowe `/pl/download/`, `/en/download/` itd.
    Nginx serwuje `download/index.html`, więc katalog ze ukośnikiem na końcu jest właściwym adresem;
    `/download` przekierowuje do `/download/`.

## Ryzyka, o których trzeba wiedzieć

- **Nieoficjalne API przewoźników.** Aplikacja łączy się z przewoźnikami tak jak ich własne aplikacje, bez
  umowy z nimi. Wytyczne Apple (5.2.2) pozwalają pokazywać treści z cudzych usług tylko zgodnie z ich
  regulaminami i Apple może poprosić o potwierdzenie zgody. To najpoważniejsze ryzyko odrzucenia.
- **Znaki towarowe.** W samej aplikacji są logo przewoźników (da się je wyłączyć w Ustawieniach -> Wygląd).
  Grafiki sklepowe ich nie zawierają. Nazwy firm występują tylko opisowo, z wyraźną informacją, że aplikacja
  jest niezależna. Przewoźnik może mimo to zażądać usunięcia swojego znaku.
- **Nazwa.** Na Litwie działa firma z produktem „MultiParcels” (oprogramowanie do etykiet i wysyłek dla
  sklepów internetowych). To inny odbiorca, ale ta sama branża i prawie ta sama nazwa. Przed publikacją
  sprawdź w bazie TMview (EUIPO), czy nazwa jest zastrzeżona. Gdyby miała być zmieniona: nazwa w sklepie jest
  w `listing/<język>/name.txt`, a nazwa pod ikoną w ustawieniach projektu (`CFBundleDisplayName`).
- **Tłumaczenia.** Powstały maszynowo i nie były czytane przez osoby, dla których to język ojczysty. Przed
  publikacją warto dać do przejrzenia przynajmniej języki głównych rynków.
- **Makiety zamiast zrzutów.** Opisane wyżej w części „Grafiki”.
- **Przypomnienia a tryb skupienia.** Opis i trzecia plansza obiecują przypomnienia o odbiorze. Aplikacja
  oznacza je jako pilne, ale identyfikator aplikacji nie ma jeszcze uprawnienia „Time Sensitive
  Notifications” (`com.apple.developer.usernotifications.time-sensitive`), więc iOS pokazuje je jak zwykłe
  powiadomienia i tryb skupienia może je wyciszyć. Do włączenia w App ID i w `ios/Config/*.entitlements` przy
  najbliższej kompilacji na macOS.
- **Słowa na automat paczkowy.** W kilku językach słowo kluczowe albo opis używa potocznej nazwy automatu
  (np. hr i sl „paketomat”, uk „поштомат”, lt „paštomatas”, lv „pakomāts”, da „pakkeboks”). Uznane za słowa
  ogólne, ale bez sprawdzenia w rejestrach znaków - przed publikacją na danym rynku warto to potwierdzić.
- **Przypomnienie w pobliżu punktu** działa tylko u przewoźników, którzy podają położenie punktu (InPost,
  DHL, DPD, Allegro). Opis mówi ogólnie „automat albo punkt, w którym czeka paczka”.
- **Ikona.** Pinezka z paczką to motyw powszechny w branży (jest w wielu zestawach gotowych ikon), więc
  ikona jest własnym rysunkiem, ale nie jest mocno odróżniająca. Nie była porównywana z bazami znaków
  towarowych - przed publikacją warto przejrzeć TMview (wyszukiwanie obrazem) razem ze sprawdzeniem nazwy.

## Dostępność

[Lista prób na iPhonie i iPadzie](../../docs/ACCESSIBILITY.md) obejmuje najważniejsze zadania. W GitHub Actions wybierz **App Store - deklaracje dostępności** na gałęzi `main`.

- `inspect` odczytuje osobne deklaracje dla każdej rodziny urządzeń.
- `draft` tworzy brakujące szkice i uzupełnia puste. W `features` wpisz po przecinku wyłącznie funkcje potwierdzone na obu rodzinach. Inna treść istniejącej deklaracji zatrzymuje zapis.
- `publish` wymaga identycznego zestawu funkcji i wersji iOS dostępnej w sprzedaży. [Apple pozwala opublikować etykiety po premierze](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/manage-accessibility-nutrition-labels/). Operacja dotyczy samych etykiet dostępności.

Klucze to `dark`, `reduced-motion`, `without-color`, `larger-text`, `contrast`, `voiceover` oraz `voice-control`. Gdy wsparcie różni się między urządzeniami, edytuj deklaracje oddzielnie w App Store Connect.
