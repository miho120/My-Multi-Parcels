#!/usr/bin/env python3
"""Sprawdza skrypty powłoki pod kątem basha 3.2 — takiego, jaki ma macOS (runner iOS i TestFlight).

Linux ma bash 5, więc próby na sucho tych błędów nie pokażą. Reguły:
 - „$NAZWA” tuż przed znakiem spoza ASCII: bash 3.2 na macOS dokleja pierwszy bajt znaku do nazwy zmiennej
   („APP_PROFILE_NAME\\xe2: unbound variable”). Trzeba pisać ${NAZWA}.
 - konstrukcje, których bash 3.2 nie zna (tablice asocjacyjne, mapfile, ${x,,}, wait -n …).
 - „… | grep -q” w skrypcie z pipefail: grep kończy po pierwszym trafieniu, piszący dostaje SIGPIPE i potok
   uchodzi za nieudany — zależnie od rozmiaru danych, więc na atrapach tego nie widać. Zamiast potoku: case.

Użycie: tools/check_shell.py [pliki…] — bez argumentów sprawdza ci/ios/*.sh. Kod wyjścia 1, gdy coś znaleziono.
"""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Nazwa zmiennej bez klamer, a zaraz po niej bajt spoza ASCII.
GLUED = re.compile(rb"\$[A-Za-z_][A-Za-z0-9_]*(?=[\x80-\xff])")

TOO_NEW = [
    (re.compile(rb"\$\{[A-Za-z_][A-Za-z0-9_]*(\[[^\]]*\])?(,,?|\^\^?)"), "zmiana wielkości liter ${x,,} / ${x^^}"),
    (re.compile(rb"\$\{[A-Za-z_][A-Za-z0-9_]*@[A-Za-z]\}"), "przekształcenie ${x@Q}"),
    (re.compile(rb"\b(declare|local|typeset)\s+-[A-Za-z]*A"), "tablica asocjacyjna (declare -A)"),
    (re.compile(rb"\b(declare|local|typeset)\s+-[A-Za-z]*n\b"), "referencja do zmiennej (declare -n)"),
    (re.compile(rb"\b(mapfile|readarray)\b"), "mapfile / readarray"),
    (re.compile(rb"\bcoproc\b"), "coproc"),
    (re.compile(rb"\bwait\s+-n\b"), "wait -n"),
    (re.compile(rb"&>>"), "przekierowanie &>>"),
    (re.compile(rb"\|&"), "potok |&"),
    (re.compile(rb"\[\[\s+-v\s"), "test [[ -v ]]"),
    (re.compile(rb"\[-[0-9]+\]"), "ujemny indeks tablicy"),
    (re.compile(rb"printf\s+(-v\s+\S+\s+)?['\"]%\("), "printf %(…)T"),
]


def strip_comment(line):
    """Ucina komentarz zaczynający linię albo poprzedzony odstępem (wystarcza dla naszych skryptów)."""
    if line.lstrip().startswith(b"#"):
        return b""
    return re.split(rb"\s#\s", line, maxsplit=1)[0]


QUIET_GREP = re.compile(rb"\|\s*grep\s+(-[A-Za-z]*q|--quiet)")


def problems(data):
    """Lista (numer linii, opis) dla treści skryptu podanej jako bajty."""
    found = []
    pipefail = re.search(rb"^\s*set\s+-[A-Za-z]*o\s+pipefail", data, re.M) is not None
    for number, raw in enumerate(data.split(b"\n"), start=1):
        line = strip_comment(raw)
        if pipefail and QUIET_GREP.search(line):
            found.append((number, "potok do „grep -q” przy pipefail bywa losowo nieudany — użyj case albo grep na pliku"))
        for match in GLUED.finditer(line):
            name = match.group(0).decode("ascii")
            found.append((number, "%s przed znakiem spoza ASCII — napisz ${%s}" % (name, name[1:])))
        for pattern, label in TOO_NEW:
            if pattern.search(line):
                found.append((number, "bash 3.2 (macOS) nie zna: %s" % label))
    return found


def self_check():
    """Sprawdzarka, która niczego nie łapie, jest gorsza niż jej brak — krótki test na znanych przykładach."""
    bad = 'echo "Profile: „$NAME”"\ndeclare -A map\nmapfile -t lines < plik\necho "${x,,}"\n'.encode("utf-8")
    good = 'echo "Profile: „${NAME}”, $OTHER (ąę)"  # komentarz z $ZMIENNĄ”\n# „$X”\n'.encode("utf-8")
    assert [number for number, _ in problems(bad)] == [1, 2, 3, 4], problems(bad)
    assert problems(good) == [], problems(good)
    piped = b'printf "%s" "$HELP" | grep -q wzorzec && echo jest\ngrep -q wzorzec plik\n'
    assert [number for number, _ in problems(b"set -uo pipefail\n" + piped)] == [2], problems(piped)
    assert problems(b"set -u\n" + piped) == [], "bez pipefail potok do grep -q jest w porządku"


def main(argv):
    self_check()
    paths = argv[1:] or sorted(glob.glob(os.path.join(ROOT, "ci", "ios", "*.sh")))
    if not paths:
        print("Brak skryptów do sprawdzenia")
        return 1
    failed = 0
    for path in paths:
        with open(path, "rb") as handle:
            data = handle.read()
        for number, text in problems(data):
            failed += 1
            shown = os.path.relpath(path, ROOT)
            print("%s:%d: %s" % (shown, number, text))
            if os.environ.get("GITHUB_ACTIONS"):
                print("::error file=%s,line=%d::%s" % (shown, number, text.replace("%", "%25")))
    if failed:
        return 1
    print("check_shell OK: %d skryptów" % len(paths))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
