# Kopia kont w Multi Parcels 1.1.1

W ustawieniach danych można włączyć **Szyfrowaną kopię kont**. Konfiguracja wymaga potwierdzenia tożsamości na urządzeniu. Dostępne są cztery tryby.

| Tryb | Zawartość eksportu | Odtwarzanie |
| --- | --- | --- |
| Wyłączone (domyślnie) | Jawny plik konfiguracji v1 bez sesji i kluczy API | Bez hasła. Do przewoźników trzeba zalogować się ponownie. |
| Hasło | Zaszyfrowana konfiguracja, aktywne sesje i prywatne klucze API | Własne hasło o długości co najmniej 15 znaków, w tym 5 różnych. |
| Klucz odzyskiwania | Jak wyżej | Losowy klucz o długości 64 cyfr szesnastkowych. |
| Passkey | Jak wyżej | Ten sam passkey z obsługą PRF lub osobny klucz odzyskiwania. |

Kopie systemowe są opcjonalne. Android Auto Backup i transfer między urządzeniami mogą odczytać wyłącznie plik `encrypted-accounts.v1`. iOS przechowuje zaszyfrowany dokument w osobnym wpisie iCloud KVS. Zwykła synchronizacja konfiguracji pozostaje osobną funkcją. Plik jawny może zawierać numery telefonów i przesyłek, dlatego przechowuj go w prywatnym miejscu.

## Zmiana telefonu

1. Na starym telefonie włącz wybrany tryb. Zapisz hasło lub klucz odzyskiwania poza urządzeniem, np. w menedżerze haseł. Po wybraniu passkey najpierw utwórz go w systemowym oknie. Następnie skopiuj lub wyświetl klucz odzyskiwania, zapisz go w bezpiecznym miejscu i potwierdź zapis. Dopiero „Włącz kopię” zapisuje nową kopię. Anulowanie nie zmieni poprzedniej kopii, ale utworzony już passkey może pozostać w menedżerze. Autor aplikacji nie ma dostępu do kopii ani możliwości odzyskania hasła.
2. Przed zmianą telefonu wyeksportuj także świeży plik. Użyj go przy przejściu między iOS i Androidem. Czas synchronizacji kopii systemowej zależy od systemu i ustawień konta. iCloud KVS ma ograniczoną pojemność. Ostrzeżenie o problemie z kopią oznacza, że należy skorzystać z eksportu.
3. Na nowym urządzeniu wybierz przywracanie po wykryciu kopii lub import z pliku. Pominięcie pytania niczego nie usuwa. W ustawieniach można wrócić do odtwarzania. Jeśli dostawca passkey nie obsługuje PRF lub nie ma tego samego poświadczenia, użyj zapisanego klucza odzyskiwania.
4. Sprawdź konta po odświeżeniu. Przewoźnik może unieważnić sesję lub wymagać ponownego logowania. Pozostawiamy aktywne lokalne sesje i istniejące klucze API. Włącz osobno tworzenie kolejnych kopii na nowym urządzeniu. Na iOS nowy zapis zastąpi poprzedni wpis na koncie iCloud.
5. Wyłączenie funkcji usuwa własną bieżącą kopię i lokalny klucz zapisu. Stare eksporty, starsze wersje u dostawcy systemowego i zapisane passkey wymagają osobnego usunięcia. Zmiana hasła nie zmienia dostępu do istniejących eksportów.

## Gdy menedżer zapisał passkey, ale kopia się nie włączyła

Zapisanie passkey i uzyskanie klucza do szyfrowania to dwa osobne kroki. Menedżer musi obsługiwać rozszerzenie WebAuthn PRF dla passkey używanych w innych aplikacjach. Obsługa logowania do samego sejfu nie wystarczy.

- Jeśli menedżer nie podał informacji o PRF, opcja „Zweryfikuj passkey” sprawdzi zapisany wpis. Po anulowaniu weryfikacji możesz ją ponowić w tym samym oknie bez tworzenia kolejnego wpisu.
- Gdy menedżer nie udostępnia PRF, wybierz „Użyj klucza odzyskiwania” i zachowaj klucz np. w bezpiecznej notatce. Możesz również utworzyć inny passkey w zgodnym menedżerze. Aplikacja nie przełącza trybu automatycznie.
- Tylko „Włącz kopię” zapisuje nowe ustawienia. Wpis pozostały w menedżerze po niedokończonej konfiguracji nie daje dostępu do poprzedniej kopii. Przy odtwarzaniu użyj pierwotnego passkey lub zapisanego dla tej kopii klucza odzyskiwania.

## Zapis klucza w menedżerze haseł

