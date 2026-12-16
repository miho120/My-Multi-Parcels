# Co nowego

Po aktualizacji użytkownik zobaczy na liście paczek tylko pominięte wydania swojej platformy. Aplikacja pokaże je raz, najnowsze na górze. Pierwsza instalacja, tryb demo i kolejny build tej samej wersji pomijają automatyczny widok. **Ustawienia → Co nowego** otwiera całą historię offline w języku aplikacji.

Wersję zapamiętujemy lokalnie. Przy pierwszej migracji na urządzeniu z ukończonym samouczkiem bez zapisanej wersji przyjmujemy 1.0. Dotyczy to też testerów wcześniejszych kompilacji 1.0.1. Po tej migracji porównujemy wyłącznie wersje sklepowe. Powrót do starszej wersji nie cofa historii.

## Przygotowanie kolejnego wydania

Zawsze aktualizuj „Co nowego” razem ze zmianą widoczną dla użytkowników. Jeśli wersja czeka na wydanie,
popraw jej istniejący wpis w `shared/Releases/`. Przed wydaniem sprawdź, czy podsumowuje najważniejsze
zmiany od poprzedniej wersji sklepowej. Zachowaj opublikowane wpisy. Sam numer kompilacji nie tworzy
kolejnego wpisu. Zmiany techniczne bez wpływu na użytkownika pomiń.

Po każdej korekcie uruchom `python3 tools/release_history.py generate`. Dołącz do PR plik JSON,
katalog Swift i wygenerowane pliki `store/apple/listing/*/whats_new.txt`. Google Play odczyta punkty
bezpośrednio z JSON. Polecenie `check` wykrywa nieaktualne tłumaczenia w wygenerowanych plikach.

1. Po połączeniu zmian w GitHub Actions otwórz **Co nowego · przygotuj wydanie** na gałęzi `main`. Podaj nowy numer, np. `1.0.2`, i wybierz platformy. Przy różnych zestawach zmian przygotuj osobne wpisy dla iOS i Androida.
2. Opcjonalnie wypełnij `highlights` krótkimi opisami funkcji bez danych osobowych i sekretów. Domyślnie generator korzysta z tytułów zmian kodu aplikacji od poprzedniego wydania. Gdy brakuje opisów, uzupełnij to pole i powtórz zadanie.
3. Sprawdź w PR sens i tłumaczenia od jednego do czterech krótkich punktów. Jeśli GitHub nie pozwala automatowi otwierać PR, użyj linku do przygotowanej gałęzi w podsumowaniu zadania.
4. Połącz PR z numerem wersji i wpisem. Wydanie do testów uruchom zwykłą ścieżką. Sam generator nie wysyła aplikacji do sklepów.

Zmiana `MARKETING_VERSION` lub `versionName` na `main` bez wpisu też uruchamia przygotowanie brakującego tekstu. Kontrola przed zbudowaniem paczki Androida i wysyłką do TestFlight sprawdza, czy wpis dla danej platformy jest już gotowy. Zmiana samego numeru kompilacji nie generuje treści. Jeśli podczas pisania wpisu zmieni się `main`, ponów zadanie.

Model Qwen działa przez Ollama na maszynie GitHub Actions z wyłączonym dostępem do usług modelu w chmurze. Nie wymaga klucza do API. Obowiązują zwykłe limity minut Actions. Zadanie z modelem ma dostęp tylko do odczytu repozytorium. Osobne zadanie sprawdza wynik i tworzy gałąź. Opcja `preview` sprawdza model na przykładowych zmianach i pozostawia plik w artefaktach.

Źródło treści w 23 językach znajduje się w [shared/Releases](../shared/Releases). Lista `icons` przypisuje po jednym symbolu do kolejnych punktów we wszystkich tłumaczeniach. Generator dobiera je na podstawie polskiego tekstu. Możesz zmienić je w PR. Aplikacje wybiorą odpowiadające im ikony SF Symbols i Material.

Testy lokalne uruchom z katalogu głównego repozytorium.

```sh
python3 tools/release_history.py check
python3 -m unittest tools.test_release_history tools.test_write_release_notes
```
