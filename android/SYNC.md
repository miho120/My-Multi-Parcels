# Synchronizacja konfiguracji między urządzeniami z Androidem

Synchronizacja jest opcjonalna. Telefon i tablet mogą korzystać z jednego prywatnego pliku u dostawcy dokumentów Androida, np. na Dysku Google. Multi Parcels nie wymaga dodatkowego konta. Dostawca może poprosić o zalogowanie w swojej aplikacji.

## Pierwsze połączenie

1. Na pierwszym urządzeniu otwórz **Ustawienia → Dane → Synchronizacja konfiguracji** i wybierz **Utwórz plik synchronizacji**.
2. W systemowym oknie zapisu wybierz prywatny folder widoczny na obu urządzeniach. Folder „Pobrane” zwykle jest lokalny.
3. Sprawdź nazwę pliku i zakres danych, następnie wybierz **Włącz i synchronizuj**. Poczekaj na datę ostatniej synchronizacji i wysłanie pliku przez dostawcę.
4. Na drugim urządzeniu w tej samej sekcji wybierz **Połącz z istniejącym plikiem**. Wskaż dokładnie ten sam plik i potwierdź zgodę. W razie potrzeby zaloguj się do przewoźników na drugim urządzeniu.

Zwykły eksport JSON z iOS lub Androida można wczytać przez **Importuj konfigurację**. Do automatycznej synchronizacji użyj pliku utworzonego przez **Utwórz plik synchronizacji**. iOS korzysta ze swojej synchronizacji przez iCloud.

## Prywatność i odłączenie

**Plik zawiera dane osobowe w postaci czytelnej dla osób, które mają do niego dostęp.** Wybierz zaufanego dostawcę i nie udostępniaj pliku innym. Aplikacja prosi o stałe prawo odczytu i zapisu jednego wskazanego dokumentu przez Android Storage Access Framework. Przed potwierdzeniem aplikacja może odczytać nazwę dokumentu. Jeśli anulujesz po utworzeniu pliku, u dostawcy może zostać pusty dokument.

- Konfiguracja obejmuje numery telefonów i ich etykiety, identyfikatory kont przewoźników, numery przesyłek dodanych ręcznie lub z udostępnienia, ustawienia listy, nazwy przesyłek i preferencje aplikacji. Identyfikator przesyłki ze zmianą nazwy, ukrycia lub powiadomień także zawiera numer przesyłki. Przy udostępnieniu może być zapisany numer osoby, która przekazała paczkę.
- Hasła, sesje, klucze API, kody odbioru, zapisane miejsca i historia doręczeń pozostają poza plikiem. Nie wpisuj poufnych informacji do własnych nazw.
- Aplikacja przechowuje odwołanie do dokumentu w prywatnych preferencjach na urządzeniu. Zadanie WorkManager nie zawiera adresu pliku ani jego danych. Tryb demonstracyjny pomija synchronizację.
- **Odłącz plik** zatrzymuje synchronizację na danym urządzeniu i zwalnia uprawnienie do pliku. **Usuń wszystkie dane** także odłącza plik. Żeby usunąć kopię z chmury, odłącz pozostałe urządzenia, a następnie usuń plik oraz ewentualne wersje i kopie z kosza u dostawcy.

## Scalanie i rozwiązywanie problemów

Multi Parcels zleca synchronizację po odświeżeniu przy otwieraniu aplikacji, w trakcie kolejnych odświeżeń, również w tle, oraz po wybraniu **Synchronizuj teraz**. O harmonogramie pracy w tle decyduje Android. Wyświetlana data potwierdza odczyt lub zapis u dostawcy na tym urządzeniu. Wysyłka zmian z lokalnego bufora dostawcy do chmury może potrwać dłużej.

- Nowsza zmiana danego profilu, konta, przesyłki lub jej nazwy wygrywa. Preferencje listy i ustawienia aplikacji są scalane osobno jako dwie grupy. Znaczniki usunięć są przechowywane przez 90 dni. Warto włączyć automatyczne ustawianie czasu na obu urządzeniach.
- Dostawca musi obsługiwać trwały dostęp do dokumentu, odczyt i zapis z zastąpieniem treści. Aplikacja sprawdza format, sumę SHA-256 i limit 4 MB, ponownie odczytuje plik przed zapisem i weryfikuje zapisane dane. Uszkodzony, obcy lub pusty istniejący plik powoduje błąd. Suma kontrolna wykrywa przypadkowe uszkodzenia. Każdy z prawem zapisu może zmodyfikować treść i przeliczyć sumę.
- Android nie gwarantuje atomowej aktualizacji dokumentu na wielu urządzeniach. Jednoczesny zapis, przerwana transmisja lub konflikt wersji po pracy offline mogą wymagać odzyskania pliku. Przed dużymi zmianami warto użyć ręcznego eksportu. Gdy pojawi się błąd, sprawdź połączenie i uprawnienia, odczekaj na zakończenie przesyłania i wybierz **Synchronizuj teraz**. W razie uszkodzenia przywróć wersję pliku u dostawcy albo odłącz plik i utwórz nowy na urządzeniu z aktualną konfiguracją.
