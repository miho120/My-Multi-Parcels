#!/usr/bin/env python3
"""Mały klient App Store Connect API dla wysyłki do TestFlight (sam Python + polecenie openssl).

Użycie:
    python3 ci/asc.py preflight               — tani test przed buildem: sekrety, klucz, rekord aplikacji, urządzenia
    python3 ci/asc.py write-key <ścieżka>     — zapisuje klucz .p8 z sekretu ASC_KEY_P8 (prawa 600)
    python3 ci/asc.py revoke-runner-certs     — sprząta certyfikat deweloperski utworzony na runnerze

Zmienne środowiskowe: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, APPLE_TEAM_ID, opcjonalnie APP_BUNDLE_ID.
Skrypt nigdy nie wypisuje wartości sekretów.
"""

import base64
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"
DEFAULT_BUNDLE_ID = "com.miho120.MyMultiParcels"
REQUIRED = ["ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8", "APPLE_TEAM_ID"]
GUIDE = "README → „TestFlight z CI”"
DEVELOPMENT_TYPES = {"DEVELOPMENT", "IOS_DEVELOPMENT"}


# ---------------------------------------------------------------------------------------------------------
# Klucz i JWT

def normalize_key(raw):
    """Zwraca klucz w postaci PEM. Przyjmuje treść pliku .p8, tę samą treść z „\\n” zamiast nowych linii,
    albo base64 (całego pliku lub samej zawartości). Rzuca ValueError, gdy to nie wygląda na klucz."""
    text = (raw or "").strip()
    if not text:
        raise ValueError("pusty klucz")
    if "BEGIN" in text:
        text = text.replace("\\n", "\n").replace("\r", "")
        match = re.search(r"-----BEGIN ([A-Z ]*PRIVATE KEY)-----(.*?)-----END \1-----", text, re.S)
        if not match:
            raise ValueError("niepełny blok PEM")
        return pem_block(match.group(1), re.sub(r"\s+", "", match.group(2)))
    compact = re.sub(r"\s+", "", text)
    try:
        decoded = base64.b64decode(compact, validate=True)
    except Exception as error:  # noqa: BLE001 — każdy błąd dekodowania znaczy to samo
        raise ValueError("to nie jest treść pliku .p8") from error
    if b"BEGIN" in decoded:
        return normalize_key(decoded.decode("utf-8", "replace"))
    if decoded[:1] == b"\x30":
        # Sama zawartość klucza (DER zakodowany base64, bez linii BEGIN/END).
        return pem_block("PRIVATE KEY", compact)
    raise ValueError("to nie jest treść pliku .p8")


def pem_block(label, body):
    lines = [body[index:index + 64] for index in range(0, len(body), 64)]
    return "-----BEGIN %s-----\n%s\n-----END %s-----\n" % (label, "\n".join(lines), label)


def write_key(path, raw):
    pem = normalize_key(raw)
    directory = os.path.dirname(os.path.abspath(path))
    os.makedirs(directory, exist_ok=True)
    if os.path.exists(path):
        os.remove(path)
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(descriptor, "w") as handle:
        handle.write(pem)


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def der_to_raw(der, size=32):
    """Podpis ECDSA z postaci DER (SEQUENCE { INTEGER r, INTEGER s }) do postaci r‖s wymaganej przez JWT."""
    def read_length(data, offset):
        first = data[offset]
        offset += 1
        if first < 0x80:
            return first, offset
        count = first & 0x7F
        if count == 0 or count > 2:
            raise ValueError("nieobsługiwana długość DER")
        return int.from_bytes(data[offset:offset + count], "big"), offset + count

    def read_integer(data, offset):
        if data[offset] != 0x02:
            raise ValueError("oczekiwano INTEGER")
        length, offset = read_length(data, offset + 1)
        value = int.from_bytes(data[offset:offset + length], "big")
        return value, offset + length

    if not der or der[0] != 0x30:
        raise ValueError("oczekiwano SEQUENCE")
    _, offset = read_length(der, 1)
    r, offset = read_integer(der, offset)
    s, offset = read_integer(der, offset)
    return r.to_bytes(size, "big") + s.to_bytes(size, "big")


def raw_to_der(raw):
    """Odwrotność der_to_raw — używana w testach do weryfikacji podpisu przez openssl."""
    half = len(raw) // 2

    def integer(chunk):
        value = int.from_bytes(chunk, "big")
        body = value.to_bytes(max(1, (value.bit_length() + 8) // 8), "big")
        return b"\x02" + bytes([len(body)]) + body

    body = integer(raw[:half]) + integer(raw[half:])
    return b"\x30" + bytes([len(body)]) + body


def sign_es256(key_path, message):
    result = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path],
                            input=message, capture_output=True, check=False)
    if result.returncode != 0 or not result.stdout:
        raise ValueError("openssl nie potrafi podpisać tym kluczem")
    return der_to_raw(result.stdout)


