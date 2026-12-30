# Multi Parcels • Android

Natywny interfejs w Kotlinie i Jetpack Compose działa na telefonach i tabletach od Androida 9 (API 28). Wydanie obsługuje architektury **arm64-v8a** i **x86_64**. Cel kompilacji i dystrybucji to Android 16 (API 36). Identyfikator pakietu to `pl.homelabs.multiparcels`.

| Katalog | Zawartość |
| --- | --- |
| [app](app/) | Material 3, powiadomienia i zadania Androida, konta, mapy, płatności, testy urządzeniowe |
| [native](native/README.md) | Swift SDK for Android i most JNI do wspólnych bibliotek [ParcelKit](../shared/ParcelKit/) |
| [i18n](i18n/) | Kontrola kluczy i tłumaczeń w 23 językach, wspólne teksty w [Localization](../shared/Localization/) |
| [ci/android](../ci/android/) | Scenariusze testów i zrzutów na emulatorze |
| [store/google](../store/google/README.md) | Pierwsze wydanie, uprawnienia, produkty, opisy i materiały sklepu |
| [Podpis Androida](../store/google/SIGNING.md) | Tworzenie pliku `.p12`, cztery sekrety GitHub i sprawdzenie podpisu AAB |

## Uruchomienie

Na komputerze z Linuksem x86_64 przygotuj JDK 21, narzędzia Android SDK, platformę 36 i Build Tools 35.0.0. Ustaw `JAVA_HOME` i `ANDROID_HOME`. Z katalogu głównego repozytorium wykonaj kolejno

