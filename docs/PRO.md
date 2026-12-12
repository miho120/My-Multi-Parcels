# Testowanie Multi Parcels Pro

[Konfiguracja StoreKit](../Config/Pro.storekit) zawiera jedną grupę i dwa plany na tym samym poziomie.
Użytkownik może skorzystać z oferty wstępnej raz w całej grupie. O dostępności oferty decyduje StoreKit.

| Identyfikator | Cena dla Polski | Oferta wstępna |
| --- | --- | --- |
| `com.miho120.MyMultiParcels.pro.monthly` | 5,99 zł miesięcznie | 14 dni bezpłatnie |
| `com.miho120.MyMultiParcels.pro.yearly` | 29,99 zł rocznie | 14 dni bezpłatnie |

## Symulator w Xcode

1. W lokalnej kopii schematu aplikacji wybierz *Edit Scheme → Run → Options → StoreKit Configuration → Pro.storekit*.
   Jeśli pliku brakuje na liście, dodaj `Config/Pro.storekit` do projektu bez przypisywania do celu aplikacji.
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
