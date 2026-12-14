#!/usr/bin/env python3
"""Tłumaczenia interfejsu: wyciąganie kluczy ze źródeł, kontrola kompletności, generowanie tabel.

Źródłem prawdy są pliki shared/Localization/<język>.json:

    {
      "strings": {"Paczki": "Parcels", ...},          # klucz = polski tekst z L("…"); wstawki to %@
      "plurals": {"parcels": {"one": "…", "other": "…"}},
      "system":  {"NSFaceIDUsageDescription": "…"}     # teksty dla systemu (Info.plist, Skróty)
    }

Polski (pl.json) zawiera tylko to, czego nie da się wziąć z klucza: odmiany, wzorce Lf("id") i teksty
systemowe.

Polecenia:
    python3 tools/l10n.py check      — kody źródłowe ↔ tabele ↔ pliki wygenerowane (używane w CI)
    python3 tools/l10n.py generate   — zapisuje tabele Swift i katalogi .xcstrings
    python3 tools/l10n.py keys       — wypisuje klucze znalezione w źródłach (JSON)
    python3 tools/l10n.py missing <język> — klucze, których brakuje w danym języku (JSON)
    python3 tools/l10n.py lint       — literały z polskim tekstem poza L(…)
"""
from __future__ import annotations

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCALIZATION = os.path.join(ROOT, "shared", "Localization")
GENERATED = os.path.join(ROOT, "shared", "ParcelKit", "Sources", "ParcelKit", "L10n", "Generated")
SOURCE_DIRS = [
    os.path.join("shared", "ParcelKit", "Sources", "ParcelKit"),
    os.path.join("shared", "ParcelKit", "Sources", "ParcelAppCore"),
    os.path.join("ios", "App"),
    os.path.join("ios", "Shared"),
    os.path.join("ios", "Widget"),
]
INFO_PLIST_CATALOG = os.path.join(ROOT, "ios", "App", "Resources", "InfoPlist.xcstrings")
WIDGET_INFO_PLIST_CATALOG = os.path.join(ROOT, "ios", "Widget", "InfoPlist.xcstrings")
INTENTS_CATALOG = os.path.join(ROOT, "ios", "App", "Resources", "Localizable.xcstrings")

LANGUAGES = ["pl", "en", "uk", "cs", "sk", "de", "fr", "es", "it", "pt", "nl", "sv", "da", "fi", "el", "hu",
             "ro", "bg", "hr", "sl", "lt", "lv", "et"]
# Identyfikatory lokalizacji w paczce aplikacji (portugalski europejski to pt-PT).
BUNDLE_LOCALES = {"pt": "pt-PT"}

PLURAL_CATEGORIES = {
    "pl": ["one", "few", "many"],
    "uk": ["one", "few", "many"],
    "cs": ["one", "few", "other"],
    "sk": ["one", "few", "other"],
    "hr": ["one", "few", "other"],
    "lt": ["one", "few", "other"],
    "ro": ["one", "few", "other"],
    "sl": ["one", "two", "few", "other"],
    "lv": ["zero", "one", "other"],
}
DEFAULT_CATEGORIES = ["one", "other"]

# Klucze „system”, które trafiają do InfoPlist.xcstrings aplikacji / widżetu; pozostałe — do Localizable.
INFO_PLIST_KEYS = {
    "CFBundleDisplayName",
    "NSCameraUsageDescription",
    "NSLocationWhenInUseUsageDescription",
    "NSLocationAlwaysAndWhenInUseUsageDescription",
    "NSFaceIDUsageDescription",
}
WIDGET_INFO_PLIST_KEYS = {"CFBundleDisplayName"}

PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?@")
IDENT = re.compile(r"[A-Za-z0-9_]")
POLISH = re.compile(r"[ąćęłńóśźżĄĆĘŁŃÓŚŹŻ]|[A-Za-zÀ-ž]{2,} [a-zà-ž]{2,}")
# Szersza siatka do przeglądu ręcznego: także pojedyncze słowa pisane wielką literą („Kierunek”, „Jutro”).
WIDE = re.compile(r"[ąćęłńóśźżĄĆĘŁŃÓŚŹŻ]|[A-Za-zÀ-ž]{2,} [a-zà-ž]{2,}|^[A-Z][a-z]{2,}(?![A-Za-z0-9_\-/.:])")


