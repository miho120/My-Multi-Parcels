# Multi Parcels w Google Play

Aplikacja ma stały identyfikator **`pl.homelabs.multiparcels`**. Automatyzacja obsługuje kartę sklepu w 23 językach, polskie i angielskie galerie telefonu i tabletów 7″ i 10″, abonament Pro oraz ścieżkę **Internal testing**. Dostęp do produkcji pozostaje u właściciela. Klucze, hasła i JSON konta usługi nie są potrzebne w rozmowie.

## Pierwsze uruchomienie

### 1. Załóż aplikację w Play Console

1. W [Google Play Console](https://play.google.com/console) dokończ weryfikację konta dewelopera. Dla subskrypcji uzupełnij też profil płatności sprzedawcy.
2. Wybierz **All apps → Create app**, język **Polish (Poland)**, nazwę **Multi Parcels – śledź paczki**, typ **App**, pobieranie **Free**. Zaakceptuj wymagane przez Google oświadczenia po ich sprawdzeniu.
3. Na początek wybierz rynek Polska. Podczas pierwszej wysyłki włącz **Play App Signing** z kluczem aplikacji wygenerowanym przez Google. Poniżej tworzysz oddzielny klucz do przesyłania aktualizacji.

### 2. Skonfiguruj podpis w GitHub Actions

Jeżeli istnieje już klucz przesyłania tej aplikacji, użyj go. W przeciwnym razie na swoim komputerze z JDK 17+ i [GitHub CLI](https://cli.github.com/) wykonaj polecenia z katalogu poza repozytorium. `keytool` poprosi o hasło i dane certyfikatu. Przy formacie PKCS12 użyj tego samego silnego hasła do magazynu i klucza.

```bash
umask 077
keytool -genkeypair -v -keystore multiparcels-upload.p12 -storetype PKCS12 \
  -alias upload -keyalg RSA -keysize 3072 -validity 10000
repo=miho120/My-Multi-Parcels
gh auth login
base64 < multiparcels-upload.p12 | tr -d '\r\n' | gh secret set ANDROID_UPLOAD_KEYSTORE_BASE64 --repo "$repo"
gh secret set ANDROID_UPLOAD_KEY_ALIAS --body upload --repo "$repo"
gh secret set ANDROID_UPLOAD_STORE_PASSWORD --repo "$repo"
gh secret set ANDROID_UPLOAD_KEY_PASSWORD --repo "$repo"
```

Dwa ostatnie polecenia odczytują hasło interaktywnie. Zachowaj zaszyfrowaną kopię magazynu i hasło w menedżerze haseł. Sekrety można też zapisać w [Settings → Secrets and variables → Actions → Secrets](https://github.com/miho120/My-Multi-Parcels/settings/secrets/actions). Chroń gałąź `main` i zmiany w workflow przed zapisem przez osoby bez uprawnień do wydania aplikacji.

### 3. Wgraj pierwszy pakiet

1. W [Actions → Android](https://github.com/miho120/My-Multi-Parcels/actions/workflows/android.yml) uruchom kompilację z `main` i poczekaj na testy oraz zrzuty. Na razie pozostaw `GOOGLE_PLAY_ENABLED` puste.
2. Z artefaktu **android-release** wypakuj podpisany plik `.aab`. W Play Console otwórz **Test and release → Testing → Internal testing → Create new release**. Wgraj ten plik i zapisz wersję roboczą. Pakietu nie trzeba publikować w produkcji.
3. Dodaj listę wewnętrznych testerów w **Internal testing → Testers**. Do zakupów testowych dopisz konta Google w **Settings → License testing**. Kopiuj link dołączenia do testu dopiero po rozpoczęciu udostępniania. Instalacja z linku Google Play zapewnia właściwą obsługę zakupów.
4. W **Monetize with Play → Monetization setup → Licensing** skopiuj publiczny klucz RSA Base64 aplikacji bez odstępów i nagłówków. Wpisz go jako zmienną `PLAY_LICENSE_KEY` w GitHub. Od kolejnej kompilacji będzie używany do dodatkowej weryfikacji podpisów zakupów.

Google wymaga [pierwszego pakietu wgranego przez Play Console](https://developers.google.com/android-publisher/edits) i ręcznego zaakceptowania oświadczeń. Jeżeli w Play Console aplikacja pozostaje w stanie Draft, API może tworzyć wyłącznie wersje robocze. Pierwszą wersję wewnętrzną udostępnij testującym z Play Console po sprawdzeniu konfiguracji.

### 4. Połącz GitHub z Google bez stałego klucza API

W [Google Cloud](https://console.cloud.google.com/) utwórz projekt dla aplikacji. Będąc właścicielem projektu, w [Cloud Shell](https://shell.cloud.google.com/) prześlij plik [setup-cloud.sh](setup-cloud.sh) i wykonaj poniższą komendę z identyfikatorem projektu.

```bash
bash setup-cloud.sh ID_PROJEKTU_GOOGLE_CLOUD
```

Skrypt włącza niezbędne API, tworzy konto usługi i konfiguruje krótkotrwałe uwierzytelnienie GitHub OIDC. Warunek sprawdza numery właściciela i repozytorium, gałąź `main`, zdarzenie oraz dozwolony workflow.

- W [GitHub → Settings → Secrets and variables → Actions → Variables](https://github.com/miho120/My-Multi-Parcels/settings/variables/actions) zapisz wypisane wartości `PLAY_SERVICE_ACCOUNT` i `PLAY_IDENTITY_PROVIDER`. Wartości są identyfikatorami, bez kluczy prywatnych.
- W Play Console przejdź do **Users and permissions → Invite new users**. Jako adres wpisz `PLAY_SERVICE_ACCOUNT`. W **App permissions** wskaż wyłącznie Multi Parcels i przyznaj **View app information (read-only)**, **Release apps to testing tracks** oraz **Manage store presence**. Ostatnie uprawnienie obejmuje produkty i ceny. Zachowaj przy sobie administrację, zamówienia i publikowanie produkcyjne.
- Wybierz **Invite user**. Propagacja uprawnień może potrwać. Przy błędzie 403 sprawdź nazwę pakietu, uprawnienia nadane aplikacji i aktywację Google Play Android Developer API.

### 5. Uzupełnij kartę i włącz automatyzację

W [Actions → Google Play · testy i karta aplikacji](https://github.com/miho120/My-Multi-Parcels/actions/workflows/android-publish.yml) wybierz `main`. Do `run_id` wpisz ostatnią liczbę z adresu zakończonego sukcesem przebiegu `android.yml` z `main`, np. z `…/actions/runs/123456789` wpisz `123456789`. Używaj aktualnych materiałów. Dostępne tryby opisuje tabela.

| Tryb | Potrzebuje run_id | Wynik |
| --- | --- | --- |
| `listing` | tak | Aktualizuje e-mail, stronę pomocy i teksty w 23 językach, a także ikonę, grafikę i galerie PL/EN. |
| `draft` | tak | Jak `listing`, dodatkowo tworzy szkic wersji w testach wewnętrznych z podpisanym AAB i opisem zmian. Rozpoznaje już wgrany AAB po SHA-256. |
| `internal` | tak | Udostępnia pakiet grupie wewnętrznej. Zachowuje kartę sklepu. |
| `catalog` | nie | Tworzy i aktywuje plany oraz okresy próbne Pro dla Polski i dodaje brakujące tłumaczenia Pro. Zachowuje istniejące opisy. Ta operacja działa bezpośrednio na katalogu, niezależnie od szkicu wydania. |
| `prices` | nie | Sprawdza datę promocji i ceny. Po promocji aktualizuje ceny nowych subskrypcji. |

Najpierw wybierz `listing` dla ręcznie wgranej wersji i `catalog` dla Pro. Uzupełnij [deklaracje aplikacji](DECLARATIONS.md). Potem ustaw poniższe [zmienne Actions](https://github.com/miho120/My-Multi-Parcels/settings/variables/actions) w repozytorium.

| Zmienna | Znaczenie wartości `true` |
| --- | --- |
| `GOOGLE_PLAY_ENABLED` | Po udanym wydaniu Androida z `main` wysyła testowy AAB i kartę do szkicu. |
| `GOOGLE_PLAY_AUTO_TEST` | Razem z poprzednią zmienną przełącza kolejne wydania na automatyczną dystrybucję wyłącznie do testerów wewnętrznych. Kartę odświeżasz osobno przez `listing`. |
| `GOOGLE_PLAY_PRICES` | Uruchamia zaplanowaną zmianę cen po zakończeniu promocji. |

Tryby `listing` i `draft` zarządzają całymi galeriami PL/EN i polami tekstowymi wszystkich 23 tłumaczeń. Przy zmianach wykonanych w konsoli zapisz je również w repozytorium przed uruchomieniem. Wydanie aktualizuje wyłącznie ścieżkę `internal`. Google może odmówić zapisu z `changesNotSentForReview=true` ze względu na stan aplikacji. Workflow zatrzyma się wtedy bez ponowienia zapisu z innymi warunkami recenzji. Przy pierwszym wydaniu skorzystaj z materiałów w artefakcie i sprawdź stan w panelu. Publikacja produkcyjna i wysyłanie do recenzji należą do właściciela.

## Cennik i testy

Jeden produkt `multiparcels_pro` obejmuje oba plany. Oferty `trial-monthly` i `trial-annual` dają kwalifikującym się osobom **jeden wspólny okres próbny 14 dni**. Google Play sprawdza, czy klient miał już tę subskrypcję. Automatyzacja konfiguruje region PL oraz wspólne kryterium `thisSubscription`.

| Plan | Do 31.01.2027 włącznie | Nowe subskrypcje od 01.02.2027 |
| --- | --- | --- |
| `monthly` · P1M | 5,99 zł | 9,99 zł |
| `annual` · P1Y | 29,99 zł | 59,99 zł |

Harmonogram podejmuje pierwszą próbę o 00.06 czasu polskiego 1 lutego. GitHub może opóźnić wykonanie, a Google potrzebuje czasu na propagację. Po promocji sprawdź wynik `prices` i w razie potrzeby ponów tryb ręcznie. Skrypt nie przenosi istniejących użytkowników pomiędzy [grupami cenowymi](https://developer.android.com/google/play/billing/price-changes). Odnowienia tego samego planu bez przerwy zachowują starą cenę. Zatwierdź w Google właściwą dla firmy klasyfikację podatkową i prawa odstąpienia w EOG. Workflow nie składa tych deklaracji.

W testach sprawdź nowe konto, oba plany, dostępność okresu próbnego tylko raz, anulowanie, zakup oczekujący, ponowne uruchomienie i wygaśnięcie Pro. Sprawdź też odmowę uprawnień oraz zachowanie danych po wygaśnięciu. Okresy płatności w testach licencyjnych są przyspieszone.

## Tłumaczenia i galerie

Domyślnym językiem karty jest **polski (`pl-PL`)**. Przed aktualizacją karty workflow sprawdza to ustawienie w Play Console. Wszystkie 23 języki aplikacji są dostępne w [wykazie języków Google Play](https://support.google.com/googleplay/android-developer/answer/9844778). Nazwy plików używają oznaczeń Play, które w części języków zawierają kod regionu.

| Materiał | Języki Google Play |
| --- | --- |
| Teksty i własne galerie | `pl-PL`, `en-US` |
| Teksty z domyślnymi grafikami | `bg`, `cs-CZ`, `da-DK`, `de-DE`, `el-GR`, `es-ES`, `et`, `fi-FI`, `fr-FR`, `hr`, `hu-HU`, `it-IT`, `lt`, `lv`, `nl-NL`, `pt-PT`, `ro`, `sk`, `sl`, `sv-SE`, `uk` |

W każdej wersji językowej są tytuł, krótki i pełny opis, informacje o wydaniu oraz opis i korzyści Pro. Tłumaczenia dotyczą śledzenia paczek w Polsce. Przed premierą warto zlecić ich korektę rodzimym użytkownikom języków. Testy sprawdzają komplet materiałów, ograniczenia długości i zgodność języków z aplikacją.

Play pokazuje polskie grafiki domyślne tam, gdzie brakuje lokalnych zrzutów. Dla angielskiego wysyłamy osobne galerie. Skrypt zachowuje wszystkie grafiki dodane ręcznie w pozostałych 21 językach.

## Materiały i kontrole lokalne

- [listings](listings/) zawiera krótkie opisy i tytuły w plikach JSON oraz pełne opisy w plikach TXT. Developer API nie przyjmuje pola tekstu alternatywnego dla zrzutów. Ustaw je w konsoli na podstawie `alt` w plikach JSON PL/EN.
- [Strony WWW](../website/android/) obejmują warunki, prywatność i pomoc w obu językach. Po zmianie sprawdź wdrożenie odpowiedniej rewizji strony w GitOps.
- Artefakt `android-screenshots` zawiera 24 zrzuty z testów interfejsu w trybie demonstracyjnym, ikonę PNG 512 × 512 i grafikę PNG 1024 × 500 z oryginalną trasą i znakiem aplikacji. Zrzuty zachowują rzeczywisty układ i rozdzielczość. Każdy folder `{pl-PL,en-US}/{phone,tablet7,tablet10}` zawiera widoki listy, szczegółów, kont i ustawień.

Do kontroli wystarczą Python 3.10+ i ImageMagick. Uruchom polecenia z katalogu głównego repozytorium.

```bash
python3 -m unittest discover -s store/google
python3 store/google/play.py check
bash store/google/materials.sh build/raw build/android-screenshots
python3 store/google/play.py check --assets build/android-screenshots --bundle-dir build/release
```

Dokumentacja Google obejmuje [nadawanie dostępu](https://support.google.com/googleplay/android-developer/answer/9844686), [zrzuty i grafiki](https://support.google.com/googleplay/android-developer/answer/9866151) oraz [wersje robocze i ścieżki](https://developers.google.com/android-publisher/tracks).
