# Publikacja w App Store

Wszystko, czego potrzeba do strony aplikacji w sklepie: teksty w 23 językach, grafiki, strona WWW z polityką
prywatności i lista kroków do wykonania w App Store Connect.

## Co tu jest

| Katalog | Zawartość |
| --- | --- |
| `listing/<język>/` | Teksty: `name`, `subtitle`, `promo`, `keywords`, `description`, `whats_new`, hasła plansz (`captions.json`) i teksty strony WWW (`site.json`). Wzorcem jest `pl`. |
| `screenshots/` | Generator grafik: 6 plansz 1320 x 2868 (iPhone 6,9 cala) w każdym języku. Wynik w `screenshots/out/` (poza repozytorium). |
| `site/` | Gotowa strona WWW (opis, polityka prywatności, pomoc) we wszystkich językach. Wystarczy wgrać na dowolny hosting plików statycznych. |
| `site-src/` | Arkusz stylów strony. |
| `config.json` | Adres kontaktowy, adres strony, link do App Store, data polityki prywatności. |
| `fastlane/` | Układ katalogów dla `fastlane deliver` (generowany, poza repozytorium). |

## Polecenia

```sh
python3 tools/store.py check                 # limity App Store, myślniki, komplet plików (działa też w CI)
node AppStore/screenshots/compose.js         # grafiki we wszystkich językach -> AppStore/screenshots/out
node AppStore/screenshots/compose.js --lang pl,en --slides 1,2
python3 tools/store.py site                  # buduje AppStore/site
python3 tools/store.py export                # AppStore/fastlane/metadata i screenshots
```

Generator grafik potrzebuje Node z Playwright (Chromium), Pythona z Pillow oraz krojów Inter i JetBrains Mono
(oba na licencji OFL). To samo robi ręcznie uruchamiany workflow **App Store (grafiki i teksty)** - wynik
jest artefaktem `app-store-listing`.

## Zasady tekstów

- Krótko, zwyczajnie, bez haseł reklamowych. Jedyny myślnik to łącznik `-`.
- Nazwy przewoźników tylko w opisie (wskazanie, czyje paczki można śledzić). Nigdy w nazwie, podtytule,
  słowach kluczowych ani tekście promocyjnym - tego pilnuje `store.py check`.
- Limity: nazwa 30, podtytuł 30, tekst promocyjny 170, słowa kluczowe 100, opis 4000 znaków.

## Języki

Aplikacja i strona WWW: 23 języki. App Store Connect nie ma strony produktu po bułgarsku, litewsku, łotewsku
ani estońsku - w tych krajach sklep pokaże wersję angielską, a sama aplikacja i tak działa w tych językach.
Angielski jest eksportowany jako `en-GB` i `en-US`, portugalski jako `pt-PT`.

## Grafiki

Plansze to własne rysunki: ramka telefonu, ikony, mapa i tło są narysowane od zera, a przewoźników oznaczają
kafelki z literami zamiast logo. Ekrany odwzorowują prawdziwy wygląd aplikacji, a teksty interfejsu pochodzą
z jej tłumaczeń.

Apple wymaga, żeby grafiki pokazywały aplikację w działaniu. Przed wysłaniem do recenzji warto podmienić
makiety na prawdziwe zrzuty z symulatora:

```sh
APP_LANG=de BRAND_LOGOS=0 FULL_SIZE=1 APPEARANCES=light DEVICE_NAME="iPhone 17 Pro Max" \
  SCREENS="list detail numbers share" ci/screenshots.sh <App.app> <bundle id> raw/de
node AppStore/screenshots/compose.js --lang de --raw raw
```

`compose.js --raw` wstawia w ramkę plik `raw/<język>/<ekran>-light.png`, a gdy go nie ma, zostawia makietę.

## Lista kroków

1. **Dane kontaktowe.** Wpisz w `config.json` adres e-mail do kontaktu (`contact_email`) i uruchom
   `python3 tools/store.py site`. Bez tego na stronie jest adres zastępczy `support@example.com`.
2. **Strona WWW.** Wgraj katalog `site/` na hosting (np. GitHub Pages z publicznego repozytorium, Cloudflare
   Pages, Netlify). Adres wpisz jako `site_url` w `config.json`. Polityka prywatności:
   `<site_url>/<język>/privacy.html`, pomoc: `<site_url>/<język>/support.html`.
3. **Teksty i grafiki.** `python3 tools/store.py export`, a potem `fastlane deliver --metadata_path
   AppStore/fastlane/metadata --screenshots_path AppStore/fastlane/screenshots --skip_binary_upload
   --force` z kluczem API App Store Connect. Można też wkleić teksty ręcznie - są w `listing/<język>/`.
4. **Informacje o aplikacji.** Kategoria: Narzędzia, dodatkowa: Zakupy. Wiek: 4+.
5. **Prywatność aplikacji.** Aplikacja nie ma serwera i niczego nie wysyła twórcy, więc deklaracja to
   „Dane nie są zbierane”. Dane logowania trafiają wyłącznie do przewoźnika, którego użytkownik sam wybiera.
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
10. **Po publikacji.** Wpisz link do sklepu jako `app_store_url` w `config.json` i zbuduj stronę ponownie -
    przycisk „Wkrótce w App Store” zamieni się w link.

## Ryzyka, o których trzeba wiedzieć

- **Nieoficjalne API przewoźników.** Aplikacja łączy się z przewoźnikami tak jak ich własne aplikacje, bez
  umowy z nimi. Wytyczne Apple (5.2.2) pozwalają pokazywać treści z cudzych usług tylko zgodnie z ich
  regulaminami i Apple może poprosić o potwierdzenie zgody. To najpoważniejsze ryzyko odrzucenia.
- **Znaki towarowe.** W samej aplikacji są logo przewoźników (da się je wyłączyć w Ustawieniach -> Wygląd).
  Grafiki sklepowe ich nie zawierają. Nazwy firm występują tylko opisowo, z wyraźną informacją, że aplikacja
  jest niezależna. Przewoźnik może mimo to zażądać usunięcia swojego znaku.
- **Tłumaczenia.** Powstały maszynowo i nie były czytane przez osoby, dla których to język ojczysty. Przed
  publikacją warto dać do przejrzenia przynajmniej języki głównych rynków.
- **Makiety zamiast zrzutów.** Opisane wyżej w części „Grafiki”.