class SourceError(Exception):
    pass


def swift_files():
    for directory in SOURCE_DIRS:
        base = os.path.join(ROOT, directory)
        for folder, _, names in os.walk(base):
            if os.sep + "Generated" in folder:
                continue
            for name in sorted(names):
                if name.endswith(".swift"):
                    yield os.path.join(folder, name)


def parse_literal(text: str, start: int, path: str, nested=None):
    """Czyta literał Swifta zaczynający się w `start` (na cudzysłowie).

    Zwraca (klucz, liczba wstawek, pozycja za literałem). Wstawki `\\(…)` zamienia na `%@`.
    Literały zagnieżdżone we wstawkach dopisuje do `nested` jako (tekst, początek, koniec).
    """
    if text.startswith('"""', start):
        raise SourceError(f"{path}:{line_of(text, start)}: literał wielowierszowy w L(…) nie jest obsługiwany")
    index = start + 1
    key = []
    count = 0
    while index < len(text):
        char = text[index]
        if char == '"':
            return "".join(key), count, index + 1
        if char == "\n":
            break
        if char == "\\":
            follower = text[index + 1]
            if follower == "(":
                depth = 1
                index += 2
                while index < len(text) and depth > 0:
                    inner = text[index]
                    if inner == '"':
                        inner_start = index
                        inner_key, inner_count, index = parse_literal(text, index, path, nested)
                        if nested is not None:
                            nested.append((inner_key, inner_count, inner_start, index))
                        continue
                    if inner == "(":
                        depth += 1
                    elif inner == ")":
                        depth -= 1
                    index += 1
                key.append("%@")
                count += 1
                continue
            if follower == "n":
                key.append("\n")
            elif follower == "t":
                key.append("\t")
            elif follower == "r":
                key.append("\r")
            elif follower == "0":
                key.append("\0")
            elif follower in ('"', "\\", "'"):
                key.append(follower)
            elif follower == "u":
                end = text.index("}", index)
                key.append(chr(int(text[index + 3:end], 16)))
                index = end + 1
                continue
            else:
                raise SourceError(f"{path}:{line_of(text, index)}: nieznana sekwencja \\{follower}")
            index += 2
            continue
        key.append(char)
        index += 1
    raise SourceError(f"{path}:{line_of(text, start)}: niezamknięty literał")


def line_of(text: str, index: int) -> int:
    return text.count("\n", 0, index) + 1


def call_before(text: str, start: int):
    """Rodzaj wywołania tłumaczenia, którego pierwszym argumentem jest literał w `start` (albo None)."""
    head = text[max(0, start - 40):start].rstrip()
    for name in ("LN(", "Lf(", "LS(", "L("):
        if head.endswith(name):
            before = head[:-len(name)]
            if not before or not (IDENT.match(before[-1]) or before[-1] == "."):
                return name[:-1]
    return None


def scan(path: str):
    """Zwraca (wywołania, literały) z pliku.

    wywołania: lista (rodzaj, klucz, liczba wstawek, wiersz), rodzaj ∈ {"L", "LS", "LN", "Lf"}
    literały: lista (tekst, wiersz, czy w wywołaniu tłumaczenia, początek, koniec)
    """
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    calls = []
    literals = []
    index = 0
    length = len(text)
    pending = None  # rodzaj wywołania, którego pierwszym argumentem ma być literał
    while index < length:
        char = text[index]
        if text.startswith("//", index):
            end = text.find("\n", index)
            index = length if end < 0 else end
            continue
        if text.startswith("/*", index):
            end = text.find("*/", index)
            index = length if end < 0 else end + 2
            continue
        if char == '"':
            if text.startswith('"""', index):
                end = text.find('"""', index + 3)
                if end < 0:
                    raise SourceError(f"{path}:{line_of(text, index)}: niezamknięty literał wielowierszowy")
                if pending:
                    raise SourceError(f"{path}:{line_of(text, index)}: literał wielowierszowy w {pending}(…)")
                literals.append((text[index + 3:end], line_of(text, index), False, index, end + 3))
                index = end + 3
                continue
            nested = []
            key, count, after = parse_literal(text, index, path, nested)
            if pending:
                calls.append((pending, key, count, line_of(text, index)))
            literals.append((key, line_of(text, index), pending is not None, index, after))
            for inner_key, inner_count, inner_start, inner_end in nested:
                kind = call_before(text, inner_start)
                if kind:
                    calls.append((kind, inner_key, inner_count, line_of(text, inner_start)))
                literals.append((inner_key, line_of(text, inner_start), kind is not None, inner_start, inner_end))
            pending = None
            index = after
            continue
        if char in "L" and (index == 0 or not (IDENT.match(text[index - 1]) or text[index - 1] == ".")):
            matched = None
            for name in ("LN(", "Lf(", "LS(", "L("):
                if text.startswith(name, index):
                    matched = name
                    break
            if matched:
                index += len(matched)
                while index < length and text[index] in " \t\n":
                    index += 1
                if index < length and text[index] == '"':
                    pending = matched[:-1]
                    continue
                # Definicje funkcji (`func L(_ key: LKey)`) i przekazanie gotowego klucza pomijamy.
                continue
        if pending and not char.isspace():
            pending = None
        index += 1
    return calls, literals


