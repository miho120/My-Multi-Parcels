# Jak sprawdzić działanie Multi Parcels

Panel Apple jest dostępny w ramach konta wydawcy. Aplikacja nie wymaga klucza do zewnętrznej analityki, własnego serwera ani dodatkowych zgód śledzenia.

## Po wydaniu

| Miejsce | Co sprawdzić |
| --- | --- |
| [App Store Connect](https://appstoreconnect.apple.com/) → Analytics → Multi Parcels | Aktywne urządzenia, sesje i awarie w podziale na wersję aplikacji. Porównuj awarie na 1000 sesji w podobnych okresach po wydaniu. |
| App Store Connect → Sales and Trends → Subscriptions | Rozpoczęte okresy próbne, przejścia na plan płatny, odnowienia i rezygnacje dla obu produktów Pro. |
| App Store Connect → Apps → Multi Parcels → TestFlight | Awarie i zgłoszenia testerów dla konkretnego numeru kompilacji. |
| Xcode → Window → Organizer → Crashes, Hangs i Metrics | Najczęstsze przyczyny awarii i zawieszeń, stosy wywołań, czas uruchamiania i pamięć. Porównaj wersje aplikacji i modele urządzeń. |

Dane użycia z App Store zależą od zgód użytkowników, progów prywatności i czasu przetwarzania przez Apple. Pusty raport nie wyklucza awarii. Apple nie zna także wyniku synchronizacji z konkretnym przewoźnikiem.

## Gdy tester ma problem z synchronizacją

1. W **Ustawieniach → Dziennik synchronizacji** odśwież listę i sprawdź **Wydajność i błędy**.
2. **Więcej → Kopiuj same pomiary** kopiuje wersję aplikacji i widoczne statystyki. Tester może wkleić je do wiadomości do hello@home-labs.pl. Ta opcja pomija konta, adresy URL, treść błędów, numery przesyłek i stosy wywołań. Osobna opcja **Kopiuj raport** obejmuje również szczegóły dziennika.
3. **Wyczyść dziennik** usuwa lokalne podsumowania i wpisy. System może później dostarczyć kolejny raport.

Licznik błędów obejmuje brak odpowiedzi i kody HTTP od 400 wzwyż w buforze do 200 ostatnich żądań bieżącej sesji. Przekierowania podczas logowania są normalne. Czas p95 to próg, w którym zmieściło się co najmniej 95% zmierzonych żądań. Prawidłowy kod HTTP nie wyklucza błędu odczytu danych, więc warto też sprawdzić stan konta w dzienniku.

[MetricKit](https://developer.apple.com/documentation/metrickit) dostarcza czas działania na pierwszym planie i szczytowe użycie pamięci zazwyczaj raz dziennie. Raporty awarii i zawieszeń mają osobny harmonogram. Daty w dzienniku oznaczają końce okresów pomiaru. Liczby dotyczą ostatnich raportów danego rodzaju, bez sumowania. Aplikacja przechowuje tylko daty i wartości liczbowe w lokalnej pamięci podręcznej. Nie wysyła ich do wydawcy. Dane dostępne w panelach Apple pochodzą z niezależnych usług systemowych.

## Testy

- `swift test --package-path Packages/ParcelKit --filter HealthMetricsTests` sprawdza klasyfikację odpowiedzi HTTP, p95, odczyt zapisanych raportów i ponowne dostarczenie tych samych danych.
- Uruchom aplikację poza trybem demo z Xcode na urządzeniu, otwórz dziennik i wybierz **Debug → Simulate MetricKit Payloads**. Sprawdź wartości w dzienniku, ich obecność po ponownym uruchomieniu, kopiowanie samych pomiarów i usunięcie danych po wyczyszczeniu dziennika.
