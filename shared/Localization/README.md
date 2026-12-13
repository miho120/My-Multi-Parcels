# Tłumaczenia interfejsu

Polski jest językiem źródłowym: **kluczem tłumaczenia jest polski tekst** z kodu (`L("…")`).
Każdy język ma jeden plik `shared/Localization/<kod>.json` z trzema sekcjami:

- `strings` – polski tekst → tłumaczenie; do tego pięć wzorców (`date.short`, `date.short.year`, `date.full`,
  `date.day.time`, `distance.km.decimal`),
- `plurals` – odmiana przez liczby (`one`, `few`, `many`, `other`… zależnie od języka),
- `system` – teksty, które pokazuje sam system: opisy zgód (lokalizacja, Face ID), nazwa i opis akcji Skrótów.

Z plików JSON narzędzie generuje tabele Swift i katalogi `.xcstrings`. Uruchom polecenia z katalogu głównego repozytorium.

```sh
python3 tools/l10n.py check      # kompletność i zgodność wstawek we wszystkich językach (używane w CI)
python3 tools/l10n.py generate   # zapisuje pliki wygenerowane
python3 tools/l10n.py missing de # czego brakuje w danym języku
python3 android/i18n/translate.py --check   # wspólne teksty i uzupełnienia w interfejsie Androida
python3 tools/l10n_work.py export && python3 tools/l10n_work.py merge de   # praca porcjami, patrz niżej
```

Języki: pl, en, uk, cs, sk, de, fr, es, it, pt (pt-PT), nl, sv, da, fi, el, hu, ro, bg, hr, sl, lt, lv, et.

## Praca porcjami

`python3 tools/l10n_work.py export` zapisuje teksty do `shared/Localization/_work/source/01.json … NN.json`
(po ok. 120 tekstów, w kolejności ekranów) oraz `source/extra.json`. Tłumacz tworzy
`shared/Localization/_work/<kod>/01.json …` (słownik `identyfikator → tłumaczenie`) i `<kod>/extra.json`
(`patterns`, `plurals`, `system`), a `merge <kod>` składa z nich `shared/Localization/<kod>.json` i sprawdza wynik.
Katalog `_work` jest roboczy (pominięty w git).

Gdy w kodzie przybędzie kilka tekstów, nie trzeba tłumaczyć wszystkiego od nowa: `l10n_work.py missing` spisuje
braki do `_work/missing.json`, tłumacz zapisuje `_work/<kod>/patch.json` (słownik `polski tekst → tłumaczenie`),
a `l10n_work.py patch <kod>` dopisuje je do pliku języka i sprawdza wynik.

## Zasady

Ton: krótko, zwyczajnie, do jednej osoby — tak, jak pisze dobra natywna aplikacja w danym języku
(forma zwracania się jak w iOS w tym języku: niemiecki „du”, francuski „vous”, hiszpański „tú”, włoski „tu”,
niderlandzki „je” itd.). Bez urzędowego stylu i bez kalek z polskiego. Długość zbliżona do źródła —
przyciski, zakładki i etykiety muszą się mieścić w jednej linii na telefonie.

Technicznie:

1. **Wstawki** `%@` muszą zostać, w tej samej liczbie. Gdy szyk zdania wymaga innej kolejności, wszystkie wstawki
   w tym tekście zapisz z numerami: `%1$@`, `%2$@`.
2. **Bez pauzy „—”.** Zamiast niej zwykły łącznik ze spacjami (` - `), dwukropek, przecinek albo dwa zdania.
   Półpauza „–” tylko tam, gdzie ma ją źródło (zakresy godzin).
3. Wielokropek to jeden znak `…`. Końcowy dwukropek, wielokropek i kropka — jak w źródle.
4. Wielkość pierwszej litery jak w źródle (małą literą zaczynają się fragmenty wstawiane w środek zdania,
   np. „dziś”, „wymaga logowania”). Bez Title Case — zwykły zapis zdaniowy.
5. Cudzysłowy właściwe dla języka (pl „…”, en “…”, de „…“, fr « … » itd.). `\n` zostaje.
6. Nie tłumaczymy nazw własnych: Multi Parcels, InPost, Paczkomat, DPD, DHL, GLS, UPS, FedEx, Pocztex,
   Poczta Polska, ORLEN Paczka, Allegro, Allegro One, myGLS, Face ID, Touch ID, Optic ID, iCloud, CarPlay, AirDrop,
   TestFlight, App Store, Xcode, WhatsApp, SMS, API, QR.