def collect_sources():
    strings = {}   # klucz -> (liczba wstawek, miejsce)
    plurals = {}   # id -> miejsce
    patterns = {}  # id -> miejsce
    for path in swift_files():
        relative = os.path.relpath(path, ROOT)
        calls, _ = scan(path)
        for kind, key, count, line in calls:
            place = f"{relative}:{line}"
            if kind in ("L", "LS"):
                if kind == "LS" and count:
                    raise SourceError(f"{place}: LS(…) nie może mieć wstawek")
                if not key.strip():
                    raise SourceError(f"{place}: pusty klucz L(…)")
                strings.setdefault(key, (count, place))
            elif kind == "LN":
                plurals.setdefault(key, place)
            else:
                patterns.setdefault(key, place)
    return strings, plurals, patterns


def load(language: str):
    path = os.path.join(LOCALIZATION, f"{language}.json")
    if not os.path.exists(path):
        return {"strings": {}, "plurals": {}, "system": {}}
    with open(path, encoding="utf-8") as handle:
        data = json.load(handle)
    for section in ("strings", "plurals", "system"):
        data.setdefault(section, {})
    return data


def placeholders(template: str):
    """Zbiór numerów argumentów użytych we wzorcu (kolejne %@ liczone od 1)."""
    used = set()
    sequential = 0
    for match in PLACEHOLDER.finditer(template):
        if match.group(1):
            used.add(int(match.group(1)))
        else:
            sequential += 1
            used.add(sequential)
    return used


def check_language(language, data, strings, plurals, patterns, polish):
    problems = []
    table = data["strings"]
    if language != "pl":
        for key, (count, place) in sorted(strings.items()):
            if key not in table:
                problems.append(f"{language}: brak tłumaczenia „{key}” ({place})")
                continue
            value = table[key]
            if not isinstance(value, str) or not value.strip():
                problems.append(f"{language}: puste tłumaczenie „{key}”")
                continue
            if placeholders(value) != set(range(1, count + 1)):
                problems.append(f"{language}: inne wstawki niż w źródle: „{key}” → „{value}”")
    for key, place in sorted(patterns.items()):
        if key not in table:
            problems.append(f"{language}: brak wzorca „{key}” ({place})")
        elif placeholders(table[key]) != placeholders(polish["strings"].get(key, table[key])):
            problems.append(f"{language}: wzorzec „{key}” używa innych argumentów niż polski")
    known = set(patterns) | (set(strings) if language != "pl" else set())
    for key in sorted(set(table) - known):
        problems.append(f"{language}: nieużywany klucz „{key}”")
    required = PLURAL_CATEGORIES.get(language, DEFAULT_CATEGORIES)
    for key, place in sorted(plurals.items()):
        forms = data["plurals"].get(key)
        if not isinstance(forms, dict):
            problems.append(f"{language}: brak odmiany „{key}” ({place})")
            continue
        missing = [category for category in required if not str(forms.get(category, "")).strip()]
        if missing:
            problems.append(f"{language}: odmiana „{key}” bez form: {', '.join(missing)}")
        extra = sorted(set(forms) - set(required))
        if extra:
            problems.append(f"{language}: odmiana „{key}” ma zbędne formy: {', '.join(extra)}")
        reference = None
        polish_forms = polish["plurals"].get(key, {})
        for form in polish_forms.values():
            reference = max(reference or set(), placeholders(form), key=len)
        for category, form in forms.items():
            used = placeholders(str(form))
            if reference is not None and not used <= reference:
                problems.append(f"{language}: odmiana „{key}” ({category}) ma wstawki spoza wzorca polskiego")
    for key in sorted(set(data["plurals"]) - set(plurals)):
        problems.append(f"{language}: nieużywana odmiana „{key}”")
    for key in sorted(polish["system"]):
        if not str(data["system"].get(key, "")).strip():
            problems.append(f"{language}: brak tekstu systemowego „{key}”")
    for key in sorted(set(data["system"]) - set(polish["system"])):
        problems.append(f"{language}: nieznany tekst systemowy „{key}”")
    for section in ("strings", "system"):
        for key, value in data[section].items():
            if isinstance(value, str) and ("—" in value or '"""#' in value):
                problems.append(f"{language}: niedozwolony znak w „{key}”")
    return problems