1. Wybierz „Klucz odzyskiwania” bezpośrednio lub po komunikacie o braku PRF. Na iOS 26.2 lub nowszym i na Androidzie wybierz „Zapisz w menedżerze haseł”. Upewnij się, że system używa właściwego menedżera i sejfu. Opcja zależy od obsługi zapisu przez dostawcę. Możesz też zachować klucz samodzielnie, np. w bezpiecznej notatce bez adresu strony.
2. Po wyrażeniu zgody przekazujesz menedżerowi klucz jako hasło. Taki wpis wystarcza do otwarcia kopii. Nazwa „Multi Parcels Backup” ma losową końcówkę niezależną od klucza. Zachowaj starsze wpisy do starszych plików. Na iOS wpis jest powiązany z domeną aplikacji `multiparcels.home-labs.pl`. Menedżer może zaproponować go też na stronie WWW. **Nigdy nie wypełniaj nim formularzy na stronach.** Multi Parcels nie wysyła klucza do witryny ani do serwera aplikacji.
3. Na iOS dotknij pola weryfikacji i wybierz nowy wpis z autouzupełniania haseł, np. z Bitwardena. Na Androidzie użyj przycisku wyboru wpisu. Aplikacja porówna cały klucz. Samo otwarcie lub zamknięcie okna systemowego nie potwierdza zapisu. Sprawdź synchronizację sejfu, potwierdź zachowanie klucza i wybierz „Włącz kopię”.
4. Przy przywracaniu na iOS wybierz hasło z autouzupełniania w polu klucza, a na Androidzie wybierz wpis z menedżera. Jeśli nie widzisz wpisu na drugiej platformie, możesz wkleić wartość z sejfu. Dopiero „Przywróć” uruchamia odszyfrowanie i import.

Ten tryb używa tego samego formatu zaszyfrowanej kopii co ręczne zachowanie klucza. Nie włącza trybu passkey. W trybie passkey zachowaj dodatkowy klucz odzyskiwania osobno. Po przejściu między trybami klucze są różne.

## Schowek i prywatność

Klucz odzyskiwania jest domyślnie zasłonięty. Po opuszczeniu aplikacji zostaje ponownie ukryty. Kopiowanie następuje wyłącznie po wybraniu „Kopiuj”. Wklej klucz do zaufanego menedżera haseł. Na iOS aplikacja ogranicza schowek do bieżącego urządzenia i ustawia wygaśnięcie po minucie. Android od wersji 10 oznacza skopiowany klucz jako poufny i aplikacja próbuje go usunąć po minucie lub po powrocie do aplikacji. Inne programy zarządzające schowkiem mogą przechować własną kopię. Na Androidzie 9 dostępne jest wyłącznie wyświetlenie klucza.

## Format i granice zaufania

- Jawny eksport jest obiektem JSON w wersji 1. Zaszyfrowany dokument jest ciągiem JSON z prefiksem `MPB1.` oraz danymi Base64. W środku znajduje się typowany dokument wersji 2. Maksymalna wielkość danych przed szyfrowaniem wynosi 4 MB. W iCloud aplikacja rezerwuje margines i ogranicza łączny rozmiar danych do 950 000 bajtów.
- AES-256-GCM używa świeżego, 12-bajtowego nonce i 16-bajtowego znacznika. Prefiks i cały nagłówek są uwierzytelniane jako AAD. Klucz pochodzi z PBKDF2-HMAC-SHA256 z 600 000 iteracji, losową 16-bajtową solą i hasłem UTF-8 w NFC lub generowanym kluczem 256-bitowym. Plik nie steruje kosztem wyprowadzenia klucza.
- Passkey dla `multiparcels.home-labs.pl` wymaga udanej operacji PRF z weryfikacją użytkownika. Wynik zabezpiecza klucz szyfrowania przez AES-GCM. Nagłówek zawiera identyfikator poświadczenia oraz zabezpieczony klucz. Aplikacja nie używa podpisu ani publicznego identyfikatora jako sekretu. Bez PRF aplikacja proponuje inną metodę i czeka na decyzję użytkownika.
- Do automatycznych aktualizacji służy wyprowadzony klucz. Na iOS chroni go lokalny Keychain z atrybutem ThisDeviceOnly, na Androidzie Android Keystore i katalog noBackupFilesDir. Odtworzenie wymaga odblokowania kopii. Błędne uwierzytelnienie kończy operację przed zastosowaniem danych.
- Skojarzenia aplikacji znajdują się w [pliku Apple](../store/website/.well-known/apple-app-site-association) i [Digital Asset Links](../store/website/.well-known/assetlinks.json). Po zmianie podpisu aplikacji trzeba uwzględnić nowe publiczne identyfikatory. Do testów Androida użyj wydania podpisanego w Google Play.

## Sprawdzenie wydania testowego

- Sprawdź eksport bez szyfrowania i brak sekretów także w zwykłej synchronizacji. Sprawdź zachowanie istniejącej kopii po anulowaniu konfiguracji lub przerwaniu uwierzytelniania.
- Dla każdego trybu sprawdź import w obu kierunkach na dwóch telefonach. W trybie passkey sprawdź osobno odtworzenie kluczem po zmianie dostawcy, odmowę PRF i anulowanie biometrii.
- Sprawdź późne pojawienie się iCloud, przywrócenie przez Android Auto Backup, pominięcie i ponowne otwarcie z ustawień. Wykonaj test z blokadą aplikacji oraz z niedostępną chmurą.
- Po uszkodzeniu dokumentu lub podaniu błędnego hasła sprawdź, że stan telefonu się nie zmienił. Po wylogowaniu sprawdź nową kopię. Stare eksporty mogą nadal zawierać poprzednią sesję.
