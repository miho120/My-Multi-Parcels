# Google Play Console • dane aplikacji

To propozycje odpowiedzi dla **Multi Parcels na Androida** z pakietem `pl.homelabs.multiparcels`. Właściciel potwierdza w panelu informacje o przedsiębiorcy, umowy oraz deklaracje wymagające oceny działania aplikacji. Wysyłka do produkcji pozostaje wyłączona w CI.

## Karta aplikacji i kontakt

| Pole | Proponowana wartość |
| --- | --- |
| Nazwa | Multi Parcels – śledź paczki |
| Kategoria | Shopping / Zakupy |
| Rodzaj | Aplikacja bezpłatna z opcjonalną subskrypcją |
| Rynek startowy | Polska |
| Reklamy | Brak |
| Kontakt dla użytkowników | hello@home-labs.pl |
| Pomoc | https://multiparcels.home-labs.pl/android/support.html |
| Polityka prywatności | https://multiparcels.home-labs.pl/android/privacy.html |
| Warunki korzystania | https://multiparcels.home-labs.pl/android/terms.html |
| Twórca | Home Labs. Porównaj z pełną nazwą i adresem zweryfikowanym w profilu Google. |

Tytuły, opisy, grafikę nagłówkową, ikonę, zrzuty, kontakt i stronę pomocy wprowadza tryb `listing`. Kategorię, adres polityki, teksty alternatywne i większość deklaracji wprowadza się w konsoli. Wyjątkiem jest [Bezpieczeństwo danych](#data-safety). Przed złożeniem deklaracji otwórz trzy strony WWW w oknie prywatnym. Adres polityki powinien być dostępny bez konta i bez ograniczeń regionalnych.

## App access

W **Policy and programs → App content → App access** wskaż, że część funkcji wymaga dostępu. Przygotowany tekst do pola instrukcji po angielsku opisuje tryb przykładowy.

> Select “Try sample parcels” on the first screen, or open Settings → About → Demo mode. Demo mode unlocks Pro offline with sample parcels, tracking history and linked accounts. No phone number, SMS or purchase is required. Exit demo mode to test the normal flow. You can skip the tutorial and add an incoming or outgoing tracking number from Parcels. Real carrier sign-in uses an existing third-party account. Location reminders require notification and background location permission.

Jeśli Google poprosi o dostęp do funkcji wymagających logowania, podaj w prywatnym panelu dane dedykowanego konta testowego lub uzgodnioną z przewoźnikiem ścieżkę recenzji. Demonstracja nie loguje do zewnętrznych usług. Nie wpisuj prywatnego telefonu, jednorazowego SMS-a ani hasła do repozytorium.

### Android Auto

> On the phone, select Settings → About → Demo mode. Turn on Settings → Parcel list → Android Auto and leave App lock off. Connect to Android Auto and open Multi Parcels on the car display. Select the DEMO point in Warsaw. Directions launches navigation. While parked, select the pickup action, confirm opening the compartment, then confirm closure. Demo mode simulates both actions without GPS, a carrier account or a real locker.

## Cel korzystania z lokalizacji w tle

Uprawnienie `ACCESS_BACKGROUND_LOCATION` służy wyłącznie do przypomnień o odbiorze. Zgodnie z [wymaganiami Google](https://support.google.com/googleplay/android-developer/answer/9799150) opisz jeden konkretny przypadek i dołącz link do nagrania z Androida.

**Main purpose**

> Multi Parcels helps users collect parcels on time. It shows incoming and outgoing shipments, pickup locations, pickup deadlines and reminders for parcels awaiting collection in Poland.

**Background location feature**

> A user can opt in to a reminder when they approach a pickup point or a saved place while a parcel is waiting. Android geofencing detects entry and triggers a local notification while the app is closed or not in use. A foreground-only check would miss the moment the user passes the pickup point. Users can turn off reminders or revoke location permission. Location is not used for advertising.

**Instructions for review**

> Use Settings → Location reminders. Allow notifications and tap Allow location to read the disclosure before granting precise location. Tap Allow all the time and grant background location in Android settings. Return to the app and turn on Near a pickup point. A notification appears when you enter the area of a waiting parcel with a known pickup location. The video uses an imported test parcel and an Android test device.

Decyzja o uznaniu tej funkcji za uzasadnienie dostępu w tle należy do Google. Przy odmowie trzeba dostosować wydanie i deklarację do uwag recenzenta.

### Nagranie dla recenzenta

Użyj czystego urządzenia testowego bez prywatnych danych i powiadomień. Potrzebne są Android SDK Platform Tools z `adb`, Python 3 i `ffmpeg` na komputerze. Na emulatorze wybierz obraz z usługami Google Play. Możesz wskazać konkretne urządzenie przez `ANDROID_SERIAL`. Skrypt zapisuje materiały lokalnie w `build/location-video`. Do kolejnego ujęcia wybierz nowy folder w `OUT_DIR`.

1. Uruchom aplikację, pomiń samouczek i pozostań w zwykłym trybie. Włącz powiadomienia i systemowe usługi lokalizacyjne. Nie włączaj blokady aplikacji na tym urządzeniu testowym, bo Android chroni wtedy obraz. Pozostaw pierwszą prośbę o dostęp do lokalizacji do nagrania.
2. Uruchom `bash store/google/location-video.sh sample` i potwierdź import w aplikacji. Skrypt tworzy przesyłkę testową z punktem w Warszawie, bez danych osobowych i kodu odbioru. Na emulatorze wywołaj `bash store/google/location-video.sh outside`, żeby zacząć poza punktem. Na urządzeniu fizycznym dodaj zamiast tego własny testowy obszar w publicznym miejscu poza bieżącym położeniem.
3. Na ekranie Ustawień rozpocznij `bash store/google/location-video.sh consent`. Pokaż przejście do **Przypomnienia o miejscu**, komunikat wyjaśniający, okno systemowe, zgodę na dokładną lokalizację, a potem **Zezwól zawsze** i zgodę w ustawieniach Androida. Wróć do aplikacji, włącz **Przy punkcie odbioru** lub **W zapisanych miejscach** i przejdź do ekranu głównego telefonu. Pierwsze ujęcie trwa 21 sekund.
4. Zostaw aplikację w tle. Dla emulatora wywołaj `bash store/google/location-video.sh enter`. Na urządzeniu fizycznym wejdź do zapisanego obszaru. Reakcja systemu może potrwać kilka minut. Poczekaj na prawdziwe powiadomienie.
5. Uruchom `bash store/google/location-video.sh notification`. W ciągu 8 sekund pokaż powiadomienie na pasku i otwórz powiązaną paczkę. Potem uruchom `bash store/google/location-video.sh join`. Sprawdź `location-reminder.mp4`, w tym czy komunikaty są czytelne i nie widać danych prywatnych. Przy dłuższym przebiegu użyj wbudowanego rejestratora Androida. Google zaleca około 30 sekund.
6. Umieść sprawdzony materiał na Dysku Google z dostępem dla osób z linkiem lub jako film niepubliczny na YouTube. Wklej link do pola w Play Console i sprawdź odtwarzanie bez logowania.

Nagranie dotyczy deklaracji dostępu w tle. Galerie sklepu pozostają osobnym zestawem zrzutów.

## Data safety

Gotowy [szkic Data safety do importu](data-safety-draft.csv) powstał na podstawie angielskiego szablonu Google. Zawiera propozycję odpowiedzi do sprawdzenia przez właściciela. Niektóre pola wymagają Twojej decyzji. Do aktualizacji użyj pustego eksportu w języku angielskim z **App content → Data safety → Export to CSV**. Przykład z pomocy Google może pomijać wymagane pola dotyczące tworzenia kont i usuwania danych. Skrypt sprawdza zestaw identyfikatorów pytań i odpowiedzi. Jeśli Google go zmieni, przejrzyj nowe pola przed aktualizacją testów i sumy kontrolnej schematu. Wygeneruj aktualny plik poniższym poleceniem.

```bash
python3 store/google/data_safety.py ~/Downloads/data-safety.csv ~/Downloads/multiparcels-draft.csv
```

Skrypt tworzy lokalny plik według [identyfikatorów Google](https://support.google.com/googleplay/android-developer/answer/10787469?hl=pl). Przejrzyj go dla wszystkich aktywnych wersji i używanych bibliotek. Wybierz jedną metodę zapisu.

- **Konsola Play**. Otwórz **Bezpieczeństwo danych**, wybierz import z pliku CSV, sprawdź podgląd i uzupełnij pozostałe pytania.
- **GitHub Actions**. Konto usługi w zakresie Multi Parcels potrzebuje odczytu aplikacji i uprawnienia [Zarządzanie deklaracjami dotyczącymi zasad](https://support.google.com/googleplay/android-developer/answer/9844686?hl=pl). Po sprawdzeniu pliku z gałęzi `main` oblicz jego sumę poleceniem `shasum -a 256 store/google/data-safety-draft.csv`. W **Google Play · testy i karta aplikacji** wybierz `safety` i wklej 64 znaki skrótu w `safety_sha256`. Pozostaw puste `run_id` i wyłączone `allow_review`. Ręczne wywołanie [applications.dataSafety](https://developers.google.com/android-publisher/api-ref/rest/v3/applications/dataSafety) zastępuje odpowiedzi bezpośrednio. Google nie udostępnia tu podglądu, odczytu ani cofnięcia. Zwykła kompilacja, harmonogram i publikacja testowa nie zapisują tej deklaracji.

**Po zapisie** sprawdź w panelu podsumowanie [pytań o konta](https://support.google.com/googleplay/android-developer/answer/13327111?hl=pl). CSV uwzględnia tworzenie kont, logowanie zewnętrzne oraz usuwanie danych. Multi Parcels nie tworzy własnego konta aplikacji. Można połączyć istniejące konta przewoźników. Dla usuwania danych pomocy użyj [instrukcji usuwania](https://multiparcels.home-labs.pl/android/privacy.html#usuwanie). Potwierdzenie API dotyczy tylko pól CSV. Program nie nadpisuje istniejącej deklaracji. Przed potwierdzeniem porównaj ją z ostatecznym AAB, zachowaniem usług przewoźników i deklaracjami użytych SDK.

| Obszar | Co trzeba uwzględnić |
| --- | --- |
| Dane kont i przesyłek | Numer telefonu, e-mail, identyfikator konta, numer przesyłki i losowy identyfikator sesji lub urządzenia mogą trafiać do wybranych przewoźników i usług zakupowych. Dostęp jest opcjonalny. Aplikacja nie czyta dziennika SMS. |
| Adresy i dokładna lokalizacja | Obszary przypomnień obsługują usługi Google Play. Systemowa usługa geokodowania może otrzymywać fragmenty adresu podczas pisania oraz współrzędne pinezki. CSV uwzględnia wyszukiwanie i synchronizowane preferencje widoku w kategorii aktywności. Potwierdzenie otwarcia skrytki może przekazać bieżącą pozycję przewoźnikowi. Nawigacja wysyła cel do aplikacji wskazanej przez użytkownika. |
| Mapa trasy | Domyślnie włączona mapa w szczegółach przesyłki pokazuje trasę lub pojedynczy znany punkt bez dostępu do lokalizacji telefonu. Przy otwieraniu szczegółów z włączoną mapą systemowa usługa geokodowania może otrzymać nazwę miejscowości i kraju z danych przesyłki. Aplikacja zapisuje wynik na urządzeniu. Mapę można wyłączyć w sekcji Ustawienia → Lista paczek → Mapa trasy. Po wybraniu Map Google użytkownik przekazuje Google współrzędne punktów trasy. |
| Mapy miejsc i tras | Po udzieleniu zgody na dokładną lokalizację mapa wyboru miejsca może otworzyć się w bieżącym położeniu. Obie mapy pobierają przez HTTPS tylko widoczne fragmenty i zapisują je w prywatnej pamięci podręcznej. [OpenStreetMap Foundation](https://osmfoundation.org/wiki/Privacy_Policy) otrzymuje adres IP, nazwę i wersję aplikacji oraz numery fragmentów określające oglądany obszar. Mogą one wskazywać konkretny budynek. Usługa nie otrzymuje numeru przesyłki. Tryb demonstracyjny działa offline. Przy ocenie udostępniania lokalizacji uwzględnij oba widoki mapy. |
| Zakupy i oceny | Google Play obsługuje płatność, informację o zakupie i ewentualne opinie. Home Labs nie otrzymuje numeru karty. Sprawdź [informacje o ocenach](https://developer.android.com/guide/playcore/in-app-review#data-safety). |
| Diagnostyka | Biblioteka Google Play Billing 8.3.0 przesyła do Google diagnostykę przy sprawdzaniu dostępu do Pro, również bez zakupu. Ujęto ją jako wymaganą do analizy działania. Android vitals to oddzielne raporty systemu. Sprawdź [dane usług Google Play](https://developers.google.com/android/guides/play-data-disclosure) i raporty o awariach. Aplikacja nie zawiera zewnętrznych narzędzi reklamowych. |
| Przekazywanie użytkownikom | Udostępnienie paczki, eksport i wiadomość do pomocy są inicjowane przez użytkownika. Oceń wyłączenia dla świadomego udostępnienia, niezależnych usług i przetwarzania wyłącznie na urządzeniu. |
| Synchronizacja dokumentu | Opcjonalna synchronizacja korzysta z Android Storage Access Framework. Użytkownik wybiera jeden plik lokalny lub w chmurze i wyraża zgodę. Podczas otwierania aplikacji, okresowego odświeżania i po wybraniu „Synchronizuj teraz” aplikacja scala konfiguracje. Dokument może zawierać imiona i aliasy, numery telefonów, loginy, identyfikatory kont, numery przesyłek, nazwy wpisane przez użytkownika, numer nadawcy i preferencje. Zmiana nazwy, ukrycie lub własne ustawienie powiadomień zapisuje również identyfikator paczki pobranej automatycznie. Ten identyfikator zawiera numer przesyłki. Sprawdź kategorie Name, Other user-generated content oraz Files and docs w odniesieniu do faktycznego użycia. |
| Szyfrowanie | Klucz szyfrowania lokalnej pamięci aplikacji jest w Android Keystore. Plik synchronizacji to otwarty JSON bez sesji, haseł, kluczy API, kodów odbioru i zapisanych miejsc. Połączenia z przewoźnikami korzystają z HTTPS. Również biblioteka płatności przesyła diagnostykę przez HTTPS. [Google szyfruje transmisję](https://policies.google.com/privacy?hl=pl). Użytkownik sam wskazuje usługę do przechowywania dokumentu. Bezpieczeństwo kopii w tej usłudze zależy od dostawcy. |
| Usuwanie | Aplikacja nie tworzy własnego konta Home Labs. Wyczyszczenie pamięci Androida usuwa dane lokalne aplikacji. Odłącz dokument synchronizacji na każdym urządzeniu i usuń go u wybranego dostawcy. Zapytania o usunięcie korespondencji kieruj do hello@home-labs.pl. Kontami zewnętrznymi zarządzają ich operatorzy. |

Pozostałe pola obejmują odpowiedzi o grupie docelowej, kwestionariusz klasyfikacji IARC, zobowiązania konsumenckie i prawa do materiałów. Aplikacja służy do obsługi przesyłek, bez funkcji finansowych, zdrowotnych, reklam i usług rządowych. Przed zatwierdzeniem sprawdź aktualną treść formularzy, zgodę na korzystanie z usług przewoźników i zakres deklaracji wymaganych dla konta w EOG.