def escape(text: str) -> str:
    return text.replace("\\", "\\\\").replace("\n", "\\n")


def packed(data) -> str:
    lines = []
    for key in sorted(data["strings"]):
        lines.append(escape(key))
        lines.append(escape(data["strings"][key]))
    for key in sorted(data["plurals"]):
        forms = data["plurals"][key]
        for category in sorted(forms):
            lines.append(f"#{escape(key)}#{category}")
            lines.append(escape(forms[category]))
    return "\n".join(lines)


def table_source(language: str, data) -> str:
    body = packed(data)
    if '"""#' in body:
        raise SourceError(f"{language}: tabela zawiera sekwencję kończącą literał")
    return (
        f"// Wygenerowane przez tools/l10n.py z Localization/{language}.json — nie edytuj ręcznie.\n"
        "// swiftlint:disable all\n"
        "extension L10nTables {\n"
        f"    static let {language}: String = #\"\"\"\n"
        f"{body}\n"
        "\"\"\"#\n"
        "}\n"
    )


def index_source() -> str:
    cases = "\n".join(f"        case .{language}: return {language}" for language in LANGUAGES)
    return (
        "// Wygenerowane przez tools/l10n.py — nie edytuj ręcznie.\n"
        "/// Spakowane tabele tłumaczeń: na przemian wiersz klucza i wiersz wartości.\n"
        "enum L10nTables {\n"
        "    static func packed(for language: AppLanguage) -> String {\n"
        "        switch language {\n"
        f"{cases}\n"
        "        }\n"
        "    }\n"
        "}\n"
    )


def catalog(keys, tables) -> str:
    """Katalog napisów Xcode (.xcstrings) dla podanych kluczy systemowych."""
    strings = {}
    for key in sorted(keys):
        localizations = {}
        for language in LANGUAGES:
            value = tables[language]["system"].get(key)
            if not value:
                continue
            locale = BUNDLE_LOCALES.get(language, language)
            localizations[locale] = {"stringUnit": {"state": "translated", "value": value}}
        strings[key] = {"extractionState": "manual", "localizations": localizations}
    document = {"sourceLanguage": "pl", "strings": strings, "version": "1.0"}
    return json.dumps(document, ensure_ascii=False, indent=2, sort_keys=True) + "\n"


def outputs(tables):
    files = {os.path.join(GENERATED, "L10nTables.swift"): index_source()}
    for language in LANGUAGES:
        files[os.path.join(GENERATED, f"L10nTable+{language}.swift")] = table_source(language, tables[language])
    system_keys = set(tables["pl"]["system"])
    files[INFO_PLIST_CATALOG] = catalog(system_keys & INFO_PLIST_KEYS, tables)
    files[WIDGET_INFO_PLIST_CATALOG] = catalog(system_keys & WIDGET_INFO_PLIST_KEYS, tables)
    files[INTENTS_CATALOG] = catalog(system_keys - INFO_PLIST_KEYS, tables)
    return files


