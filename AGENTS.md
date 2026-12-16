# Multi Parcels

## Historia zmian

Zawsze aktualizuj „Co nowego” w tym samym PR co zmiany widoczne dla użytkowników.
Przed każdym wydaniem porównaj wpis z całością zmian od ostatniej wydanej wersji.

- Edytuj wpis przygotowywanej wersji sklepowej w `shared/Releases/`. Zachowaj historię
  wydań opublikowanych. Kolejna kompilacja tej samej wersji korzysta z jej wpisu.
- Opisz korzyści dla użytkownika w 1–4 krótkich punktach. Uzupełnij wszystkie języki,
  zachowując kolejność i jedną ikonę na punkt. Uwzględnij różnice między platformami.
  Pomiń zmiany wyłącznie techniczne.
- Uruchom `python3 tools/release_history.py generate` i dołącz wygenerowany katalog Swift
  oraz opisy App Store. Google Play korzysta z tych samych wpisów JSON.
- Przed scaleniem uruchom `python3 tools/release_history.py check`, `python3 tools/store.py check`
  i `python3 store/google/play.py check`. Przebieg wydania opisuje [docs/RELEASES.md](docs/RELEASES.md).
