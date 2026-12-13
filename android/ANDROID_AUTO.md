# Punkty odbioru w Android Auto

Telefon przekazuje do Android Auto listę punktów, w których czekają paczki, w kolejności terminów odbioru.
Kierowca wybiera punkt na liście przy mapie, a potem **Nawiguj**. Android Auto przekazuje współrzędne
do nawigacji. Gdy przewoźnik podał tylko adres, nawigacja otrzymuje zapytanie o ten adres.
Nie trzeba udzielać dodatkowej zgody na lokalizację.

- Domyślna kompilacja telefonu i tabletu pomija rejestrację usługi i uprawnienie do szablonów mapy.
  Aby przygotować wariant testowy telefonu z projekcją, po zbudowaniu biblioteki natywnej wykonaj
  w katalogu `android` polecenie `ANDROID_AUTO=true ./gradlew :app:assembleDebug`.
- Na telefonie włącz **Ustawienia → Lista paczek → Android Auto**. Ustawienie dotyczy tylko tego
  urządzenia. Blokada aplikacji ma pierwszeństwo i ukrywa punkty również w aktywnej sesji auta.
- Aplikacja używa szablonu mapy dostarczanego przez hosta oraz limitu elementów tego hosta.
  Wymagany jest host z Car App API 5 lub nowszym. Android Automotive OS instalowany w samochodzie
  pozostaje poza zakresem tego wariantu.
- Na ekranie samochodu pomijamy kody, tytuły, numery, konta, paczki ukryte i wysyłane, nieaktywne
  profile oraz dane demonstracyjne. W aucie nie ma zakupów, logowania ani otwierania skrytek.
  Dane pochodzą z ostatniej aktualizacji aplikacji na telefonie.

## Kontrola przed dystrybucją

1. Uruchom testy `PickupPointsTest` na Androidzie. Sprawdzają filtrowanie, deduplikację, prywatność
   i format celu nawigacji. Do sprawdzenia szablonów potrzebny jest również
   [Desktop Head Unit](https://developer.android.com/training/cars/testing/dhu) z telefonem.
2. Przygotuj na telefonie paczki gotowe do odbioru pod dwoma adresami. Połącz DHU z telefonem.
   Sprawdź najpierw brak zgody, potem zgodę, tryb dzienny i nocny, powrót z nawigacji
   oraz ukrycie punktów po zmianie ustawień prywatności na zaparkowanym postoju.
3. Porównaj znaczniki z adresem w telefonie. Sprawdź cel bez współrzędnych, brak nawigacji,
   puste konto, zniknięcie punktu po odebraniu paczki i utratę połączenia z telefonem.
4. Przed włączeniem wariantu w torze testowym sprawdź
   [wymagania dla aplikacji POI](https://developer.android.com/training/cars/apps/poi),
   [kryteria jakości](https://developer.android.com/docs/quality-guidelines/car-app-quality)
   oraz [dystrybucję Android Auto](https://developer.android.com/training/cars/distribute).
   W Play Console dodaj Android Auto jako format urządzenia i przeprowadź weryfikację Google.
   Dopuszczenie tej funkcji do dystrybucji zależy od oceny Google.
