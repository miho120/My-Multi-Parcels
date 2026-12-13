#!/usr/bin/env python3
"""Warsztat tłumacza: dzieli teksty interfejsu na porcje, a przetłumaczone porcje składa w shared/Localization/<język>.json.

    python3 tools/l10n_work.py export          — zapisuje porcje do shared/Localization/_work/source/
    python3 tools/l10n_work.py merge <język>   — składa shared/Localization/_work/<język>/*.json i sprawdza wynik
    python3 tools/l10n_work.py check <język>   — sprawdza gotowy plik jednego języka
    python3 tools/l10n_work.py missing         — spisuje teksty dodane w kodzie po tłumaczeniu (_work/missing.json)
    python3 tools/l10n_work.py patch <język>   — dopisuje teksty z _work/<język>/patch.json (polski tekst → tłumaczenie)
                                                 (merge dołącza ten plik sam, więc ponowne scalenie niczego nie gubi)

Porcja źródłowa (`source/NN.json`) to słownik `identyfikator → {"pl": tekst, "where": plik}`.
Tłumacz zapisuje `<język>/NN.json` jako słownik `identyfikator → tłumaczenie`, a w `<język>/extra.json`
wzorce dat, odmiany przez liczby i teksty systemowe (kształt jak w `source/extra.json`).
Katalog `_work` jest roboczy i nie trafia do repozytorium; zasady tłumaczenia opisuje shared/Localization/README.md.
"""

from __future__ import annotations

import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import l10n  # noqa: E402

WORK = os.path.join(l10n.LOCALIZATION, "_work")
SOURCE = os.path.join(WORK, "source")
CHUNK = 120
POLISH_LETTERS = re.compile(r"[ąęłńśźżĄĘŁŃŚŹŻ]")


def ordered_strings():
    """Teksty w kolejności plików źródłowych — sąsiednie teksty pochodzą z jednego ekranu."""
    strings, plurals, patterns = l10n.collect_sources()

    def place(item):
        path, _, line = item[1][1].rpartition(":")
        return (path, int(line or 0), item[0])

    ordered = sorted(strings.items(), key=place)
    return [(f"s{index + 1:04d}", key, where) for index, (key, (_, where)) in enumerate(ordered)], strings, plurals, patterns


def command_export() -> int:
    items, _, plurals, patterns = ordered_strings()
    polish = l10n.load("pl")
    os.makedirs(SOURCE, exist_ok=True)
    for name in os.listdir(SOURCE):
        os.remove(os.path.join(SOURCE, name))
    count = 0
    for start in range(0, len(items), CHUNK):
        count += 1
        chunk = {ident: {"pl": key, "where": where.rpartition(":")[0]} for ident, key, where in items[start:start + CHUNK]}
        with open(os.path.join(SOURCE, f"{count:02d}.json"), "w", encoding="utf-8") as handle:
            json.dump(chunk, handle, ensure_ascii=False, indent=1)
            handle.write("\n")
    extra = {
        "patterns": {key: polish["strings"].get(key, "") for key in sorted(patterns)},
        "plurals": {key: polish["plurals"].get(key, {}) for key in sorted(plurals)},
        "system": dict(sorted(polish["system"].items())),
    }
    with open(os.path.join(SOURCE, "extra.json"), "w", encoding="utf-8") as handle:
        json.dump(extra, handle, ensure_ascii=False, indent=1)
        handle.write("\n")
    print(f"l10n_work: {len(items)} tekstów w {count} porcjach → {os.path.relpath(SOURCE, l10n.ROOT)}")
    return 0


def style_notes(language, data, strings):
    """Uwagi, które nie blokują zapisu, ale zwykle oznaczają przeoczenie."""
    notes = []
    for key in sorted(strings):
        value = data["strings"].get(key)
        if not isinstance(value, str):
            continue
        if value == key and len(key) > 12 and " " in key:
            notes.append(f"takie samo jak po polsku: „{key}”")
        elif POLISH_LETTERS.search(value) and language not in ("cs", "sk", "hr", "sl", "lt", "lv", "hu", "ro"):
            notes.append(f"polskie litery w tłumaczeniu: „{key}” → „{value}”")
        for mark in ("…", ":"):
            if key.rstrip().endswith(mark) != value.rstrip().endswith(mark):
                notes.append(f"inne zakończenie ({mark}): „{key}” → „{value}”")
        if key[:1].islower() and value[:1].isupper() and language != "de":
            notes.append(f"źródło zaczyna się małą literą: „{key}” → „{value}”")
        if "–" in value and "–" not in key:
            notes.append(f"półpauza, której nie ma w źródle: „{key}” → „{value}”")
        if len(value) > max(24, int(len(key) * 1.8)):
            notes.append(f"dużo dłuższe od źródła ({len(key)} → {len(value)} znaków): „{key}”")
    return notes


def exported_keys():
    """Identyfikator → polski tekst z ostatniego eksportu (shared/Localization/_work/source)."""
    keys = {}
    folder = os.path.join(WORK, "source")
    for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        if not name.endswith(".json") or name in ("extra.json", "patch.json"):
            continue
        with open(os.path.join(folder, name), encoding="utf-8") as handle:
            for ident, item in json.load(handle).items():
                keys[ident] = item["pl"]
    return keys


