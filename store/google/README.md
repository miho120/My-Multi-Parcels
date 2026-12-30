# Multi Parcels w Google Play

Aplikacja ma stały identyfikator **`pl.homelabs.multiparcels`**. Automatyzacja obsługuje kartę sklepu w 23 językach, polskie i angielskie galerie telefonu i tabletów 7″ i 10″, abonament Pro, testy wewnętrzne i ręczną promocję do innych testów. Dostęp do produkcji pozostaje u właściciela. Klucze, hasła i JSON konta usługi nie są potrzebne w rozmowie.

## Pierwsze uruchomienie

### 1. Załóż aplikację w Play Console

1. W [Google Play Console](https://play.google.com/console) dokończ weryfikację konta dewelopera. Dla subskrypcji uzupełnij też profil płatności sprzedawcy.
2. Wybierz **All apps → Create app**, język **Polish (Poland)**, nazwę **Multi Parcels – śledź paczki**, typ **App**, pobieranie **Free**. Zaakceptuj wymagane przez Google oświadczenia po ich sprawdzeniu.
3. Na początek wybierz rynek Polska. Podczas pierwszej wysyłki włącz **Play App Signing** z kluczem aplikacji wygenerowanym przez Google. Poniżej tworzysz oddzielny klucz do przesyłania aktualizacji.

### 2. Skonfiguruj podpis w GitHub Actions

**Skąd wziąć plik `.p12`?** Przy pierwszym wydaniu tworzysz go na swoim komputerze za pomocą `keytool` z JDK. Zawiera prywatny klucz przesyłania aplikacji. Jeśli Google Play zna już Twój klucz, użyj jego kopii i porównaj odcisk SHA-256 z Play Console.

Wykonaj [instrukcję podpisu Androida krok po kroku](SIGNING.md). Obejmuje macOS, Windows i Linuksa, kopię zapasową, cztery sekrety GitHub oraz sprawdzenie podpisu. Po uzyskaniu artefaktu **android-release** przejdź do kroku 3.

### 3. Wgraj pierwszy pakiet

1. W [Actions → Android](https://github.com/miho120/My-Multi-Parcels/actions/workflows/android.yml) otwórz udany przebieg z `main` po ustawieniu sekretów. Poczekaj na testy i zrzuty. Na razie pozostaw `GOOGLE_PLAY_ENABLED` puste.
2. Z artefaktu **android-release** wypakuj podpisany plik `.aab`. W Play Console otwórz **Test and release → Testing → Internal testing → Create new release**. Wgraj ten plik i zapisz wersję roboczą. Pakietu nie trzeba publikować w produkcji.
3. Dodaj listę wewnętrznych testerów w **Internal testing → Testers**. Do zakupów testowych dopisz konta Google w **Settings → License testing**. Kopiuj link dołączenia do testu dopiero po rozpoczęciu udostępniania. Instalacja z linku Google Play zapewnia właściwą obsługę zakupów.
4. W sekcji zarabiania w Google Play otwórz **Konfiguracja zarabiania → Licencjonowanie** (**Monetize with Play → Monetization setup → Licensing**). Skopiuj publiczny klucz RSA Base64 aplikacji bez nagłówków. Wpisz go jako [zmienną Actions](https://github.com/miho120/My-Multi-Parcels/settings/variables/actions) `PLAY_LICENSE_KEY`. Na `main` działa również sekret o tej nazwie, jeżeli zmienna jest pusta. Klucz publiczny trafia do aplikacji. Nie wpisuj tu zawartości prywatnego pliku `.p12`.
5. Uruchom nowy przebieg Android z `main`. W logu kompilacji sprawdź komunikat `Google Play license key: valid RSA public key`. Potwierdza on format klucza. Sprawdź również zakup z konta testowego. Zmiana zmiennej w GitHub nie aktualizuje już wgranego AAB.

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
| `listing-text` | nie | Aktualizuje wyłącznie zmienione tytuły, krótkie i pełne opisy istniejących kart `pl-PL` i `en-US` z plików w `store/google/listings/` na `main`. Zachowuje pozostałe języki, kontakt, filmy, grafiki i wydania. Gdy teksty już się zgadzają, kończy bez zapisu. |
| `draft` | tak | Jak `listing`, dodatkowo tworzy szkic wersji w testach wewnętrznych z podpisanym AAB i opisem zmian. Rozpoznaje już wgrany AAB po SHA-256. |
| `internal` | tak | Udostępnia pakiet grupie wewnętrznej. Zachowuje kartę sklepu. |
| `tracks` | tak | Wyświetla identyfikatory ścieżek, stany wydań i numery wersji. Potwierdza zgodność aktywnego pakietu wewnętrznego z wybranym AAB, po czym usuwa sesję odczytu. |
| `promote-draft` | tak | Przygotowuje na ścieżce `target_track` szkic do ręcznego wysłania w konsoli. Zachowuje aktywne wydanie i nie wysyła zmian do weryfikacji. |
| `promote` | tak | Udostępnia ten sam pakiet na istniejącej ścieżce testowej podanej w polu `target_track`. Wymaga ręcznego uruchomienia. |
| `catalog` | nie | Tworzy i aktywuje plany oraz okresy próbne Pro dla Polski i dodaje brakujące tłumaczenia Pro. Zachowuje istniejące opisy. Ta operacja działa bezpośrednio na katalogu, niezależnie od szkicu wydania. |
| `safety` | nie | Tylko na ręczne żądanie z sumą SHA-256 sprawdzonego CSV. Zastępuje deklarację „Bezpieczeństwo danych” bez tworzenia wydania. Zobacz [procedurę i zakres uprawnień](DECLARATIONS.md#data-safety). |
| `prices` | nie | Sprawdza datę promocji i ceny. Po promocji aktualizuje ceny nowych subskrypcji. |
| `status` | tak | Porównuje zapisane dane, kolejność i sumy kontrolne grafik, podpisany AAB, wersje testowe oraz stan Pro z wybraną kompilacją i konfiguracją. Usuwa roboczą sesję odczytu bez zapisywania zmian. Rozbieżności zgłasza jako ostrzeżenie. |

Najpierw wybierz `listing` dla ręcznie wgranej wersji i `catalog` dla Pro. Uzupełnij [deklaracje aplikacji](DECLARATIONS.md). Potem ustaw poniższe [zmienne Actions](https://github.com/miho120/My-Multi-Parcels/settings/variables/actions) w repozytorium.

| Zmienna | Znaczenie wartości `true` |
| --- | --- |
| `GOOGLE_PLAY_ENABLED` | Po udanym wydaniu Androida z `main` wysyła testowy AAB i kartę do szkicu. |
| `GOOGLE_PLAY_AUTO_TEST` | Razem z poprzednią zmienną przełącza kolejne wydania na automatyczną dystrybucję wyłącznie do testerów wewnętrznych. Kartę odświeżasz osobno przez `listing`. |
| `GOOGLE_PLAY_PRICES` | Uruchamia zaplanowaną zmianę cen po zakończeniu promocji. |

Dopisek `[play-internal]` w commicie na `main` jednorazowo zleca wysyłkę podpisanego pakietu po testach tylko na ścieżkę wewnętrzną. Nie aktualizuje karty ani ustawień następnych wydań. Tryb ręczny `passkeys` sprawdza publiczny odcisk certyfikatu APK dla podanego kodu wersji w Google Play.

Dopisek `[play-check]` w tytule lub treści commita na `main` pozwala jednorazowo zbudować i sprawdzić AAB przed wysłaniem do Google. Zachowuje artefakty do późniejszego ręcznego uruchomienia i pozostawia konfigurację kolejnych wydań bez zmian.

Tryby `listing` i `draft` zarządzają całymi galeriami PL/EN i polami tekstowymi wszystkich 23 tłumaczeń. Przy zmianach wykonanych w konsoli zapisz je również w repozytorium przed uruchomieniem. Automatyczne wydania aktualizują wyłącznie ścieżkę `internal`. Karta sklepu jest wspólna dla ścieżek.

### Promocja z testów wewnętrznych

1. Wybierz `tracks` i podaj `run_id` udanego przebiegu Android z gałęzi `main`. Sprawdź identyfikator docelowej ścieżki oraz numer pakietu potwierdzonego przez SHA-256.
2. W Play Console sprawdź kraje, testerów oraz **Przegląd publikowania**. API nie pokazuje wszystkich oczekujących zmian z konsoli. Skrypt zatrzyma się przy kolidującym szkicu, wstrzymanym lub etapowym wydaniu i przy trwającej weryfikacji.
3. Użyj tego samego `run_id`. Wpisz dokładny identyfikator w `target_track`. Standardowo `alpha` oznacza testy zamknięte, a `beta` otwarte. Możesz wskazać istniejącą niestandardową ścieżkę zamkniętą dla telefonów. Pole `allow_review` pozostaw odznaczone.
4. Wybierz `promote-draft`, aby samodzielnie wysłać wydanie później w Play Console. Ponowienie tego samego szkicu zachowa jego treść. Jeśli Google wymaga automatycznej weryfikacji, zapis zostanie przerwany. Tryb `promote` służy wyłącznie do bezpośredniego udostępnienia pakietu testerom i może rozpocząć weryfikację Google.
5. Sprawdź w logu ponowny odczyt wybranej ścieżki i w Play Console stan wydania. Sam zapis wydania może poprzedzać dostępność dla testerów.

Promocja używa numeru wersji z kodu źródłowego wybranego AAB i opisów zmian z `shared/Releases/<wersja>.json`. Zachowuje listy testerów, wydanie wewnętrzne, kartę sklepu i produkty Pro. Skrypt nie tworzy ścieżek, nie wgrywa kolejnego pakietu i nie udostępnia wersji produkcyjnej.

### Błąd 400 przy zapisie karty

Google może odpowiedzieć `Changes are sent for review automatically. The query parameter changesNotSentForReview must not be set.` Oznacza to, że dla aplikacji w tym stanie [zapis przez API](https://developers.google.com/android-publisher/api-ref/rest/v3/edits/commit) wymaga dopuszczenia automatycznej weryfikacji. Pole `changesNotSentForReview` jest przeznaczone m.in. dla zmian po odrzuceniu. Domyślna próba zapisu zatrzymuje się w razie odmowy.

1. Jeżeli chcesz zachować ręczne zatwierdzenie, pozostaw `allow_review` odznaczone. Materiały z `android-screenshots` możesz wprowadzić w konsoli. Sprawdź też oczekujące zmiany w **Przeglądzie publikowania**.
2. Jeśli zgadzasz się na automatyczną weryfikację, uruchom ręcznie **Google Play · testy i karta aplikacji** na `main`. Wybierz `listing-text` dla samych tekstów PL/EN, `listing` dla całej karty lub `draft` dla karty ze szkicem testów wewnętrznych. Przy `listing-text` zostaw `run_id` puste, w pozostałych trybach podaj numer przebiegu. Zaznacz `allow_review`. Zgoda dotyczy tylko tego uruchomienia. Google może skierować zmiany karty do weryfikacji. Nowy AAB w trybie `draft` pozostaje szkicem.
3. Uruchom `status` z tym samym `run_id` i odznaczonym `allow_review`. Po `listing-text` użyj numeru udanego przebiegu Androida z `main`. Sprawdź w logu liczbę zgodnych tłumaczeń, galerii i planów Pro. Po aktualizacji samej karty aktywna wersja AAB może różnić się od wskazanej kompilacji.

Skrypt zatrzymuje się, gdy trwa już weryfikacja. Nie anuluje jej ani nie ponawia zapisu ze zmienioną zgodą. Do udostępnienia nowej wersji testerom służy osobny tryb `internal`. Produkcja pozostaje pod kontrolą właściciela.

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
