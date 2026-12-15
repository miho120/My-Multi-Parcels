# Odbiór paczek w Android Auto

1. Na postoju włącz na telefonie **Ustawienia → Lista paczek → Android Auto**. Zgoda dotyczy tego telefonu. Włączona **Blokada aplikacji** ukrywa punkty i blokuje odbiór także w trakcie sesji.
2. Połącz telefon z Android Auto i otwórz **Multi Parcels** na ekranie samochodu. Punkty są ułożone według terminów odbioru. Wybierz punkt i **Nawiguj**. Aplikacja przekazuje nawigacji współrzędne lub sam adres. Do wyświetlenia punktów nie potrzebuje lokalizacji telefonu.
3. **Po zaparkowaniu przy automacie** wybierz **Odbiór**. Przy kilku paczkach odróżnisz je po przewoźniku, kolejności i terminie odbioru, jeśli jest znany. Sprawdź punkt i wybraną paczkę przed potwierdzeniem przyciskiem **Otwórz skrytkę**.
4. Sprawdź położenie skrytki na ekranie, wyjmij paczkę, zamknij drzwiczki i potwierdź zamknięcie. Ponowne otwarcie wymaga osobnego potwierdzenia i jest dostępne, gdy pozwala na to przewoźnik.

Skrytkę otworzysz zdalnie, jeśli InPost lub DHL udostępnia tę opcję dla Twojej paczki. Telefon musi mieć włączoną dokładną lokalizację i znajdować się do 100 m od automatu. Przy otwieraniu aplikacja przekazuje przewoźnikowi pozycję i numer przesyłki. Jeśli nie można potwierdzić lokalizacji, użyj kodu odbioru z telefonu.

Na ekranie auta nie widać kodów, numerów przesyłek, nazw paczek ani danych kont. Lista korzysta z ostatniej synchronizacji telefonu. Pomija paczki ukryte, wysyłane, oznaczone jako odebrane i po terminie odbioru.

## Jak sprawdzić działanie

- **Bez prawdziwej paczki** włącz **Ustawienia → O aplikacji → Tryb demonstracyjny** i Android Auto. W zaparkowanym aucie wybierz punkt **DEMO** w Warszawie. Otwarcie i zamknięcie są symulowane bez odczytu GPS i połączeń z przewoźnikiem.
- **Testy automatyczne** obejmują `PickupPointsTest` i `CarLockerTest`. Uruchom je [zgodnie z instrukcją Androida](README.md#testy-i-wydanie). CI sprawdza też rejestrację usługi w APK i AAB.
- W [emulatorze Desktop Head Unit](https://developer.android.com/training/cars/testing/dhu) sprawdź zgodę i blokadę, oba motywy, powrót z nawigacji, adres bez współrzędnych i kilka paczek w jednym punkcie. Poleceniem `restrict all` zasymuluj jazdę i sprawdź blokadę odbioru. Przywróć postój przez `restrict none`.
- **Przy automacie** sprawdź odmowę dostępu do lokalizacji i odległość powyżej 100 m. Prawdziwe otwarcie testuj wyłącznie z własną paczką po zaparkowaniu przy właściwym automacie.

## Kompilacja i Google Play

Kompilacje debug i release domyślnie zawierają Android Auto. Aby je wyłączyć, ustaw `ANDROID_AUTO=false` w środowisku Gradle lub w zmiennych GitHub Actions i zbuduj nową wersję. Projekcja z telefonu wymaga Car App API 5 lub nowszego. Ekran samochodu wyświetla mapę i ogranicza liczbę pozycji. Pakiet nie obejmuje osobnej aplikacji Android Automotive OS.

Udostępnij podpisany AAB na [ścieżce wewnętrznej](../store/google/README.md#5-uzupełnij-kartę-i-włącz-automatyzację). [Google Play](https://developer.android.com/training/cars/distribute?hl=pl) automatycznie dodaje Android Auto po aktywacji wydania z obsługą tej funkcji na dowolnej ścieżce. Sprawdź **Ustawienia zaawansowane → Formaty** w Play Console. Android Auto zniknie stamtąd po zastąpieniu wszystkich aktywnych pakietów, które deklarują jego obsługę.

Google pomija weryfikację Android Auto w testach wewnętrznych. W testach zamkniętych wynik weryfikacji nie blokuje wydania. W testach otwartych i na produkcji wymagana jest akceptacja Google. Przed wysyłką sprawdź [wymagania dla punktów zainteresowania (POI)](https://developer.android.com/training/cars/apps/poi), [kryteria jakości](https://developer.android.com/docs/quality-guidelines/car-app-quality) i [instrukcję dla recenzenta](../store/google/DECLARATIONS.md#android-auto).
