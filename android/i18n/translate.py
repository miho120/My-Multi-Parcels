#!/usr/bin/env python3
"""Check all Android t("Polski", "English") literals against the shared and Android-only catalogs."""

import argparse
import json
from pathlib import Path
import re
import sys
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parents[2]
MAIN = ROOT / "android/app/src/main"
SHARED = ROOT / "shared" / "Localization"
EXTRA = MAIN / "assets/extra"
KOTLIN_STRING = r'"(?:\\.|[^"\\])*"'
CALL = re.compile(r'\bt\(\s*(' + KOTLIN_STRING + r')\s*,\s*(' + KOTLIN_STRING + r')\s*,?\s*\)')


def unique_pairs(items):
    result = {}
    for key, value in items:
        if key in result:
            raise ValueError(f"duplicate key {key!r}")
        result[key] = value
    return result


def translations(folder: Path, code: str, section: str = "strings") -> dict:
    file = folder / f"{code}.json"
    try:
        return json.loads(file.read_text(encoding="utf-8"), object_pairs_hook=unique_pairs)[section]
    except (OSError, KeyError, ValueError) as error:
        raise ValueError(f"{file.name} — {error}") from error


def literals() -> dict:
    pairs = {}
    for file in sorted((MAIN / "java").rglob("*.kt")):
        text = file.read_text(encoding="utf-8")
        for call in re.finditer(r'\bt\(\s*"', text):
            match = CALL.match(text, call.start())
            where = f"{file.name} at offset {call.start()}"
            if not match:
                raise ValueError(f"{where} — use a pair of quoted literals in t()")
            source, fallback = [json.loads(part).replace("%s", "%@") for part in match.groups()]
            if not source or not fallback or source.count("%@") != fallback.count("%@"):
                raise ValueError(f"{where} — invalid source or fallback: {source}")
            pairs[source] = fallback
    if not pairs:
        raise ValueError("No Android strings found")
    return pairs


def shortcuts(code: str, shared: dict, write: bool) -> bool:
    # All currently supported Android locales use their two-letter ISO language code.
    path = MAIN / "res" / f"values-{code}" / "shortcuts.xml"
    labels = {"refresh": "Odśwież paczki", "add": "Dodaj paczkę"}
    lines = ["<resources>"]
    for name, key in labels.items():
        source = translations(SHARED, code, "system") if name == "refresh" else shared
        value = escape(source[key]).replace("'", "\\'").replace('"', '\\"')
        lines.append(f'    <string name="{name}">{value}</string>')
    lines.append("</resources>")
    text = "\n".join(lines) + "\n"
    if write:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
    return path.is_file() and path.read_text(encoding="utf-8") == text


def check() -> bool:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--missing", action="store_true", help="print missing keys with English text")
    parser.add_argument("--check", action="store_true", help="validate all catalogs (default)")
    parser.add_argument("--write-shortcuts", action="store_true", help="refresh localized launcher shortcuts")
    args = parser.parse_args()
    pairs = literals()
    codes = {file.stem for file in SHARED.glob("*.json")} - {"pl", "en"}
    if codes != {file.stem for file in EXTRA.glob("*.json")}:
        raise ValueError("Expected one Android catalog per shared language except pl and en")
    errors = set()
    missing = set()
    required = set(pairs) - translations(SHARED, "en").keys()
    for code in sorted(codes):
        shared = translations(SHARED, code)
        extra = translations(EXTRA, code)
        if not shortcuts(code, shared, args.write_shortcuts):
            errors.add(f"Update shortcuts for {code} using --write-shortcuts")
        for key in extra.keys() - required:
            errors.add(f"Unused Android key in {code} — {key}")
        for key in pairs:
            value = (extra if key in required else shared).get(key)
            if not isinstance(value, str) or not value.strip():
                errors.add(f"Missing in {code} — {key}")
                missing.add(key)
            elif value.count("%@") != key.count("%@"):
                errors.add(f"Check placeholders in {code} — {key}")
            elif re.search(r'App Stor|iPhone|iCloud|CarPlay|iOS\b', value):
                errors.add(f"Check platform reference in {code} — {key}")
    if args.missing:
        print(json.dumps({key: pairs[key] for key in sorted(missing)},
                         ensure_ascii=False, indent=2))
    else:
        for error in sorted(errors):
            print(error, file=sys.stderr)
        print(f"Android UI: {len(pairs)} keys ({len(required)} Android-specific), {len(codes) + 2} languages")
    return not errors


if __name__ == "__main__":
    try:
        sys.exit(0 if check() else 1)
    except ValueError as exc:
        sys.exit(str(exc))