7. Nazwy aplikacji i funkcji Apple — tak, jak nazywa je iOS w danym języku: Ustawienia (Settings, Einstellungen,
   Réglages…), Skróty (Shortcuts, Kurzbefehle, Raccourcis…), Mapy (Maps, Karten, Plans…), ekran blokady,
   ekran początkowy, pęk kluczy (Keychain, Schlüsselbund, Trousseau…), „Dokładna lokalizacja” (Precise Location…),
   zgoda „Zawsze” na lokalizację (Always, Immer, Toujours…).
8. Skróty z liczbami zostają krótkie: „%@ godz.” → `%@ h`, „%@ min”, dni tygodnia i miesiące w formach skróconych
   używanych w danym języku. Klucze „stycznia…grudnia” to nazwa miesiąca **w dacie** („12 grudnia” → „12 December”,
   „12. Dezember”) — w językach bez odmiany po prostu nazwa miesiąca; małą/wielką literą zgodnie z językiem.
9. Wzorce dat: `date.short` = dzień tygodnia skrótem (1), dzień miesiąca (2), miesiąc skrótem (3);
   `date.short.year` dodaje rok (4); `date.full` = pełny dzień tygodnia (1), dzień (2), miesiąc w dacie (3), rok (4);
   `date.day.time` = dzień albo data (1) i godzina (2); `distance.km.decimal` = kilometry (1) i dziesiąte części (2)
   z separatorem dziesiętnym języka. Kolejność i interpunkcja — jak w danym języku.
10. Odmiany przez liczby: `%@` to liczba; każda forma wymagana w języku musi być wypełniona.

## Słowniczek

| polski | znaczenie w aplikacji | angielski (wzór) |
| --- | --- | --- |
| paczka, przesyłka | paczka śledzona w aplikacji | parcel (nie „package”) |
| przewoźnik | firma kurierska | carrier |
| numer przesyłki | numer do śledzenia | tracking number |
| numer, numer telefonu | numery telefonu użytkownika, pod które przychodzą paczki | number, phone number |
| konto (przewoźnika); zakładka „Konta” | zalogowane konto u przewoźnika; zakładka z numerami i ich kontami | account; “Accounts” |
| automat (paczkowy) | maszyna ze skrytkami | parcel locker |
| skrytka | pojedyncza komora automatu | compartment |
| punkt odbioru | automat albo sklep, gdzie czeka paczka | pickup point |
| kod odbioru | kod wpisywany w automacie | pickup code |
| zdalne otwieranie / „Otwórz skrytkę” | otwarcie skrytki z telefonu | remote opening / “Open compartment” |
| Do odbioru / Gotowa do odbioru | paczka czeka w punkcie | To collect / Ready for pickup |
| W doręczeniu / Wydana do doręczenia | kurier wiezie do adresata | Out for delivery |
| W drodze / W transporcie | paczka w trasie | In transit |
| Doręczona / Odebrana | zakończona | Delivered / Collected |
| Nadana / Wysłane / Wysyłam / Odbieram | kierunek: paczki wysłane i odbierane | Sent / Sent / Sending / Receiving |
| Zwrot | odesłanie do sklepu | Return |
| Ukryj / Ukryte | paczka schowana z listy | Hide / Hidden |
| Udostępnij / Udostępniona | przekazanie paczki innej osobie | Share / Shared |
| blokada aplikacji | odblokowanie Face ID przy otwarciu | app lock |
| samouczek | wprowadzenie przy pierwszym uruchomieniu | tutorial |
| widżet | widżet ekranu początkowego | widget |
| dziennik synchronizacji | lista ostatnich połączeń z przewoźnikami | sync log |
| klucz API | własny klucz użytkownika do śledzenia | API key |
| dom | zapisane miejsce „dom” do przypomnień | home |
| pobranie | płatność przy odbiorze | cash on delivery |
| awizo | zawiadomienie o nieudanej dostawie | delivery notice |

Dane demonstracyjne (np. „Buty zimowe”, „Sklep Biegacza”, „Prywatny”, „Firma”, „Rodzina”) tłumaczymy
na naturalne odpowiedniki — trafiają na zrzuty ekranu.
