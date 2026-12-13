# Testowanie Multi Parcels Pro

[Konfiguracja StoreKit](../ios/Config/Pro.storekit) zawiera jedną grupę i dwa plany na tym samym poziomie.
Użytkownik może skorzystać z oferty wstępnej raz w całej grupie. O dostępności oferty decyduje StoreKit.

## Oferta na start w Polsce

| Plan | Do 31 stycznia 2027 włącznie | Dla nowych klientów od 1 lutego 2027 | Różnica |
| --- | --- | --- | --- |
| Miesięczny | 5,99 zł | 9,99 zł | 40% |
| Roczny | 29,99 zł | 59,99 zł | 50% |

Dotychczasowi subskrybenci zachowują niższą cenę przy kolejnych odnowieniach tego samego planu.
Apple decyduje o możliwości powrotu do tej ceny po przerwaniu subskrypcji. Osoby uprawnione do próby
mają nadal 14 dni bez opłat. Nie trzeba wpisywać kodu. Cena odniesienia to zaplanowana stawka dla
nowych subskrybentów. Nie traktujemy jej jako historycznej ceny sprzed premiery.

- Aktywna cena pochodzi ze StoreKit. Aplikacja porównuje ją z ceną tego samego planu w polskim
  harmonogramie. Gdy cena lub sklep są inne albo minął termin, nie pokazuje rabatu.
- Sprawdź zmianę daty na przełomie stycznia i lutego w strefie Europe/Warsaw. Po zmianie sprawdź
  również wariant z pełnymi cenami w lokalnej kopii konfiguracji StoreKit.
- W App Store Connect obie zmiany cen zawierają `preserveCurrentPrice: true`. Workflow
  **Cennik startowy Pro** domyślnie odczytuje stan. Tryb `schedule` planuje tylko brakujące wpisy
  z `ci/ios/promotion.py` dla niewysłanych produktów. Zwykła dystrybucja weryfikuje zapisany harmonogram.
- Przed zmianą daty sprawdź wpisy w Apple dla obu planów. Aktualizuj razem harmonogram,
  `ProPricing.LaunchPrice`, konfigurację testową, notatki dla recenzji, testy i zrzut Pro.

## Symulator w Xcode

1. W lokalnej kopii schematu aplikacji wybierz *Edit Scheme → Run → Options → StoreKit Configuration → Pro.storekit*.
   Jeśli pliku brakuje na liście, dodaj `ios/Config/Pro.storekit` do projektu bez przypisywania do celu aplikacji.
2. Uruchom aplikację bez trybu demo. W *Debug → StoreKit → Manage Transactions* możesz wyczyścić lokalne transakcje
   i przyspieszyć odnowienia. Zmiany w tym oknie dotyczą tylko lokalnego środowiska testowego.
3. Po testach przywróć ustawienie *None*. W TestFlight ceny i produkty pochodzą z piaskownicy App Store Connect.
   Sprawdź oba plany także tam. Pierwsze pojawienie się nowych produktów w piaskownicy może potrwać.

## Scenariusze do sprawdzenia

| Działanie | Oczekiwany wynik |
| --- | --- |
| Dodaj pierwszy numer i trzy integracje. | Bez ekranu zakupu. |
| Spróbuj dodać drugi numer lub czwartą integrację. | Pojawia się Pro. Zamknięcie arkusza pozostawia dotychczasowe dane. |
| W samouczku włącz powiadomienia i dokładną lokalizację podczas używania aplikacji. Pomiń zgodę „Zawsze”. | Możesz ukończyć samouczek. Zgoda „Zawsze” jest opcjonalna. |
| Bez subskrypcji włącz przypomnienia przy punkcie odbioru. | Funkcja pozostaje bezpłatna niezależnie od liczby zapisanych miejsc. |
| W ustawieniach przypomnień zapisz miejsce, nadaj mu nazwę i ustaw promień. Spróbuj dodać drugie. | Pierwsze miejsce można dodawać i edytować za darmo. Przy próbie dodania drugiego otwiera się Pro. |
| Z Pro dodaj kolejne miejsca z różnymi nazwami i promieniami. | Po zapisaniu ósmego miejsca przycisk dodawania znika. Po usunięciu jednego z miejsc pojawia się ponownie. |
| Doprowadź do wygaśnięcia Pro z kilkoma miejscami. Przywróć aktywną subskrypcję. | Bez Pro działa pierwsze miejsce i nadal działają przypomnienia przy punktach odbioru. Pozostałe miejsca zostają na urządzeniu i znów działają po przywróceniu Pro. |
| Otwórz Pro w ustawieniach i przełącz okres rozliczeniowy. | Zmieniają się cena całego okresu oraz kwota po 14 dniach. |
| Anuluj zakup w oknie Apple. | Dostęp pozostaje bezpłatny. Ponowienie zakupu jest możliwe. |
| Przetestuj „Poproś o zakup” (*Ask to Buy*). | Do akceptacji brak dostępu. Zatwierdzenie w menedżerze transakcji odblokowuje Pro. |
| Kup plan i uruchom aplikację ponownie. | Pro działa także po ponownym uruchomieniu. W ustawieniach można zarządzać subskrypcją. |
| Wyłącz odnowienie, a następnie doprowadź do wygaśnięcia. | Pro pozostaje aktywne do końca opłaconego okresu. Po wygaśnięciu wracają limity. |
| Po wykorzystaniu próby otwórz drugi plan na tym samym koncie Apple. | Brak obietnicy kolejnych 14 darmowych dni. |
| Zasymuluj zwrot lub cofnięcie dostępu. | Pro przestaje działać po aktualizacji uprawnień. |
| Wybierz „Przywróć zakupy” na urządzeniu bez aktywnej subskrypcji. | Aplikacja informuje o braku aktywnej subskrypcji. |
| Przywróć zakupy na drugim urządzeniu z aktywnym planem w piaskownicy. | Aplikacja rozpoznaje ten sam plan bez ponownego zakupu. |
| Zasymuluj błąd pobierania produktów. | Można ponowić próbę lub zamknąć ekran i nadal korzystać z wersji bezpłatnej. |