```bash
bash android/native/build.sh test
bash android/native/build.sh
cd android
./gradlew testDebugUnitTest assembleDebug assembleDebugAndroidTest lintDebug
python3 native/verify_apk.py app/build/outputs/apk/debug/app-debug.apk
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

Skrypt weryfikuje sumy SHA-256 pobieranych narzędzi. Biblioteki umieszcza w ignorowanym przez Git katalogu `android/app/src/main/jniLibs`. Po zmianie kodu Swift uruchom go ponownie. W Android Studio otwórz katalog `android`. Przy pracy na macOS lub Windows możesz rozpakować artefakt `parcel-native` z przebiegu dla tego samego kodu do `android/app/src/main/jniLibs` z zachowaniem podkatalogów obu architektur. Dostęp do Play Console nie jest potrzebny do testowania interfejsu.

**Pierwsze uruchomienie** pozwala przejrzeć przykładowe paczki bez rejestracji, pominąć samouczek lub powiązać numer z przewoźnikiem. Dane demonstracyjne pozostają w oddzielnej pamięci. Przejdź do Ustawień, żeby zmienić język, powiadomienia, wygląd lub ustawienia prywatności. Interfejs zmienia układ wraz z szerokością okna. Od 600 dp używa bocznej nawigacji, od 840 dp pokazuje jednocześnie listę i szczegóły. Obsługuje tryb wielu okien.

## Logika i dane

- Silnik Swift obsługuje tych samych przewoźników, heurystyki numerów, historię, terminy odbioru, wysyłki, limity Pro oraz format wiadomości i plików `.mmparcel` co iOS. [Kontrakt](CONTRACT.md) opisuje operacje dostępne w Kotlinie. Sesje przeglądarki wykorzystują Android System WebView. Śledzenie z użyciem witryn działa na pierwszym planie na urządzeniach z obsługiwanymi funkcjami WebView.
- Prywatny stan aplikacji jest szyfrowany AES-GCM z kluczem chronionym przez Android Keystore. Do kopii systemowej kwalifikuje się wyłącznie [zaszyfrowany plik kont](../docs/BACKUPS.md) tworzony po włączeniu tej funkcji. Przy wyłączonej kopii eksport zawiera jawną konfigurację bez sesji. Opcjonalna [synchronizacja konfiguracji](SYNC.md) korzysta z osobnego, jawnego pliku bez sesji i kluczy API. Wybierz prywatny dokument.
- Android decyduje o czasie wykonania zadań WorkManager. Minimalny interwał okresowego zadania w tle wynosi 15 minut. Przypomnienia o miejscu wymagają powiadomień, dokładnej lokalizacji, dostępu w tle i Usług Google Play. Sprawdź również optymalizację baterii producenta. Aplikacja używa systemowej nawigacji lub wybranej aplikacji mapowej.
- Wybór miejsca podczas konfiguracji i w ustawieniach korzysta z mapy [OpenStreetMap](https://www.openstreetmap.org/copyright) oraz systemowego Geocodera. Nie wymaga klucza API. Wyszukiwarka podpowiada adresy zależnie od dostawcy na urządzeniu. Pinezka i ręczne wpisanie współrzędnych działają także bez Geocodera. Obowiązuje [polityka serwera map](https://operations.osmfoundation.org/policies/tiles/). Aplikacja pobiera wyłącznie widoczne fragmenty i korzysta z prywatnej pamięci podręcznej. W trybie demonstracyjnym można wpisać współrzędne bez połączenia z siecią.
- **Ustawienia → Lista paczek → Mapa trasy** steruje mapą w szczegółach paczki. Punkty pochodzą ze skanów przewoźnika i danych punktu odbioru. Linia ciągła łączy znane przystanki, a przerywana prowadzi od ostatniego skanu do celu. Jeden znany punkt wystarczy do wyświetlenia mapy. Nie wymaga to lokalizacji telefonu. W trybie demonstracyjnym trasa jest schematem bez połączeń sieciowych.
- Historia używa słownika statusów w języku aplikacji, także dla wcześniej zapisanych paczek. Dotknij wiersza ze strzałką, aby przeczytać oryginalny komunikat przewoźnika.
- Pro jest subskrypcją Google Play. Uprawnienie jest odtwarzane na podstawie zakupów bieżącego konta Google. Zakupy z App Store pozostają przypisane do konta Apple. Aplikacja nie ma serwera do wiązania tożsamości Google z Apple.
- Dziennik synchronizacji pomaga znaleźć problemy konkretnego konta. Po publikacji raporty awarii, zawieszeń i kondycji aplikacji są dostępne bez dodatkowego SDK w **Play Console → Android vitals**. Statystyki instalacji pochodzą z Play Console.
- [Android Auto](ANDROID_AUTO.md) jest domyślnie częścią aplikacji. Włącz **Ustawienia → Lista paczek → Android Auto**, aby zobaczyć punkty odbioru, uruchomić nawigację i na postoju otworzyć obsługiwaną skrytkę InPost lub DHL.

## Testy i wydanie

[Android w GitHub Actions](../.github/workflows/android.yml) sprawdza pakiet Swift i połączenie JNI, buduje APK do testów oraz AAB, weryfikuje wyrównanie kodu natywnego do 16 KiB, uruchamia testy instrumentacyjne i tworzy grafiki w PL i EN. Przebieg dla gałęzi roboczej nie otrzymuje klucza wydania. Na `main` automatyzacja korzysta z klucza przesyłania, gdy jest już skonfigurowany. Bez klucza tworzy artefakt `android-unsigned`. Publikacja po testach jest domyślnie wyłączona. Włącz ją zgodnie z [instrukcją Google Play](../store/google/README.md).

- `android-test` zawiera **debug/app-debug.apk** do instalacji i dodatkowy APK testów. Wersję debug instaluje się na oddzielnym urządzeniu testowym. Podpis różni się od wydania w Google Play.
- `android-release` zawiera podpisany pakiet do przesłania do Play Console.
- `android-screenshots` zawiera ikonę, grafikę nagłówkową, opisy oraz galerie telefonu i dwóch rozmiarów tabletów. Zrzuty przedstawiają prawdziwe ekrany wersji demonstracyjnej. W galerii stosujemy litery przewoźników, tak jak w materiałach iOS.

Do powtórzenia testów użyj świeżego emulatora API 35 z obrazem Google APIs. Polecenie `bash ci/android/device.sh` **czyści dane aplikacji na wskazanym urządzeniu** i zmienia ustawienia ekranu. Nie uruchamiaj go na swoim telefonie. Testy można uruchomić też przez `./gradlew connectedDebugAndroidTest` w katalogu Androida.

### Kontrola przed udostępnieniem testerom

1. Na fizycznym telefonie i tablecie sprawdź układ przy zwiększonej czcionce, TalkBack, obrót, podział ekranu oraz obsługę kodu odbioru w ciemnym motywie.
2. Z wykorzystaniem kont testowych sprawdź logowanie SMS, strony przewoźników, odnowienie sesji i zgodność statusów ze stroną przewoźnika. Testy automatyczne korzystają z lokalnych danych.
3. Sprawdź zaplanowane przypomnienie, restart telefonu, przekroczenie granicy zapisanego miejsca i odmowę zgody na lokalizację. Otwieranie skrytki sprawdź przy automacie z własną przesyłką.
4. Zainstaluj aplikację ze ścieżki wewnętrznej Google Play. Zweryfikuj zakup, odnowienie, anulowanie, przywracanie subskrypcji i ofertę dla konta, które wykorzystało już okres próbny.
5. Uzupełnij [deklaracje](../store/google/DECLARATIONS.md) i sprawdź raport przedpremierowy Play Console.
