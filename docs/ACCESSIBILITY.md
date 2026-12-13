# Dostępność Multi Parcels na iPhonie i iPadzie

Aplikacja odczytuje ustawienia dostępności iOS i iPadOS. Funkcje dostępności są w wersji bezpłatnej i w Pro. Zmiana wielkości tekstu, kontrastu lub sposobu obsługi nie wymaga zakładania konta.

## Korzystanie z aplikacji

- **VoiceOver.** Wiersz paczki podaje nazwę, przewoźnika, status lub termin oraz dostępność kodu. W szczegółach kod można odsłuchać znak po znaku, także z zerem na początku. Akcje wiersza są dostępne w pokrętle. Po zablokowaniu aplikacji fokus zostaje na ekranie blokady.
- **Sterowanie głosowe.** Przyciski z samą ikoną mają nazwy. Przy filtrach i kontach aplikacja przekazuje też stan wyboru. Długie przytrzymanie wiersza nie jest jedyną drogą do jego akcji.
- **Większy tekst.** Na dużych rozmiarach Dynamic Type elementy układają się pionowo. Menu ustawień i lista paczek na iPadzie przechodzą do jednej kolumny. Kod i treść oferty Pro można przewinąć.
- **Kontrast i oznaczenia.** Systemowe ustawienie „Zwiększ kontrast” zmienia odcienie tekstu i obrysy. Symbole, nazwy, pogrubienie i położenie znacznika pomagają rozpoznać stan bez polegania na kolorze.
- **Jasność i ruch.** Na ekranie kodu przycisk ze słońcem zwiększa jasność na życzenie. Zamykanie widoku lub przejście w tło przywraca poprzednią jasność, jeśli użytkownik jej nie zmienił. „Redukuj ruch” ogranicza animacje również na mapie i podczas odbioru.
- **Przypomnienia o miejscu.** Można wyszukać adres i doprecyzować położenie pinezki przyciskami kierunków. Powiększenie zmienia się przyciskami. Mapa trasy w szczegółach ma tekstowy opis.

## Weryfikacja przed wydaniem

Przejdź każdą ścieżkę oddzielnie na iPhonie i iPadzie. Uwzględnij poziomą orientację i wąskie okno iPada. Korzystaj z danych demonstracyjnych. Zakupy wykonuj tylko w środowisku testowym Apple.

| Próba | Oczekiwany wynik |
| --- | --- |
| VoiceOver z zasłoną ekranu | Przejdź samouczek, dodaj numer i paczkę. Przejdź nagłówkami do listy, zmień filtr, otwórz szczegóły i skopiuj kod. Sprawdź kolejność fokusu, komunikaty o błędach oraz odczyt kodu z zerami. |
| Prywatność | Otwórz kod, zablokuj aplikację, wróć bez uwierzytelnienia. Ekran pod blokadą i jego akcje pozostają niedostępne dla czytnika. |
| Sterowanie głosowe | Użyj obsługiwanego języka systemu, włącz pokazywanie nazw i powtórz powyższe zadania bez dotykania ekranu. Sprawdź też zapis miejsca, zmianę planu i zamknięcie oferty. |
| Dynamic Type | Porównaj rozmiar domyślny, AX3 oraz AX5. Sprawdź też długie nazwy paczek, niemiecki i ukraiński. Wszystkie istotne informacje i przyciski pozostają osiągalne. |
| Motyw i kontrast | Przetestuj oba motywy ze zwiększonym kontrastem, pogrubionym tekstem i redukcją przezroczystości. W skali szarości rozpoznaj pilną paczkę, zaznaczenie i wybrany plan. |
| Ruch | Włącz „Redukuj ruch” podczas przeglądania. Sprawdź przejścia, pulsowanie i przelot kamery na mapie, ładowanie oraz potwierdzenie odbioru. |
| Logowanie, płatności i uprawnienia | Sprawdź przejście do formularzy przewoźników i okien systemowych oraz powrót po odmowie. Zawartość stron logowania zależy od przewoźnika. |

## Kontrole automatyczne

- `python3 tools/test_contrast.py` mierzy współczynnik WCAG dla par kolorów z `ios/Shared/Design/Tokens.swift`. Próg dla tekstu wynosi 4,5 do 1. Dla mocnych obrysów w zwiększonym kontraście wynosi 3 do 1. Osobno sprawdź tekst na obrazach, mapach i powierzchniach przezroczystych.
- Znacznik `[ios-audit]` w komunikacie commita na gałęzi `claude/**` uruchamia `performAccessibilityAudit()` dla obu symulatorów. W Actions można też uruchomić audyt pojedynczej rodziny. Raport obejmuje listę, szczegóły, konta, ustawienia, miejsca, samouczek i Pro. Wymaga znalezienia właściwego ekranu.
- `[ios-shots:list,detail,code,settings,add-filled,paywall] [ios-ax] [ios-on:iphone,ipad]` wykonuje zrzuty przy rozmiarze AX3. Plik `accessibility.txt` podaje ustawienia potwierdzone przez symulator.

Audyt XCTest nie sprawdza poprawności wymowy, zrozumiałości komunikatów ani pełnej ścieżki bez dotyku. [Kryteria Apple](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/overview-of-accessibility-nutrition-labels/) stosuje się do typowych zadań w aplikacji. [Deklaracje w sklepie](../store/apple/README.md#dostępność) potwierdzaj osobno po sprawdzeniu każdej funkcji.