def command_check() -> int:
    strings, plurals, patterns = collect_sources()
    tables = {language: load(language) for language in LANGUAGES}
    problems = []
    for language in LANGUAGES:
        problems += check_language(language, tables[language], strings, plurals, patterns, tables["pl"])
    if not problems:
        for path, content in outputs(tables).items():
            current = None
            if os.path.exists(path):
                with open(path, encoding="utf-8") as handle:
                    current = handle.read()
            if current != content:
                problems.append(f"nieaktualny plik {os.path.relpath(path, ROOT)} — uruchom: python3 tools/l10n.py generate")
        expected = {os.path.basename(path) for path in outputs(tables) if path.startswith(GENERATED)}
        if os.path.isdir(GENERATED):
            for name in sorted(set(os.listdir(GENERATED)) - expected):
                problems.append(f"zbędny plik w katalogu Generated: {name}")
    for problem in problems[:200]:
        print(problem)
    if problems:
        print(f"l10n: {len(problems)} problemów")
        return 1
    print(f"l10n OK: {len(strings)} tekstów, {len(plurals)} odmian, {len(patterns)} wzorców, {len(LANGUAGES)} języków")
    return 0


def command_generate() -> int:
    tables = {language: load(language) for language in LANGUAGES}
    os.makedirs(GENERATED, exist_ok=True)
    files = outputs(tables)
    for path, content in files.items():
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(content)
    expected = {os.path.basename(path) for path in files if path.startswith(GENERATED)}
    for name in sorted(set(os.listdir(GENERATED)) - expected):
        os.remove(os.path.join(GENERATED, name))
    print(f"l10n: zapisano {len(files)} plików")
    return 0


def command_keys() -> int:
    strings, plurals, patterns = collect_sources()
    json.dump({
        "strings": {key: {"args": count, "where": place} for key, (count, place) in sorted(strings.items())},
        "plurals": dict(sorted(plurals.items())),
        "patterns": dict(sorted(patterns.items())),
    }, sys.stdout, ensure_ascii=False, indent=1)
    print()
    return 0


def command_missing(language: str) -> int:
    strings, plurals, patterns = collect_sources()
    data = load(language)
    polish = load("pl")
    result = {
        "strings": [key for key in sorted(strings) if key not in data["strings"]] if language != "pl" else [],
        "patterns": {key: polish["strings"].get(key, "") for key in sorted(patterns) if key not in data["strings"]},
        "plurals": {key: polish["plurals"].get(key, {}) for key in sorted(plurals) if key not in data["plurals"]},
        "system": {key: value for key, value in sorted(polish["system"].items()) if key not in data["system"]},
    }
    json.dump(result, sys.stdout, ensure_ascii=False, indent=1)
    print()
    return 0


LINT_SKIP_FILES = {
    # Wzorce do rozpoznawania statusów przewoźników i tablice znaków — to dane wejściowe, nie interfejs.
    os.path.join("shared", "ParcelKit", "Sources", "ParcelKit", "Markup", "MarkupScanner.swift"),
}


def command_lint(only=None, wide=False) -> int:
    pattern = WIDE if wide else POLISH
    found = 0
    for path in swift_files():
        relative = os.path.relpath(path, ROOT)
        if relative in LINT_SKIP_FILES or (only and only not in relative):
            continue
        with open(path, encoding="utf-8") as handle:
            lines = handle.read().split("\n")
        _, literals = scan(path)
        for text, line, wrapped, _, _ in literals:
            if wrapped or not pattern.search(text):
                continue
            source = lines[line - 1]
            if "l10n:ignore" in source:
                continue
            found += 1
            print(f"{relative}:{line}: {source.strip()[:160]}")
    print(f"l10n lint: {found} literałów poza L(…)")
    return 1 if found else 0


def main(argv) -> int:
    command = argv[1] if len(argv) > 1 else "check"
    try:
        if command == "check":
            return command_check()
        if command == "generate":
            return command_generate()
        if command == "keys":
            return command_keys()
        if command == "missing" and len(argv) > 2:
            return command_missing(argv[2])
        if command in ("lint", "lint-wide"):
            return command_lint(argv[2] if len(argv) > 2 else None, wide=command == "lint-wide")
    except SourceError as error:
        print(error)
        return 1
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