def make_jwt(key_path, key_id, issuer_id, now=None, lifetime=600):
    issued = int(now if now is not None else time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {"iss": issuer_id, "iat": issued, "exp": issued + lifetime, "aud": "appstoreconnect-v1"}
    signing_input = "%s.%s" % (b64url(json.dumps(header, separators=(",", ":")).encode()),
                               b64url(json.dumps(payload, separators=(",", ":")).encode()))
    return "%s.%s" % (signing_input, b64url(sign_es256(key_path, signing_input.encode("ascii"))))


# ---------------------------------------------------------------------------------------------------------
# HTTP

class Client:
    """Żądania do App Store Connect API. Zwraca (status, treść JSON albo None); status 0 = błąd sieci."""

    def __init__(self, token, base=API, timeout=30):
        self.token = token
        self.base = base
        self.timeout = timeout

    def request(self, method, path, params=None):
        url = self.base + path
        if params:
            url += "?" + urllib.parse.urlencode(params)
        request = urllib.request.Request(url, method=method)
        request.add_header("Authorization", "Bearer " + self.token)
        request.add_header("Accept", "application/json")
        try:
            with urllib.request.urlopen(request, timeout=self.timeout) as response:
                return response.status, parse_json(response.read())
        except urllib.error.HTTPError as error:
            return error.code, parse_json(error.read())
        except Exception:  # noqa: BLE001 — sieć, DNS, TLS: wszystko traktujemy jako „nie udało się sprawdzić”
            return 0, None

    def get(self, path, params=None):
        return self.request("GET", path, params)

    def delete(self, path):
        return self.request("DELETE", path)


def parse_json(data):
    try:
        return json.loads(data.decode("utf-8")) if data else None
    except Exception:  # noqa: BLE001
        return None


def api_error_detail(body):
    """Pierwszy komunikat błędu z odpowiedzi API (opis po angielsku od Apple, bez danych wrażliwych)."""
    try:
        first = (body or {}).get("errors", [])[0]
        return " ".join(part for part in [first.get("title"), first.get("detail")] if part)[:300]
    except Exception:  # noqa: BLE001
        return ""


# ---------------------------------------------------------------------------------------------------------
# Komunikaty

class Report:
    """Zbiera komunikaty; w GitHub Actions wypisuje je jako adnotacje widoczne przy przebiegu."""

    def __init__(self, stream=None, annotations=None):
        self.stream = stream or sys.stdout
        self.annotations = annotations if annotations is not None else os.environ.get("GITHUB_ACTIONS") == "true"
        self.errors = []
        self.warnings = []

    def _emit(self, kind, label, message):
        if self.annotations:
            escaped = message.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
            print("::%s::%s" % (kind, escaped), file=self.stream)
        else:
            print("%s: %s" % (label, message), file=self.stream)

    def error(self, message):
        self.errors.append(message)
        self._emit("error", "BŁĄD", message)

    def warning(self, message):
        self.warnings.append(message)
        self._emit("warning", "UWAGA", message)

    def info(self, message):
        print(message, file=self.stream)


# ---------------------------------------------------------------------------------------------------------
# Test wstępny

def preflight(env, report, client_factory=None):
    """Sprawdza wszystko, co da się sprawdzić bez runnera macOS. Zwraca kod wyjścia (0 = można budować)."""
    missing = [name for name in REQUIRED if not (env.get(name) or "").strip()]
    if missing:
        report.error("Brakuje sekretów repozytorium: %s. Dodaj je w Settings → Secrets and variables → Actions "
                     "(krok 6 instrukcji: %s)." % (", ".join(missing), GUIDE))
        return 1

    key_id = env["ASC_KEY_ID"].strip()
    issuer_id = env["ASC_ISSUER_ID"].strip()
    team_id = env["APPLE_TEAM_ID"].strip()
    bundle_id = (env.get("APP_BUNDLE_ID") or "").strip() or DEFAULT_BUNDLE_ID

    if not re.fullmatch(r"[A-Z0-9]{10}", team_id):
        report.warning("APPLE_TEAM_ID zwykle ma 10 znaków (wielkie litery i cyfry) — sprawdź w developer.apple.com → "
                       "Membership details (krok 5).")
    if not re.fullmatch(r"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", issuer_id):
        report.warning("ASC_ISSUER_ID zwykle ma postać 8-4-4-4-12 znaków (identyfikator nad listą kluczy, krok 4).")
    if not re.fullmatch(r"[A-Z0-9]{8,12}", key_id):
        report.warning("ASC_KEY_ID zwykle ma 10 znaków (kolumna Key ID na liście kluczy, krok 4).")

    work = tempfile.mkdtemp(prefix="asc-")
    try:
        key_path = os.path.join(work, "AuthKey.p8")
        try:
            write_key(key_path, env["ASC_KEY_P8"])
            token = make_jwt(key_path, key_id, issuer_id)
        except ValueError:
            report.error("Sekret ASC_KEY_P8 nie jest poprawnym kluczem. Wklej całą treść pliku AuthKey_….p8, "
                         "razem z liniami BEGIN PRIVATE KEY i END PRIVATE KEY (kroki 4 i 6: %s)." % GUIDE)
            return 1
    finally:
        shutil.rmtree(work, ignore_errors=True)

    client = client_factory(token) if client_factory else Client(token)

    status, body = client.get("/v1/apps", {"filter[bundleId]": bundle_id, "fields[apps]": "bundleId,name",
                                           "limit": "50"})
    if status == 401:
        report.error("App Store Connect odrzucił klucz (401). ASC_KEY_ID, ASC_ISSUER_ID i ASC_KEY_P8 muszą pochodzić "
                     "z tego samego, nieunieważnionego klucza zespołu (krok 4: %s)." % GUIDE)
        return 1
    if status == 403:
        detail = api_error_detail(body)
        report.error("Klucz nie ma wymaganych uprawnień (403). Utwórz klucz zespołu z rolą Admin i sprawdź, czy "
                     "na koncie nie czeka umowa do zaakceptowania (krok 4: %s).%s"
                     % (GUIDE, " Apple: " + detail if detail else ""))
        return 1
    if status == 200:
        apps = [item for item in (body or {}).get("data", [])
                if (item.get("attributes") or {}).get("bundleId") == bundle_id]
        if not apps:
            report.error("W App Store Connect nie ma aplikacji o identyfikatorze %s. Utwórz ją: Apps → + → New App "
                         "(krok 3: %s)." % (bundle_id, GUIDE))
            return 1
        report.info("Aplikacja w App Store Connect: %s (%s)"
                    % ((apps[0].get("attributes") or {}).get("name", "?"), bundle_id))
    else:
        report.warning("Nie udało się sprawdzić aplikacji w App Store Connect (odpowiedź %s) — próbuję dalej."
                       % (status or "brak"))

    status, body = client.get("/v1/devices", {"filter[platform]": "IOS", "filter[status]": "ENABLED", "limit": "1"})
    if status == 200 and not (body or {}).get("data"):
        report.warning("Na koncie nie ma żadnego zarejestrowanego urządzenia. Podpis deweloperski (używany przy "
                       "archiwizacji) wymaga co najmniej jednego — dodaj iPhone'a w developer.apple.com → Devices "
                       "(krok 2: %s)." % GUIDE)
    elif status == 200:
        report.info("Zarejestrowane urządzenia: są")
    else:
        report.warning("Nie udało się sprawdzić listy urządzeń (odpowiedź %s)." % (status or "brak"))

    report.info("Test wstępny zakończony — można budować.")
    return 0


# ---------------------------------------------------------------------------------------------------------
# Sprzątanie certyfikatu z runnera

def normalize_serial(serial):
    return (serial or "").replace(":", "").strip().upper().lstrip("0")


def parse_identities(text):
    """Skróty SHA-1 tożsamości „Apple Development” z wyniku `security find-identity -p codesigning`."""
    found = set()
    for match in re.finditer(r"^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+\"([^\"]*)\"", text, re.M):
        name = match.group(2)
        if name.startswith("Apple Development") or name.startswith("iPhone Developer"):
            found.add(match.group(1).upper())
    return found


def parse_certificates(text):
    """Pary (skrót SHA-1, PEM) z wyniku `security find-certificate -a -Z -p`."""
    pairs = []
    current_hash = None
    block = None
    for line in text.splitlines():
        match = re.match(r"^SHA-1 hash:\s*([0-9A-Fa-f]{40})\s*$", line)
        if match:
            current_hash = match.group(1).upper()
            continue
        if line.startswith("-----BEGIN CERTIFICATE-----"):
            block = [line]
            continue
        if block is not None:
            block.append(line)
            if line.startswith("-----END CERTIFICATE-----"):
                if current_hash:
                    pairs.append((current_hash, "\n".join(block) + "\n"))
                block = None
                current_hash = None
    return pairs


def certificates_to_revoke(api_certificates, runner_serials):
    """Identyfikatory certyfikatów deweloperskich z konta, których numer seryjny jest w pęku kluczy runnera."""
    wanted = {normalize_serial(serial) for serial in runner_serials if normalize_serial(serial)}
    result = []
    for item in api_certificates:
        attributes = item.get("attributes") or {}
        if attributes.get("certificateType") not in DEVELOPMENT_TYPES:
            continue
        if normalize_serial(attributes.get("serialNumber")) in wanted:
            result.append(item.get("id"))
    return [identifier for identifier in result if identifier]


def runner_serials():
    """Numery seryjne certyfikatów deweloperskich, do których ten runner ma klucz prywatny."""
    identities = subprocess.run(["security", "find-identity", "-p", "codesigning"],
                                capture_output=True, text=True, check=False).stdout
    hashes = parse_identities(identities)
    if not hashes:
        return []
    listing = subprocess.run(["security", "find-certificate", "-a", "-Z", "-p"],
                             capture_output=True, text=True, check=False).stdout
    serials = []
    for sha1, pem in parse_certificates(listing):
        if sha1 not in hashes:
            continue
        result = subprocess.run(["openssl", "x509", "-noout", "-serial"], input=pem,
                                capture_output=True, text=True, check=False)
        match = re.search(r"serial=([0-9A-Fa-f]+)", result.stdout)
        if match:
            serials.append(match.group(1))
    return serials


def revoke_runner_certs(env, report, client_factory=None, serials_provider=runner_serials):
    """Unieważnia wyłącznie certyfikaty deweloperskie utworzone na tym (jednorazowym) runnerze. Nigdy nie
    kończy się błędem — to sprzątanie, a nie warunek powodzenia wysyłki."""
    if env.get("GITHUB_ACTIONS") != "true" or env.get("RUNNER_ENVIRONMENT", "github-hosted") != "github-hosted":
        report.info("Sprzątanie certyfikatów działa tylko na jednorazowych runnerach GitHub — pomijam.")
        return 0
    if any(not (env.get(name) or "").strip() for name in ["ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8"]):
        report.info("Brak klucza API — pomijam sprzątanie certyfikatów.")
        return 0
    if shutil.which("security") is None and serials_provider is runner_serials:
        report.info("Brak pęku kluczy macOS — pomijam sprzątanie certyfikatów.")
        return 0
    serials = serials_provider()
    if not serials:
        report.info("Na runnerze nie powstał żaden certyfikat deweloperski — nic do sprzątania.")
        return 0

    work = tempfile.mkdtemp(prefix="asc-")
    try:
        key_path = os.path.join(work, "AuthKey.p8")
        try:
            write_key(key_path, env["ASC_KEY_P8"])
            token = make_jwt(key_path, env["ASC_KEY_ID"].strip(), env["ASC_ISSUER_ID"].strip())
        except ValueError:
            report.info("Nie udało się użyć klucza API — pomijam sprzątanie certyfikatów.")
            return 0
    finally:
        shutil.rmtree(work, ignore_errors=True)

    client = client_factory(token) if client_factory else Client(token)
    status, body = client.get("/v1/certificates", {"filter[certificateType]": "DEVELOPMENT,IOS_DEVELOPMENT",
                                                   "fields[certificates]": "serialNumber,certificateType",
                                                   "limit": "200"})
    if status != 200:
        report.warning("Nie udało się pobrać listy certyfikatów (odpowiedź %s). Certyfikat „Created via API” z tego "
                       "przebiegu można usunąć ręcznie w developer.apple.com → Certificates." % (status or "brak"))
        return 0
    revoked = 0
    for identifier in certificates_to_revoke((body or {}).get("data", []), serials):
        status, _ = client.delete("/v1/certificates/" + identifier)
        if status in (200, 204):
            revoked += 1
    report.info("Unieważnione certyfikaty deweloperskie z tego runnera: %d" % revoked)
    return 0


# ---------------------------------------------------------------------------------------------------------

def main(argv):
    command = argv[1] if len(argv) > 1 else ""
    report = Report()
    if command == "preflight":
        return preflight(dict(os.environ), report)
    if command == "write-key" and len(argv) == 3:
        try:
            write_key(argv[2], os.environ.get("ASC_KEY_P8", ""))
        except ValueError:
            report.error("Sekret ASC_KEY_P8 nie jest poprawnym kluczem .p8 (kroki 4 i 6: %s)." % GUIDE)
            return 1
        return 0
    if command == "revoke-runner-certs":
        return revoke_runner_certs(dict(os.environ), report)
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
