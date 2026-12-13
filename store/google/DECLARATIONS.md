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

Tytuły, opisy, grafikę nagłówkową, ikonę, zrzuty, kontakt i stronę pomocy wprowadza tryb `listing`. Kategorię, adres polityki, teksty alternatywne i deklaracje wprowadza się w konsoli. Przed złożeniem deklaracji otwórz trzy strony WWW w oknie prywatnym. Adres polityki powinien być dostępny bez konta i bez ograniczeń regionalnych.

## App access

W **Policy and programs → App content → App access** wskaż, że część funkcji wymaga dostępu. Przygotowany tekst do pola instrukcji po angielsku opisuje tryb przykładowy.

> Select “Try sample parcels” on the first screen, or open Settings → About → Demo mode. No phone number, payment or SMS is needed to explore sample parcels, tracking history and linked accounts. Exit demo mode to test the normal flow. You can skip the tutorial and add an incoming or outgoing tracking number from Parcels. Real carrier sign-in uses an existing third-party account. Location reminders require notification and background location permission.

Jeśli Google poprosi o dostęp do funkcji wymagających logowania, podaj w prywatnym panelu dane dedykowanego konta testowego lub uzgodnioną z przewoźnikiem ścieżkę recenzji. Demonstracja nie loguje do zewnętrznych usług. Nie wpisuj prywatnego telefonu, jednorazowego SMS-a ani hasła do repozytorium.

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

Gotowy [szkic Data safety do importu](data-safety-draft.csv) powstał na podstawie angielskiego szablonu Google. Zawiera propozycję odpowiedzi do sprawdzenia przez właściciela. Niektóre pola wymagają Twojej decyzji. Jeżeli Google zmieni szablon, w **App content → Data safety** przy angielskim języku konsoli pobierz pusty szablon przez **Export to CSV**. Wygeneruj aktualny plik poniższym poleceniem.

```bash
python3 store/google/data_safety.py ~/Downloads/data-safety.csv ~/Downloads/multiparcels-draft.csv
```

Skrypt tworzy lokalną propozycję odpowiedzi na podstawie [identyfikatorów Google](https://support.google.com/googleplay/android-developer/answer/10787469). Wybierz **Import from CSV**, sprawdź odpowiedzi i uzupełnij nowe pola w panelu. Program nie nadpisuje istniejącej deklaracji. Przed potwierdzeniem porównaj ją z ostatecznym AAB, zachowaniem usług przewoźników i deklaracjami użytych SDK.

| Obszar | Co trzeba uwzględnić |
| --- | --- |
| Dane kont i przesyłek | Numer telefonu, e-mail, identyfikator konta, numer przesyłki i losowy identyfikator sesji lub urządzenia mogą trafiać do wybranych przewoźników i usług zakupowych. Dostęp jest opcjonalny. Aplikacja nie czyta dziennika SMS. |
| Adresy i dokładna lokalizacja | Obszary geograficzne obsługują usługi Google Play. Wyszukiwanie adresu obsługuje systemowy dostawca. Potwierdzenie otwarcia skrytki może przekazać bieżącą pozycję przewoźnikowi. Nawigacja wysyła cel do aplikacji wskazanej przez użytkownika. |
| Zakupy i oceny | Google Play obsługuje płatność, informację o zakupie i ewentualne opinie. Home Labs nie otrzymuje numeru karty. Sprawdź [informacje o ocenach](https://developer.android.com/guide/playcore/in-app-review#data-safety). |
| Diagnostyka | Raporty lokalne i statystyki Android vitals w Play Console. Sprawdź [dane usług Google Play](https://developers.google.com/android/guides/play-data-disclosure) i raporty o awariach. Aplikacja nie zawiera zewnętrznych narzędzi reklamowych. |
| Przekazywanie użytkownikom | Udostępnienie paczki, eksport i wiadomość do pomocy są inicjowane przez użytkownika. Oceń wyłączenia dla świadomego udostępnienia, niezależnych usług i przetwarzania wyłącznie na urządzeniu. |
| Synchronizacja dokumentu | Opcjonalna synchronizacja korzysta z Android Storage Access Framework. Użytkownik wybiera jeden plik lokalny lub w chmurze i wyraża zgodę. Podczas otwierania aplikacji, okresowego odświeżania i po wybraniu „Synchronizuj teraz” aplikacja scala konfiguracje. Dokument może zawierać imiona i aliasy, numery telefonów, loginy, identyfikatory kont, numery przesyłek, nazwy wpisane przez użytkownika, numer nadawcy i preferencje. Zmiana nazwy, ukrycie lub własne ustawienie powiadomień zapisuje również identyfikator paczki pobranej automatycznie. Ten identyfikator zawiera numer przesyłki. Sprawdź kategorie Name, Other user-generated content oraz Files and docs w odniesieniu do faktycznego użycia. |
| Szyfrowanie | Klucz szyfrowania lokalnej pamięci aplikacji jest w Android Keystore. Plik synchronizacji to otwarty JSON bez sesji, haseł, kluczy API, kodów odbioru i zapisanych miejsc. Połączenia z przewoźnikami korzystają z HTTPS. Sposób przesyłania dokumentu zależy od wybranego dostawcy, dlatego skrypt zostawia odpowiedź o szyfrowaniu transmisji właścicielowi. |
| Usuwanie | Aplikacja nie tworzy własnego konta Home Labs. Wyczyszczenie pamięci Androida usuwa dane lokalne aplikacji. Odłącz dokument synchronizacji na każdym urządzeniu i usuń go u wybranego dostawcy. Zapytania o usunięcie korespondencji kieruj do hello@home-labs.pl. Kontami zewnętrznymi zarządzają ich operatorzy. |

Pozostałe pola obejmują odpowiedzi o grupie docelowej, kwestionariusz klasyfikacji IARC, zobowiązania konsumenckie i prawa do materiałów. Aplikacja służy do obsługi przesyłek, bez funkcji finansowych, zdrowotnych, reklam i usług rządowych. Przed zatwierdzeniem sprawdź aktualną treść formularzy, zgodę na korzystanie z usług przewoźników i zakres deklaracji wymaganych dla konta w EOG.