def report(language, data, only=None) -> int:
    strings, plurals, patterns = l10n.collect_sources()
    if only is not None:
        # Teksty dodane w kodzie po eksporcie uzupełnia się osobno; nie blokują scalenia porcji.
        newer = sorted(set(strings) - only)
        strings = {key: value for key, value in strings.items() if key in only}
        if newer:
            print(f"uwaga: {len(newer)} tekstów dodano w kodzie po eksporcie; zostaną uzupełnione osobno")
    problems = l10n.check_language(language, data, strings, plurals, patterns, l10n.load("pl"))
    for problem in problems[:80]:
        print(problem)
    notes = style_notes(language, data, strings)
    for note in notes[:60]:
        print("uwaga:", note)
    if problems:
        print(f"l10n_work: {language}: {len(problems)} problemów (pokazano najwyżej 80)")
        return 1
    print(f"l10n_work: {language} OK — {len(data['strings'])} tekstów, {len(data['plurals'])} odmian, uwag: {len(notes)}")
    return 0


def command_merge(language: str) -> int:
    if language not in l10n.LANGUAGES or language == "pl":
        print(f"l10n_work: nieznany język „{language}”")
        return 2
    # Identyfikatory pochodzą z eksportu, na którym pracował tłumacz — nie z bieżącego kodu. Dzięki temu tekst
    # dodany w kodzie po eksporcie nie przesuwa numeracji i nie miesza tłumaczeń.
    keys = exported_keys()
    if not keys:
        items, _, _, _ = ordered_strings()
        keys = {ident: key for ident, key, _ in items}
    folder = os.path.join(WORK, language)
    table = {}
    unknown = []
    for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        if not name.endswith(".json") or name in ("extra.json", "patch.json"):
            continue
        with open(os.path.join(folder, name), encoding="utf-8") as handle:
            for ident, value in json.load(handle).items():
                if ident in keys:
                    table[keys[ident]] = value
                else:
                    unknown.append(f"{name}: {ident}")
    extra = {"patterns": {}, "plurals": {}, "system": {}}
    extra_path = os.path.join(folder, "extra.json")
    if os.path.exists(extra_path):
        with open(extra_path, encoding="utf-8") as handle:
            extra.update(json.load(handle))
    table.update(extra.get("patterns", {}))
    # Teksty dopisane po eksporcie (patch.json) wracają przy każdym scaleniu — inaczej ponowne scalenie by je zgubiło.
    patch_path = os.path.join(folder, "patch.json")
    patched = {}
    if os.path.exists(patch_path):
        with open(patch_path, encoding="utf-8") as handle:
            patched = json.load(handle)
        table.update(patched)
    data = {"strings": dict(sorted(table.items())), "plurals": extra.get("plurals", {}), "system": extra.get("system", {})}
    for item in unknown[:20]:
        print("nieznany identyfikator:", item)
    result = report(language, data, only=set(keys.values()) | set(patched))
    if result == 0 and not unknown:
        with open(os.path.join(l10n.LOCALIZATION, f"{language}.json"), "w", encoding="utf-8") as handle:
            json.dump(data, handle, ensure_ascii=False, indent=2)
            handle.write("\n")
        print(f"l10n_work: zapisano shared/Localization/{language}.json")
        return 0
    return 1


def command_check(language: str) -> int:
    return report(language, l10n.load(language))


def command_missing() -> int:
    """Zapisuje teksty, których brakuje w którymkolwiek języku, do shared/Localization/_work/missing.json."""
    strings, _, _ = l10n.collect_sources()
    missing = {}
    for language in l10n.LANGUAGES:
        if language == "pl" or not os.path.exists(os.path.join(l10n.LOCALIZATION, f"{language}.json")):
            continue
        table = l10n.load(language)["strings"]
        for key, (_, place) in sorted(strings.items()):
            if key not in table:
                missing.setdefault(key, {"where": place, "languages": []})["languages"].append(language)
    os.makedirs(WORK, exist_ok=True)
    with open(os.path.join(WORK, "missing.json"), "w", encoding="utf-8") as handle:
        json.dump(missing, handle, ensure_ascii=False, indent=1)
        handle.write("\n")
    print(f"l10n_work: brakujących tekstów: {len(missing)} → shared/Localization/_work/missing.json")
    return 0


def command_patch(language: str) -> int:
    """Dopisuje do języka teksty z shared/Localization/_work/<język>/patch.json (polski tekst → tłumaczenie)."""
    path = os.path.join(WORK, language, "patch.json")
    if language not in l10n.LANGUAGES or language == "pl" or not os.path.exists(path):
        print(f"l10n_work: brak pliku {path}")
        return 2
    strings, _, _ = l10n.collect_sources()
    data = l10n.load(language)
    with open(path, encoding="utf-8") as handle:
        patch = json.load(handle)
    unknown = sorted(set(patch) - set(strings))
    for key in unknown:
        print(f"nieznany tekst źródłowy: „{key}”")
    if unknown:
        return 1
    data["strings"].update(patch)
    data["strings"] = dict(sorted(data["strings"].items()))
    result = report(language, data)
    if result == 0:
        with open(os.path.join(l10n.LOCALIZATION, f"{language}.json"), "w", encoding="utf-8") as handle:
            json.dump(data, handle, ensure_ascii=False, indent=2)
            handle.write("\n")
        print(f"l10n_work: zapisano shared/Localization/{language}.json")
    return result


def main(argv) -> int:
    command = argv[1] if len(argv) > 1 else ""
    try:
        if command == "export":
            return command_export()
        if command == "merge" and len(argv) > 2:
            return command_merge(argv[2])
        if command == "check" and len(argv) > 2:
            return command_check(argv[2])
        if command == "missing":
            return command_missing()
        if command == "patch" and len(argv) > 2:
            return command_patch(argv[2])
    except l10n.SourceError as error:
        print(error)
        return 1
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
