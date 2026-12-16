#!/usr/bin/env python3
"""Odśwież strefy z CSV podanego przez https://inpost.pl/godziny-odbiorow.

Pobierz plik z /sites/default/files/ i sprawdź godziny dla stref A–D na stronie
InPost. CSV zawiera tylko oznaczenia stref. Uruchom np.
python3 tools/inpost_zones.py 2026-12/NOG_03122026.csv
"""

import argparse
import csv
from itertools import groupby
from pathlib import Path
import re
from urllib.request import urlopen


OUTPUT = Path(__file__).resolve().parents[1] / "shared/ParcelKit/Sources/ParcelKit/ETA/InPostCutoff.swift"


def encode(data: str) -> str:
    zones = ["."] * 100_000
    for row in csv.DictReader(data.splitlines(), delimiter=";"):
        code, zone = row["zip"], row["zone"]
        if not re.fullmatch(r"[0-9]{2}-[0-9]{3}", code) or zone not in {"A", "B", "C", "D"}:
            raise ValueError(f"Nieznany kod lub strefa: {code} {zone}")
        index = int(code.replace("-", ""))
        if zones[index] != ".":
            raise ValueError(f"Powtórzony kod: {code}")
        zones[index] = zone
    if zones.count(".") > 80_000:
        raise ValueError("Sprawdź, czy plik zawiera wszystkie strefy InPost.")

    lines = []
    for start in range(0, len(zones), 1000):
        runs = []
        for zone, group in groupby(zones[start:start + 1000]):
            count = len(list(group))
            runs.append(f"{count}{zone}" if count > 1 else zone)
        lines.append("    " + "".join(runs))
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", help="Wartość data-csv-file na stronie godzin odbioru")
    parser.add_argument("--file", type=Path, help="Użyj lokalnej kopii CSV")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9]{4}-[0-9]{2}/[A-Za-z0-9_-]+\.csv", args.source):
        parser.error("Podaj ścieżkę do CSV w formacie RRRR-MM/nazwa.csv.")
    url = "https://inpost.pl/sites/default/files/" + args.source
    if args.file:
        data = args.file.read_bytes()
    else:
        with urlopen(url, timeout=30) as response:
            data = response.read()
    rows = encode(data.decode("utf-8-sig"))
    before, rest = OUTPUT.read_text().split("    // BEGIN InPost CSV\n")
    _, after = rest.split("    // END InPost CSV\n")
    OUTPUT.write_text(before + f'''    // BEGIN InPost CSV
    // {url}
    // python3 tools/inpost_zones.py {args.source}
    private static let zones = """
{rows}
    """
    // END InPost CSV
''' + after)


if __name__ == "__main__":
    main()
