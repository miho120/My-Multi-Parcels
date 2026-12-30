#!/usr/bin/env python3
"""Mały klient App Store Connect API dla wysyłki do TestFlight (sam Python + polecenie openssl).

Użycie:
    python3 ci/ios/asc.py preflight            — tani test przed buildem (Linux): sekrety, klucz, rekord aplikacji
                                             i próba generalna podpisu (certyfikat + profile → kontrola → sprzątanie)
    python3 ci/ios/asc.py provision <katalog>  — przygotowuje certyfikat dystrybucyjny i profile App Store dla aplikacji
                                             i widżetu; zapisuje je w katalogu razem ze state.json i signing.env
    python3 ci/ios/asc.py cleanup <katalog>    — usuwa profile zapisane w state.json (i certyfikat, jeśli był jednorazowy)
    python3 ci/ios/asc.py write-key <ścieżka>  — zapisuje klucz .p8 z sekretu ASC_KEY_P8 (prawa 600)
    python3 ci/ios/asc.py crashes              — zapisy awarii przesłane z TestFlight (Linux): rodzaj wyjątku i ślad stosu

Podpisywaniem nie zarządza Xcode: certyfikat i profile powstają tutaj, przez publiczne API, a Xcode tylko
podpisuje nimi lokalnie. Dzięki temu całą część „Apple” da się sprawdzić na Linuksie, zanim ruszy runner macOS.

Certyfikat dystrybucyjny jest jeden i trwały: powstaje raz i leży w gałęzi ci-signing tego repozytorium, z kluczem
prywatnym zaszyfrowanym hasłem wyprowadzonym z sekretu ASC_KEY_P8. Apple wysyła maila przy każdym unieważnieniu
certyfikatu, więc nie tworzymy go i nie unieważniamy przy każdym przebiegu. Profile są jednorazowe.

Zmienne środowiskowe: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, APPLE_TEAM_ID, opcjonalnie APP_BUNDLE_ID,
APP_GROUP_ID, BUILD_NUMBER i SIGNING_STORE (write — wolno utworzyć i zapisać certyfikat; read — tylko odczyt;
puste — certyfikat jednorazowy, unieważniany po przebiegu). Skrypt nigdy nie wypisuje wartości sekretów.
"""

import base64
import calendar
import datetime
import email.utils
import hashlib
import hmac
import json
import os
from pathlib import Path
import plistlib
import re
import shlex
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
DEFAULT_GROUP_ID = "group.com.miho120.MyMultiParcels"
REQUIRED = ["ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8", "APPLE_TEAM_ID"]
GUIDE = "README → „TestFlight z CI”"
# Profile tworzone przez CI mają ten prefiks — po nim rozpoznajemy pozostałości po przerwanych przebiegach.
PROFILE_PREFIX = "MMP CI"
STALE_AFTER = 2 * 3600
GROUPS_ENTITLEMENT = "com.apple.security.application-groups"
KVS_ENTITLEMENT = "com.apple.developer.ubiquity-kvstore-identifier"
# Uprawnienia CarPlay (kategorie przyznawane przez Apple na wniosek): com.apple.developer.carplay-driving-task itd.
CARPLAY_PREFIX = "com.apple.developer.carplay-"
DISTRIBUTION_TYPES = {"DISTRIBUTION", "IOS_DISTRIBUTION"}
ROOT = str(Path(__file__).resolve().parents[2])
APP_ENTITLEMENTS = os.path.join(ROOT, "ios", "Config", "MyMultiParcels.entitlements")
# Trwały certyfikat dystrybucyjny: gałąź z jednym commitem i trzema plikami (plus opis).
SIGNING_BRANCH = "ci-signing"
STORE_META = "meta.json"
STORE_CERT = "dist.cer"
STORE_KEY = "dist.key.pem"
# Certyfikat jest ważny rok; wymieniamy go, gdy zostaje mniej niż 30 dni.
RENEW_BEFORE = 30 * 86400
GONE = (200, 204, 404)

# Limity czasu. Zawieszone połączenie albo polecenie ma skończyć się czytelnym błędem, a nie limitem całego
# zadania, po którym w logu nie zostaje nic.
API_TIMEOUT = 30
TOOL_TIMEOUT = 60
TIMED_OUT = 124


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


def run_tool(arguments, data=None, env=None, timeout=TOOL_TIMEOUT):
    """Uruchamia git albo openssl z limitem czasu i bez dostępu do wejścia tego procesu (polecenie, które
    o coś pyta, dostaje koniec danych zamiast czekać). Przekroczenie limitu daje kod 124, jak polecenie timeout.
    Rzuca OSError, gdy narzędzia nie ma."""
    options = {"input": data} if data is not None else {"stdin": subprocess.DEVNULL}
    try:
        return subprocess.run(arguments, capture_output=True, check=False, env=env, timeout=timeout, **options)
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(arguments, TIMED_OUT, b"", b"")


def sign_es256(key_path, message):
    result = run_tool(["openssl", "dgst", "-sha256", "-sign", key_path], data=message)
    if result.returncode != 0 or not result.stdout:
        raise ValueError("openssl nie potrafi podpisać tym kluczem")
    return der_to_raw(result.stdout)


def make_jwt(key_path, key_id, issuer_id, now=None, lifetime=900, backdate=60):
    """Token dla App Store Connect API. Czas wystawienia jest cofnięty o minutę: zegar runnera bywa odrobinę
    do przodu, a Apple odrzuca tokeny „z przyszłości”. Apple dopuszcza ważność do 20 minut."""
    issued = int(now if now is not None else time.time()) - backdate
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {"iss": issuer_id, "iat": issued, "exp": issued + lifetime, "aud": "appstoreconnect-v1"}
    signing_input = "%s.%s" % (b64url(json.dumps(header, separators=(",", ":")).encode()),
                               b64url(json.dumps(payload, separators=(",", ":")).encode()))
    return "%s.%s" % (signing_input, b64url(sign_es256(key_path, signing_input.encode("ascii"))))


def make_client(env, client_factory=None):
    """Klient z tokenem z sekretów. Rzuca ValueError, gdy sekret ASC_KEY_P8 nie jest kluczem."""
    work = tempfile.mkdtemp(prefix="asc-")
    try:
        key_path = os.path.join(work, "AuthKey.p8")
        write_key(key_path, env.get("ASC_KEY_P8", ""))
        token = make_jwt(key_path, (env.get("ASC_KEY_ID") or "").strip(), (env.get("ASC_ISSUER_ID") or "").strip())
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return client_factory(token) if client_factory else Client(token)


# ---------------------------------------------------------------------------------------------------------
# HTTP

class Client:
    """Żądania do App Store Connect API. Zwraca (status, treść JSON albo None); status 0 = błąd sieci."""

    def __init__(self, token, base=API, timeout=API_TIMEOUT, sleep=time.sleep, log=None):
        self.token = token
        self.base = base
        self.timeout = timeout
        self.sleep = sleep
        self.log = log or (lambda message: print(message, file=sys.stderr, flush=True))
        self.clock_offset = None    # zegar tej maszyny minus zegar Apple, w sekundach (z nagłówka Date)

    def request(self, method, path, params=None, body=None):
        url = self.base + path
        if params:
            url += "?" + urllib.parse.urlencode(params)
        data = json.dumps(body).encode("utf-8") if body is not None else None
        attempts = 3
        for attempt in range(attempts):
            status, parsed = self._once(method, url, data)
            # 429/503: żądanie nie zostało przyjęte — można ponowić każde. Błąd sieci i 5xx ponawiamy tylko
            # dla żądań, których powtórzenie niczego nie zdubluje.
            again = status in (429, 503) or (method in ("GET", "DELETE") and (status == 0 or status >= 500))
            if status == 0 or again:
                # Sama ścieżka, bez parametrów: w logu widać, na którym żądaniu Apple nie odpowiada.
                self.log("App Store Connect: %s na %s %s (próba %d z %d)"
                         % ("brak odpowiedzi w %d s" % self.timeout if status == 0 else "odpowiedź %d" % status,
                            method, path, attempt + 1, attempts if again else attempt + 1))
            if not again or attempt == attempts - 1:
                return status, parsed
            self.sleep(2 * (attempt + 1))
        return status, parsed

    def _once(self, method, url, data):
        request = urllib.request.Request(url, data=data, method=method)
        request.add_header("Authorization", "Bearer " + self.token)
        request.add_header("Accept", "application/json")
        if data is not None:
            request.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(request, timeout=self.timeout) as response:
                self._note_clock(response.headers)
                return response.status, parse_json(response.read())
        except urllib.error.HTTPError as error:
            self._note_clock(error.headers)
            return error.code, parse_json(error.read())
        except Exception:  # noqa: BLE001 — sieć, DNS, TLS: wszystko traktujemy jako „nie udało się”
            return 0, None

    def _note_clock(self, headers):
        if self.clock_offset is None and headers is not None:
            self.clock_offset = clock_offset(headers.get("Date"), time.time())

    def get(self, path, params=None):
        return self.request("GET", path, params)

    def post(self, path, body):
        return self.request("POST", path, body=body)

    def delete(self, path):
        return self.request("DELETE", path)


def clock_offset(date_header, now):
    """O ile sekund zegar tej maszyny wyprzedza zegar serwera (ujemne: spóźnia się); None, gdy nie wiadomo."""
    try:
        return int(round(now - email.utils.parsedate_to_datetime(date_header).timestamp()))
    except Exception:  # noqa: BLE001
        return None


def report_clock(client, report):
    """Narzędzia Apple (altool, xcodebuild) same tworzą tokeny z bieżącym czasem — rozjechany zegar runnera
    kończy się u nich odmową logowania. Nasz klient ma zapas, więc tylko on wie, że coś jest nie tak."""
    offset = getattr(client, "clock_offset", None)
    if offset is None:
        return
    if abs(offset) > 30:
        report.warning("Zegar runnera różni się od zegara Apple o %+d s — narzędzia Apple mogą odrzucać logowanie "
                       "kluczem API." % offset)
    else:
        report.info("Zegar runnera względem serwerów Apple: %+d s." % offset)


def parse_json(data):
    try:
        return json.loads(data.decode("utf-8")) if data else None
    except Exception:  # noqa: BLE001
        return None


def api_error_detail(body):
    """Pierwszy komunikat błędu z odpowiedzi API (opis po angielsku od Apple, bez danych wrażliwych)."""
    try:
        first = (body or {}).get("errors", [])[0]
        return " ".join(part for part in [first.get("title"), first.get("detail")] if part)[:400]
    except Exception:  # noqa: BLE001
        return ""


def failure(what, status, body):
    detail = api_error_detail(body)
    return "%s (odpowiedź %s).%s" % (what, status or "brak — błąd sieci", " Apple: " + detail if detail else "")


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
            print("::%s::%s" % (kind, escaped), file=self.stream, flush=True)
        else:
            print("%s: %s" % (label, message), file=self.stream, flush=True)

    def error(self, message):
        self.errors.append(message)
        self._emit("error", "BŁĄD", message)

    def warning(self, message):
        self.warnings.append(message)
        self._emit("warning", "UWAGA", message)

    def notice(self, message):
        """Informacja, którą warto widzieć przy przebiegu bez otwierania logu."""
        self._emit("notice", "INFO", message)

    def info(self, message):
        # Od razu, nie na końcu: gdy przebieg zostanie ucięty, w logu widać, dokąd doszedł.
        print(message, file=self.stream, flush=True)


# ---------------------------------------------------------------------------------------------------------
# Certyfikat i profile

class ProvisionError(Exception):
    """Błąd z gotowym komunikatem dla człowieka."""


def identifiers(env):
    bundle_id = (env.get("APP_BUNDLE_ID") or "").strip() or DEFAULT_BUNDLE_ID
    group_id = (env.get("APP_GROUP_ID") or "").strip() or DEFAULT_GROUP_ID
    return bundle_id, bundle_id + ".Widget", group_id


def group_help(group_id, bundle_id, widget_id):
    return ("Apple nie pozwala przypisać grupy aplikacji przez API — zrób to raz ręcznie w developer.apple.com → "
            "Certificates, IDs & Profiles → Identifiers: 1) filtr „App Groups” → + → identyfikator %s; "
            "2) %s → App Groups → Configure → zaznacz grupę → Save; 3) to samo dla %s. "
            "Potem uruchom workflow ponownie (krok 2: %s)." % (group_id, bundle_id, widget_id, GUIDE))


def find_bundle_id(client, identifier):
    status, body = client.get("/v1/bundleIds", {"filter[identifier]": identifier,
                                                "fields[bundleIds]": "identifier,name,platform", "limit": "200"})
    if status != 200:
        raise ProvisionError(failure("Nie udało się pobrać identyfikatorów aplikacji", status, body))
    for item in (body or {}).get("data", []):
        # Filtr Apple dopasowuje też identyfikatory dłuższe (np. „….Widget”), więc porównujemy dokładnie.
        if (item.get("attributes") or {}).get("identifier") == identifier:
            return item.get("id")
    return None


def ensure_bundle_id(client, identifier, name, report):
    found = find_bundle_id(client, identifier)
    if found:
        return found
    status, body = client.post("/v1/bundleIds", {"data": {
        "type": "bundleIds", "attributes": {"identifier": identifier, "name": name, "platform": "IOS"}}})
    if status not in (200, 201):
        raise ProvisionError(failure("Nie udało się zarejestrować identyfikatora %s" % identifier, status, body))
    report.info("Zarejestrowano identyfikator %s" % identifier)
    return ((body or {}).get("data") or {}).get("id")


def ensure_capabilities(client, resource_id, identifier, wanted, report):
    status, body = client.get("/v1/bundleIds/%s/bundleIdCapabilities" % resource_id)
    if status != 200:
        raise ProvisionError(failure("Nie udało się pobrać uprawnień identyfikatora %s" % identifier, status, body))
    present = {(item.get("attributes") or {}).get("capabilityType") for item in (body or {}).get("data", [])}
    for capability, settings in wanted:
        if capability in present:
            continue
        status, body = client.post("/v1/bundleIdCapabilities", {"data": {
            "type": "bundleIdCapabilities",
            "attributes": {"capabilityType": capability, "settings": settings},
            "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": resource_id}}}}})
        if status not in (200, 201):
            raise ProvisionError(failure("Nie udało się włączyć uprawnienia %s dla %s" % (capability, identifier),
                                         status, body))
        report.info("Włączono uprawnienie %s dla %s" % (capability, identifier))


def create_certificate(client, directory):
    """Nowy klucz RSA i certyfikat „Apple Distribution” w katalogu (dist.key, dist.cer). Zwraca (id, data ważności)."""
    key_path = os.path.join(directory, "dist.key")
    csr_path = os.path.join(directory, "dist.csr")
    result = run_tool(["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", key_path,
                       "-out", csr_path, "-subj", "/CN=My Multi Parcels CI"])
    if result.returncode != 0 or not os.path.exists(csr_path):
        raise ProvisionError("openssl nie utworzył żądania certyfikatu (CSR).")
    os.chmod(key_path, 0o600)
    with open(csr_path, encoding="ascii") as handle:
        csr = handle.read()
    os.remove(csr_path)
    status, body = client.post("/v1/certificates", {"data": {
        "type": "certificates", "attributes": {"certificateType": "DISTRIBUTION", "csrContent": csr}}})
    if status == 403:
        raise ProvisionError(failure("Klucz API nie może tworzyć certyfikatów dystrybucyjnych — potrzebny jest "
                                     "klucz zespołu z rolą Admin (krok 4: %s)" % GUIDE, status, body))
    if status == 409:
        raise ProvisionError(failure("Apple odmówił utworzenia certyfikatu dystrybucyjnego — najczęściej konto ma "
                                     "już komplet (3) takich certyfikatów. Usuń nieużywany w developer.apple.com → "
                                     "Certificates", status, body))
    if status not in (200, 201):
        raise ProvisionError(failure("Nie udało się utworzyć certyfikatu dystrybucyjnego", status, body))
    data = (body or {}).get("data") or {}
    try:
        content = base64.b64decode((data.get("attributes") or {})["certificateContent"])
    except Exception as error:  # noqa: BLE001
        raise ProvisionError("Apple zwrócił certyfikat w nieoczekiwanej postaci.") from error
    with open(os.path.join(directory, "dist.cer"), "wb") as handle:
        handle.write(content)
    return data.get("id"), (data.get("attributes") or {}).get("expirationDate")


# ---------------------------------------------------------------------------------------------------------
# Trwały certyfikat: zapis w gałęzi ci-signing

class StoreError(Exception):
    """Gałęzi z zapisanym certyfikatem nie da się odczytać albo zapisać (sieć, uprawnienia)."""


def signing_passphrase(env):
    """Hasło do zapisanego klucza certyfikatu: skrót z sekretu ASC_KEY_P8. Nigdzie go nie zapisujemy. Kto zna ten
    sekret, i tak może tworzyć certyfikaty na koncie — zaszyfrowany plik nie daje więc nikomu nowych możliwości.
    Rzuca ValueError, gdy sekret nie jest kluczem."""
    pem = normalize_key(env.get("ASC_KEY_P8", ""))
    der = base64.b64decode(re.sub(r"-----[^-]+-----|\s+", "", pem))
    return hmac.new(der, b"My Multi Parcels CI signing key v1", hashlib.sha256).hexdigest()


def run_openssl(arguments, data=None, passphrase=None, tool="openssl"):
    """Wynik polecenia openssl albo None, gdy narzędzia nie ma. Hasło idzie przez środowisko, nie przez argumenty."""
    environment = dict(os.environ)
    if passphrase is not None:
        environment["MMP_SIGNING_PASS"] = passphrase
    try:
        return run_tool([tool] + arguments, data=data, env=environment)
    except OSError:
        return None


def encrypt_key(key_path, passphrase):
    """Klucz prywatny jako zaszyfrowany PKCS#8 (PBKDF2 + AES-256-CBC), w postaci PEM. Hasło ma 256 bitów
    losowości, więc domyślna liczba iteracji wystarcza — i czyta to każda wersja openssl."""
    result = run_openssl(["pkcs8", "-topk8", "-v2", "aes-256-cbc", "-in", key_path,
                          "-passout", "env:MMP_SIGNING_PASS"], passphrase=passphrase)
    if result is None or result.returncode != 0 or b"BEGIN ENCRYPTED PRIVATE KEY" not in result.stdout:
        raise StoreError("openssl nie zaszyfrował klucza certyfikatu")
    return result.stdout


def decrypt_key(encrypted, out_path, passphrase):
    """Odszyfrowuje zapisany klucz do pliku (prawa 600). False = złe hasło albo uszkodzony plik.
    Na macOS są dwa openssl (Homebrew i systemowy LibreSSL) — próbujemy obu."""
    for tool in ("openssl", "/usr/bin/openssl"):
        result = run_openssl(["pkey", "-passin", "env:MMP_SIGNING_PASS"], data=encrypted, passphrase=passphrase,
                             tool=tool)
        if result is None or result.returncode != 0:
            continue
        if b"PRIVATE KEY-----" not in result.stdout or b"ENCRYPTED" in result.stdout:
            continue
        if os.path.exists(out_path):
            os.remove(out_path)
        descriptor = os.open(out_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(descriptor, "wb") as handle:
            handle.write(result.stdout)
        return True
    return False


def key_matches_certificate(key_path, certificate):
    """Czy klucz prywatny z pliku należy do certyfikatu (DER)? Porównujemy klucze publiczne."""
    from_key = run_openssl(["pkey", "-in", key_path, "-pubout"])
    from_certificate = run_openssl(["x509", "-inform", "DER", "-noout", "-pubkey"], data=certificate)
    if from_key is None or from_certificate is None or from_key.returncode != 0 or from_certificate.returncode != 0:
        return False
    compact = [re.sub(rb"\s+", b"", result.stdout) for result in (from_key, from_certificate)]
    return b"PUBLICKEY" in compact[0] and compact[0] == compact[1]


class Store:
    """Zapisany certyfikat: osobna gałąź tego repozytorium, zawsze z jednym commitem (bez historii).
    Korzysta z poświadczeń, które w repozytorium zostawia actions/checkout."""

    def __init__(self, repo, writable, remote="origin", branch=SIGNING_BRANCH):
        self.repo = repo
        self.writable = writable
        self.remote = remote
        self.branch = branch

    def _git(self, arguments, data=None):
        environment = dict(os.environ)
        environment.update({"GIT_AUTHOR_NAME": "github-actions[bot]", "GIT_COMMITTER_NAME": "github-actions[bot]",
                            "GIT_AUTHOR_EMAIL": "41898282+github-actions[bot]@users.noreply.github.com",
                            "GIT_COMMITTER_EMAIL": "41898282+github-actions[bot]@users.noreply.github.com",
                            "GIT_TERMINAL_PROMPT": "0"})
        try:
            result = run_tool(["git", "-C", self.repo] + arguments, data=data, env=environment)
        except OSError as error:
            raise StoreError("brak polecenia git") from error
        if result.returncode == TIMED_OUT:
            raise StoreError("git %s nie odpowiedział w %d s" % (arguments[0], TOOL_TIMEOUT))
        return result

    def _must(self, arguments, what, data=None):
        result = self._git(arguments, data)
        if result.returncode != 0:
            raise StoreError("%s (git zakończył się kodem %d)" % (what, result.returncode))
        return result.stdout

    def read(self):
        """Pliki z gałęzi jako {nazwa: bajty}; pusty słownik, gdy gałęzi jeszcze nie ma. Rzuca StoreError."""
        reference = "refs/heads/" + self.branch
        listed = self._git(["ls-remote", "--exit-code", self.remote, reference])
        if listed.returncode == 2:
            return {}
        if listed.returncode != 0:
            raise StoreError("nie udało się sprawdzić gałęzi %s (git zakończył się kodem %d)"
                             % (self.branch, listed.returncode))
        self._must(["fetch", "--quiet", "--no-tags", "--depth=1", self.remote, reference],
                   "nie udało się pobrać gałęzi %s" % self.branch)
        files = {}
        for name in (STORE_META, STORE_CERT, STORE_KEY):
            shown = self._git(["show", "FETCH_HEAD:" + name])
            if shown.returncode == 0:
                files[name] = shown.stdout
        return files

    def write(self, files, message):
        """Zastępuje gałąź jednym commitem z podanymi plikami. Rzuca StoreError."""
        entries = []
        for name in sorted(files):
            blob = self._must(["hash-object", "-w", "--stdin"], "nie udało się zapisać pliku %s" % name, files[name])
            entries.append("100644 blob %s\t%s\n" % (blob.decode("ascii").strip(), name))
        tree = self._must(["mktree"], "nie udało się złożyć zapisu", "".join(entries).encode("utf-8"))
        commit = self._must(["commit-tree", tree.decode("ascii").strip(), "-m", message],
                            "nie udało się utworzyć commita")
        self._must(["push", "--quiet", "--force", self.remote,
                    "%s:refs/heads/%s" % (commit.decode("ascii").strip(), self.branch)],
                   "nie udało się wypchnąć gałęzi %s — zadanie potrzebuje uprawnienia contents: write" % self.branch)


def make_store(env):
    """Magazyn certyfikatu według zmiennej SIGNING_STORE (write / read); bez niej — brak (certyfikat jednorazowy)."""
    mode = (env.get("SIGNING_STORE") or "").strip().lower()
    if mode not in ("read", "write"):
        return None
    return Store(ROOT, writable=(mode == "write"))


STORE_README = """# Certyfikat do podpisu builda dla TestFlight

Tę gałąź zapisuje workflow „TestFlight” (ci/ios/asc.py). Nie edytuj jej ręcznie.

- `dist.cer` — certyfikat „Apple Distribution” (część publiczna),
- `dist.key.pem` — jego klucz prywatny, zaszyfrowany (PKCS#8, AES-256). Hasło jest wyprowadzane z sekretu
  `ASC_KEY_P8` w trakcie przebiegu i nigdzie nie jest zapisane,
- `meta.json` — identyfikator certyfikatu w App Store Connect i data ważności.

Dzięki temu CI nie tworzy i nie unieważnia certyfikatu przy każdej wysyłce (Apple wysyła maila przy każdym
unieważnieniu). Żeby zacząć od zera: usuń tę gałąź i certyfikat w developer.apple.com → Certificates.
"""

REPLACED = {"revoked": "Apple nie zna już zapisanego certyfikatu", "expiring": "kończy się jego ważność",
            "key": "zapisanego klucza nie da się odszyfrować tym kluczem API"}


def stored_certificate(client, files, passphrase, directory, now=None):
    """Sprawdza zapisany certyfikat. Zwraca (id, powód). Powód None: nadaje się, a dist.cer i dist.key leżą już
    w katalogu. Inaczej powód to „missing”, „revoked”, „expiring” albo „key”, a id (jeśli jest) wskazuje stary
    certyfikat do unieważnienia po wymianie. Rzuca ProvisionError, gdy Apple nie odpowiada — brak odpowiedzi to
    nie powód, żeby wymieniać certyfikat."""
    try:
        certificate_id = json.loads(files[STORE_META].decode("utf-8"))["certificateId"]
        encrypted = files[STORE_KEY]
    except Exception:  # noqa: BLE001 — brak albo uszkodzony zapis znaczy to samo: zaczynamy od nowa
        return None, "missing"
    if not isinstance(certificate_id, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", certificate_id):
        return None, "missing"
    status, body = client.get("/v1/certificates/%s" % certificate_id)
    if status == 404:
        return None, "revoked"
    if status != 200:
        raise ProvisionError(failure("Nie udało się sprawdzić zapisanego certyfikatu dystrybucyjnego", status, body))
    attributes = ((body or {}).get("data") or {}).get("attributes") or {}
    if attributes.get("certificateType") not in DISTRIBUTION_TYPES:
        # Zapis wskazuje coś, co nie jest certyfikatem dystrybucyjnym — nie nasz, więc go nie ruszamy.
        return None, "missing"
    try:
        content = base64.b64decode(attributes["certificateContent"])
    except Exception as error:  # noqa: BLE001
        raise ProvisionError("Apple zwrócił zapisany certyfikat w nieoczekiwanej postaci.") from error
    expires = parse_date(attributes.get("expirationDate"))
    now = now if now is not None else time.time()
    if expires is not None and expires - now < RENEW_BEFORE:
        return certificate_id, "expiring"
    key_path = os.path.join(directory, "dist.key")
    if not decrypt_key(encrypted, key_path, passphrase) or not key_matches_certificate(key_path, content):
        if os.path.exists(key_path):
            os.remove(key_path)
        return certificate_id, "key"
    with open(os.path.join(directory, "dist.cer"), "wb") as handle:
        handle.write(content)
    return certificate_id, None


def ensure_certificate(env, report, directory, client, store, now=None):
    """Certyfikat do podpisu w katalogu (dist.cer + dist.key). Zwraca (id, czy jednorazowy).
    Jednorazowy = utworzony tylko dla tego przebiegu i do unieważnienia po nim (Apple wyśle o tym maila)."""
    if store is None:
        return create_certificate(client, directory)[0], True
    disposable = "Ten przebieg użyje certyfikatu jednorazowego — Apple wyśle maila o jego unieważnieniu."
    try:
        passphrase = signing_passphrase(env)
        files = store.read()
    except (StoreError, ValueError) as error:
        if store.writable:
            raise ProvisionError("Zapisany certyfikat dystrybucyjny (gałąź %s): %s." % (store.branch, error)) from error
        report.warning("Zapisany certyfikat dystrybucyjny (gałąź %s): %s. %s" % (store.branch, error, disposable))
        return create_certificate(client, directory)[0], True
    old_id, reason = stored_certificate(client, files, passphrase, directory, now)
    if reason is None:
        report.info("Certyfikat dystrybucyjny: z zapisu w gałęzi %s (bez tworzenia nowego)." % store.branch)
        return old_id, False
    if not store.writable:
        report.warning("Zapisany certyfikat dystrybucyjny nie nadaje się do użycia (%s). %s Następny test wstępny "
                       "zapisze nowy." % (REPLACED.get(reason, "brak zapisu w gałęzi %s" % store.branch), disposable))
        return create_certificate(client, directory)[0], True

    new_id, expiration = create_certificate(client, directory)
    try:
        with open(os.path.join(directory, "dist.cer"), "rb") as handle:
            certificate = handle.read()
        meta = {"version": 1, "certificateId": new_id, "expirationDate": expiration,
                "createdAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now))}
        store.write({STORE_META: (json.dumps(meta, indent=1) + "\n").encode("utf-8"), STORE_CERT: certificate,
                     STORE_KEY: encrypt_key(os.path.join(directory, "dist.key"), passphrase),
                     "README.md": STORE_README.encode("utf-8")},
                    "Certyfikat dystrybucyjny dla CI (%s)" % time.strftime("%Y-%m-%d", time.gmtime(now)))
    except (StoreError, OSError) as error:
        # Certyfikat, którego nie umiemy zapisać, byłby do wyrzucenia przy następnym przebiegu — cofamy go od razu.
        status, _ = client.delete("/v1/certificates/%s" % new_id)
        raise ProvisionError("Nowego certyfikatu dystrybucyjnego nie udało się zapisać: %s. %s"
                             % (error, "Certyfikat został cofnięty." if status in GONE else
                                "Usuń go ręcznie: developer.apple.com → Certificates.")) from error
    report.info("Nowy certyfikat dystrybucyjny zapisany w gałęzi %s — kolejne przebiegi użyją go ponownie." % store.branch)
    if old_id:
        status, _ = client.delete("/v1/certificates/%s" % old_id)
        if status in GONE:
            report.info("Poprzedni certyfikat unieważniony (%s) — Apple wyśle o tym jednego maila."
                        % REPLACED.get(reason, reason))
        else:
            report.warning("Poprzedniego certyfikatu nie udało się unieważnić. Usuń go ręcznie: developer.apple.com → "
                           "Certificates.")
    return new_id, False


def create_profile(client, name, bundle_resource_id, certificate_id):
    status, body = client.post("/v1/profiles", {"data": {
        "type": "profiles",
        "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": bundle_resource_id}},
            "certificates": {"data": [{"type": "certificates", "id": certificate_id}]}}}})
    if status not in (200, 201):
        raise ProvisionError(failure("Nie udało się utworzyć profilu „%s”" % name, status, body))
    data = (body or {}).get("data") or {}
    attributes = data.get("attributes") or {}
    try:
        content = base64.b64decode(attributes["profileContent"])
    except Exception as error:  # noqa: BLE001
        raise ProvisionError("Apple zwrócił profil „%s” w nieoczekiwanej postaci." % name) from error
    return data.get("id"), attributes.get("uuid") or "", content


def profile_plist(content):
    """Treść profilu: plist osadzony w podpisanym pliku .mobileprovision."""
    start = content.find(b"<?xml")
    end = content.find(b"</plist>")
    if start < 0 or end < start:
        raise ValueError("to nie jest profil")
    return plistlib.loads(content[start:end + len(b"</plist>")])


def profile_problems(plist, group_id, needs_kvs, team_id):
    """Czego brakuje w profilu: „group”, „kvs”, „team”."""
    problems = []
    entitlements = plist.get("Entitlements") or {}
    groups = entitlements.get(GROUPS_ENTITLEMENT) or []
    if isinstance(groups, str):
        groups = [groups]
    if group_id not in groups:
        problems.append("group")
    if needs_kvs and KVS_ENTITLEMENT not in entitlements:
        problems.append("kvs")
    teams = plist.get("TeamIdentifier") or []
    if team_id and teams and team_id not in teams:
        problems.append("team")
    return problems


def carplay_keys(entitlements):
    """Uprawnienia CarPlay włączone w słowniku uprawnień (pliku aplikacji albo profilu)."""
    return sorted(key for key, value in (entitlements or {}).items()
                  if key.startswith(CARPLAY_PREFIX) and value is True)


def declared_entitlements(path=None):
    """Uprawnienia, o które prosi aplikacja (ios/Config/MyMultiParcels.entitlements); brak pliku to brak uprawnień."""
    try:
        with open(path or APP_ENTITLEMENTS, "rb") as handle:
            return plistlib.load(handle)
    except Exception:  # noqa: BLE001
        return {}


def carplay_status(profile, declared):
    """Porównuje uprawnienia CarPlay aplikacji z profilem: (wspólne, brakujące w profilu, dodatkowe w profilu)."""
    wanted = carplay_keys(declared)
    granted = carplay_keys((profile or {}).get("Entitlements"))
    return ([key for key in wanted if key in granted], [key for key in wanted if key not in granted],
            [key for key in granted if key not in wanted])


def carplay_help(missing, extra, bundle_id):
    """Co zrobić, gdy profil nie ma uprawnienia CarPlay, o które prosi aplikacja."""
    text = ("Profil aplikacji nie ma uprawnienia CarPlay (%s), więc ten build powstanie bez aplikacji na ekranie "
            "samochodu. Włącz je raz w developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → %s: "
            "zaznacz przyznane uprawnienie CarPlay (lista Capabilities albo zakładka Additional Capabilities), kliknij "
            "Save i uruchom workflow ponownie (docs/CARPLAY.md)."
            % (", ".join(missing), bundle_id))
    if extra:
        text += (" Profil ma za to: %s — jeśli Apple przyznał inną kategorię, trzeba zmienić klucz w "
                 "ios/Config/MyMultiParcels.entitlements." % ", ".join(extra))
    return text


def save_state(directory, state):
    path = os.path.join(directory, "state.json")
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(state, handle, indent=1)
    os.chmod(path, 0o600)


def load_state(directory):
    try:
        with open(os.path.join(directory, "state.json"), encoding="utf-8") as handle:
            return json.load(handle)
    except Exception:  # noqa: BLE001 — brak pliku znaczy: nic nie powstało
        return {}


def provision(env, report, directory, client, label=None, store=None):
    """Przygotowuje komplet do podpisu i zapisuje go w katalogu. Każdy zasób utworzony na czas przebiegu trafia
    od razu do state.json, żeby sprzątanie zadziałało także po błędzie w połowie. Rzuca ProvisionError."""
    bundle_id, widget_id, group_id = identifiers(env)
    team_id = (env.get("APPLE_TEAM_ID") or "").strip()
    label = label or (env.get("BUILD_NUMBER") or "").strip() or time.strftime("%y%m%d%H%M%S", time.gmtime())
    os.makedirs(directory, mode=0o700, exist_ok=True)
    state = {"certificateId": None, "ownsCertificate": False, "profileIds": [], "profiles": {}}
    save_state(directory, state)

    app_resource = ensure_bundle_id(client, bundle_id, "My Multi Parcels", report)
    widget_resource = ensure_bundle_id(client, widget_id, "My Multi Parcels Widget", report)
    icloud = [{"key": "ICLOUD_VERSION", "options": [{"key": "XCODE_6"}]}]
    ensure_capabilities(client, app_resource, bundle_id, [("APP_GROUPS", []), ("ICLOUD", icloud), ("ASSOCIATED_DOMAINS", [])], report)
    ensure_capabilities(client, widget_resource, widget_id, [("APP_GROUPS", [])], report)

    state["certificateId"], state["ownsCertificate"] = ensure_certificate(env, report, directory, client, store)
    save_state(directory, state)

    plists = {}
    for role, resource, identifier in (("app", app_resource, bundle_id), ("widget", widget_resource, widget_id)):
        name = "%s %s %s" % (PROFILE_PREFIX, label, role)
        profile_id, uuid, content = create_profile(client, name, resource, state["certificateId"])
        state["profileIds"].append(profile_id)
        state["profiles"][role] = {"name": name, "uuid": uuid, "bundleId": identifier,
                                   "file": role + ".mobileprovision"}
        save_state(directory, state)
        with open(os.path.join(directory, role + ".mobileprovision"), "wb") as handle:
            handle.write(content)
        try:
            plists[role] = profile_plist(content)
        except Exception as error:  # noqa: BLE001
            raise ProvisionError("Profil „%s” ma nieoczekiwaną postać." % name) from error

    problems = {role: profile_problems(plists[role], group_id, role == "app", team_id) for role in plists}
    if any("team" in found for found in problems.values()):
        raise ProvisionError("Sekret APPLE_TEAM_ID nie zgadza się z zespołem, do którego należy klucz API "
                             "(krok 5: %s)." % GUIDE)
    without_group = [state["profiles"][role]["bundleId"] for role in ("app", "widget") if "group" in problems[role]]
    if without_group:
        raise ProvisionError("Grupa aplikacji %s nie jest przypisana do: %s. %s"
                             % (group_id, ", ".join(without_group), group_help(group_id, bundle_id, widget_id)))
    if "kvs" in problems["app"]:
        raise ProvisionError("Profil aplikacji nie ma uprawnienia iCloud (key-value storage). Włącz iCloud dla %s "
                             "w developer.apple.com → Identifiers i uruchom workflow ponownie." % bundle_id)

    # CarPlay: uprawnienie przyznaje Apple, a w profilu pojawia się dopiero po zaznaczeniu go przy identyfikatorze
    # aplikacji (API tego nie potrafi). Dopóki go nie ma, build powstaje bez niego — inaczej podpis by się nie udał.
    carplay_ready, carplay_missing, carplay_extra = carplay_status(plists["app"], declared_entitlements())
    state["carplay"] = {"ready": carplay_ready, "missing": carplay_missing}
    save_state(directory, state)

    lines = []
    for role in ("app", "widget"):
        entry = state["profiles"][role]
        prefix = role.upper()
        lines.append("%s_BUNDLE=%s" % (prefix, shlex.quote(entry["bundleId"])))
        lines.append("%s_PROFILE_NAME=%s" % (prefix, shlex.quote(entry["name"])))
        lines.append("%s_PROFILE_UUID=%s" % (prefix, shlex.quote(entry["uuid"])))
        lines.append("%s_PROFILE_FILE=%s" % (prefix, shlex.quote(os.path.join(directory, entry["file"]))))
    lines.append("CERT_FILE=%s" % shlex.quote(os.path.join(directory, "dist.cer")))
    lines.append("CERT_KEY=%s" % shlex.quote(os.path.join(directory, "dist.key")))
    lines.append("CARPLAY_READY=%s" % shlex.quote(" ".join(carplay_ready)))
    lines.append("CARPLAY_MISSING=%s" % shlex.quote(" ".join(carplay_missing)))
    with open(os.path.join(directory, "signing.env"), "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")
    report.info("Podpis: certyfikat dystrybucyjny i profile App Store gotowe (grupa aplikacji i iCloud w profilach).")
    if carplay_ready:
        report.notice("CarPlay: profil aplikacji ma uprawnienie %s — build będzie miał aplikację na ekranie samochodu."
                      % ", ".join(carplay_ready))
    if carplay_missing:
        report.warning(carplay_help(carplay_missing, carplay_extra, bundle_id))
    return state


def parse_date(text):
    match = re.match(r"(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)", text or "")
    if not match:
        return None
    return calendar.timegm(tuple(int(part) for part in match.groups()) + (0, 0, 0))


def cleanup_stale(client, report, now=None):
    """Pozostałości po przerwanych przebiegach: wyłącznie profile z naszym prefiksem starsze niż dwie godziny.
    Certyfikatów to sprzątanie nie dotyka — profile są przypięte do trwałego certyfikatu."""
    status, body = client.get("/v1/profiles", {"filter[profileType]": "IOS_APP_STORE",
                                               "fields[profiles]": "name,createdDate", "limit": "200"})
    if status != 200:
        return 0
    now = now if now is not None else time.time()
    removed = 0
    for item in (body or {}).get("data", []):
        attributes = item.get("attributes") or {}
        if not (attributes.get("name") or "").startswith(PROFILE_PREFIX + " "):
            continue
        created = parse_date(attributes.get("createdDate"))
        if created is None or now - created < STALE_AFTER:
            continue
        status, _ = client.delete("/v1/profiles/%s" % item.get("id"))
        if status in GONE:
            removed += 1
    if removed:
        report.info("Usunięte pozostałości po przerwanych przebiegach (profile „%s …”): %d" % (PROFILE_PREFIX, removed))
    return removed


def cleanup(report, directory, client, stale=True):
    """Usuwa to, co powstało na czas przebiegu i jest zapisane w state.json: profile, a certyfikat tylko wtedy,
    gdy był jednorazowy. Trwałego certyfikatu nie dotyka. Nigdy nie kończy się błędem: to sprzątanie, a nie
    warunek powodzenia."""
    state = load_state(directory)
    certificate_id = state.get("certificateId")
    if certificate_id and state.get("ownsCertificate"):
        status, _ = client.delete("/v1/certificates/%s" % certificate_id)
        if status in GONE:
            state["certificateId"] = None
            report.info("Jednorazowy certyfikat dystrybucyjny z tego przebiegu unieważniony.")
        else:
            report.warning("Nie udało się unieważnić jednorazowego certyfikatu z tego przebiegu. Usuń go ręcznie: "
                           "developer.apple.com → Certificates („Created via API”).")
    remaining = []
    for profile_id in state.get("profileIds") or []:
        status, _ = client.delete("/v1/profiles/%s" % profile_id)
        if status not in GONE:
            remaining.append(profile_id)
    if state:
        state["profileIds"] = remaining
        try:
            save_state(directory, state)
        except OSError:
            pass
    for name in ("dist.key", "dist.p12", "dist.csr"):
        try:
            os.remove(os.path.join(directory, name))
        except OSError:
            pass
    if stale:
        cleanup_stale(client, report)
    return 0


# ---------------------------------------------------------------------------------------------------------
# Test wstępny

BUILD_STATES = {"PROCESSING": "Apple jeszcze go przetwarza", "VALID": "gotowy w TestFlight",
                "FAILED": "przetwarzanie u Apple nie powiodło się", "INVALID": "odrzucony przez Apple"}


def latest_build(client, app_id):
    """Opis ostatnio wysłanego builda aplikacji albo None (nie ma buildów, Apple nie odpowiedział).
    Dzięki temu tryb „check” pokazuje, czy poprzednia wysyłka doszła i na jakim jest etapie."""
    status, body = client.get("/v1/builds", {"filter[app]": app_id, "sort": "-uploadedDate", "limit": "1",
                                             "fields[builds]": "version,uploadedDate,processingState,expired"})
    data = (body or {}).get("data") or [] if status == 200 else []
    if not data:
        return None
    attributes = data[0].get("attributes") or {}
    uploaded = attributes.get("uploadedDate") or ""
    try:
        moment = datetime.datetime.fromisoformat(uploaded).astimezone(datetime.timezone.utc)
        uploaded = moment.strftime("%Y-%m-%d %H:%M UTC")
    except ValueError:
        pass
    state = attributes.get("processingState") or "?"
    return "%s, wysłany %s — %s%s" % (attributes.get("version") or "?", uploaded or "?",
                                      BUILD_STATES.get(state, state), " (wygasł)" if attributes.get("expired") else "")


def preflight(env, report, client_factory=None, store=None):
    """Sprawdza wszystko, co da się sprawdzić bez runnera macOS. Zwraca kod wyjścia (0 = można budować)."""
    missing = [name for name in REQUIRED if not (env.get(name) or "").strip()]
    if missing:
        report.error("Brakuje sekretów repozytorium: %s. Dodaj je w Settings → Secrets and variables → Actions "
                     "(krok 6 instrukcji: %s)." % (", ".join(missing), GUIDE))
        return 1

    key_id = env["ASC_KEY_ID"].strip()
    issuer_id = env["ASC_ISSUER_ID"].strip()
    team_id = env["APPLE_TEAM_ID"].strip()
    bundle_id = identifiers(env)[0]

    if not re.fullmatch(r"[A-Z0-9]{10}", team_id):
        report.warning("APPLE_TEAM_ID zwykle ma 10 znaków (wielkie litery i cyfry) — sprawdź w developer.apple.com → "
                       "Membership details (krok 5).")
    if not re.fullmatch(r"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", issuer_id):
        report.warning("ASC_ISSUER_ID zwykle ma postać 8-4-4-4-12 znaków (identyfikator nad listą kluczy, krok 4).")
    if not re.fullmatch(r"[A-Z0-9]{8,12}", key_id):
        report.warning("ASC_KEY_ID zwykle ma 10 znaków (kolumna Key ID na liście kluczy, krok 4).")

    try:
        client = make_client(env, client_factory)
    except ValueError:
        report.error("Sekret ASC_KEY_P8 nie jest poprawnym kluczem. Wklej całą treść pliku AuthKey_….p8, "
                     "razem z liniami BEGIN PRIVATE KEY i END PRIVATE KEY (kroki 4 i 6: %s)." % GUIDE)
        return 1

    report.info("Sprawdzam klucz i aplikację w App Store Connect…")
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
        build = latest_build(client, apps[0].get("id"))
        if build:
            report.info("Ostatni build w App Store Connect: %s" % build)
    else:
        report.warning("Nie udało się sprawdzić aplikacji w App Store Connect (odpowiedź %s) — próbuję dalej."
                       % (status or "brak"))

    # Próba generalna podpisu: te same żądania, które za chwilę wykona runner macOS. Tutaj kosztują grosze.
    # Profile z próby są od razu usuwane; certyfikat (z zapisu albo nowy, zapisany właśnie teraz) zostaje.
    report.info("Próba generalna podpisu: certyfikat i profile…")
    cleanup_stale(client, report)
    work = tempfile.mkdtemp(prefix="asc-signing-")
    code = 0
    try:
        label = "%s check" % ((env.get("BUILD_NUMBER") or "").strip() or time.strftime("%y%m%d%H%M%S", time.gmtime()))
        try:
            provision(env, report, work, client, label=label, store=store)
        except ProvisionError as error:
            report.error(str(error))
            code = 1
        finally:
            cleanup(report, work, client, stale=False)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    if code == 0:
        report.info("Test wstępny zakończony — można budować.")
    return code


# ---------------------------------------------------------------------------------------------------------
# Zapisy awarii z TestFlight

# Tylko pola potrzebne do diagnozy. Adresu e-mail, danych testera i reszty opisu urządzenia nie pobieramy wcale.
CRASH_FIELDS = "createdDate,deviceModel,osVersion,appUptimeInMilliseconds,comment,build"
# Linie zapisu, które identyfikują urządzenie albo osobę — nie trafiają do logu.
CRASH_PRIVATE = re.compile(r"(?i)crashreporter key|incident identifier|beta identifier|device ?identifier|"
                           r"\budid\b|serial ?number|e-?mail|apple ?id\b|/Users/")
CRASH_FRAMES = 28
# Adnotacja przy przebiegu ma ograniczoną długość — dłuższy opis idzie w kilku częściach.
NOTICE_LIMIT = 3000


def crash_frame(index, frame, images):
    image = "?"
    position = frame.get("imageIndex")
    if isinstance(position, int) and 0 <= position < len(images):
        image = (images[position] or {}).get("name") or "?"
    symbol = frame.get("symbol")
    if symbol:
        return "%2d %s %s + %s" % (index, image, symbol, frame.get("symbolLocation", 0))
    return "%2d %s +%s" % (index, image, frame.get("imageOffset", "?"))


def ips_summary(text, frames=CRASH_FRAMES):
    """Zapis w formacie .ips (linia nagłówka JSON i treść JSON) albo None, gdy to inny format."""
    head, _, rest = (text or "").partition("\n")
    try:
        header, body = json.loads(head), json.loads(rest)
    except ValueError:
        return None
    if not isinstance(header, dict) or not isinstance(body, dict):
        return None
    lines = ["Aplikacja %s (%s), system %s" % (header.get("app_version", "?"), header.get("build_version", "?"),
                                                 header.get("os_version", "?"))]
    exception = body.get("exception") or {}
    lines.append("Exception Type: %s (%s)" % (exception.get("type", "?"), exception.get("signal", "?")))
    for key in ("subtype", "codes", "message"):
        if exception.get(key):
            lines.append("Exception %s: %s" % (key, exception[key]))
    termination = body.get("termination") or {}
    if termination:
        lines.append("Termination: %s %s %s" % (termination.get("namespace", ""), termination.get("code", ""),
                                                termination.get("indicator", "")))
        for reason in termination.get("reasons") or []:
            lines.append("  " + str(reason))
        for detail in termination.get("details") or []:
            lines.append("  " + str(detail))
    for owner, notes in (body.get("asi") or {}).items():
        for note in notes if isinstance(notes, list) else [notes]:
            lines.append("%s: %s" % (owner, note))
    images = body.get("usedImages") or []
    last = body.get("lastExceptionBacktrace") or []
    if last:
        lines.append("Last Exception Backtrace:")
        lines += [crash_frame(index, frame, images) for index, frame in enumerate(last[:frames])]
    for thread in [thread for thread in body.get("threads") or [] if thread.get("triggered")][:1]:
        lines.append("Wątek, który padł (kolejka: %s):" % (thread.get("queue") or "?"))
        # Gdy jest ślad wyjątku, wątek pokazuje już tylko drogę do abort() — wystarczy jego początek.
        shown = 10 if last else frames
        lines += [crash_frame(index, frame, images) for index, frame in enumerate((thread.get("frames") or [])[:shown])]
    return lines


def text_crash_summary(text, frames=CRASH_FRAMES):
    """Zapis w starszym formacie tekstowym: linie nagłówka wyjątku i bloki ze śladem stosu."""
    lines = []
    block = None        # ile linii bieżącego bloku wolno jeszcze dopisać
    for line in (text or "").splitlines():
        stripped = line.strip()
        if block is not None:
            if not stripped:
                block = None
            elif block > 0:
                lines.append(line.rstrip())
                block -= 1
            continue
        if re.match(r"(Exception (Type|Subtype|Codes|Note|Reason)|Termination (Reason|Description)|"
                    r"Triggered by Thread|Version|OS Version|Crashed Thread):", stripped):
            lines.append(stripped)
        elif re.match(r"(Application Specific Information|Last Exception Backtrace|Thread \d+.*Crashed):?",
                      stripped):
            lines.append(stripped)
            block = frames
    return lines


def crash_summary(text, frames=CRASH_FRAMES):
    """Najważniejsze linie zapisu awarii: rodzaj wyjątku, komunikat systemu i ślad stosu. Bez identyfikatorów
    urządzenia i testera."""
    lines = ips_summary(text, frames)
    if lines is None:
        lines = text_crash_summary(text, frames)
    if not lines:
        # Nieznany format: sam początek, żeby było widać, z czym mamy do czynienia.
        lines = [line.rstrip()[:200] for line in (text or "").splitlines()[:25]]
    return [line for line in lines if not CRASH_PRIVATE.search(line)]


def notice_parts(title, lines, limit=NOTICE_LIMIT):
    """Dzieli opis na części mieszczące się w adnotacji; każda zaczyna się tytułem i numerem części."""
    chunks, current, size = [], [], 0
    for line in lines:
        line = line[:400]
        if current and size + len(line) + 1 > limit:
            chunks.append(current)
            current, size = [], 0
        current.append(line)
        size += len(line) + 1
    if current:
        chunks.append(current)
    return ["%s%s\n%s" % (title, " (część %d z %d)" % (index + 1, len(chunks)) if len(chunks) > 1 else "",
                          "\n".join(chunk)) for index, chunk in enumerate(chunks)]


def crashes(env, report, client_factory=None, count=3):
    """Wypisuje ostatnie zapisy awarii przesłane przez testera z TestFlight. Zwraca kod wyjścia."""
    missing = [name for name in REQUIRED[:3] if not (env.get(name) or "").strip()]
    if missing:
        report.error("Brakuje sekretów repozytorium: %s (%s)." % (", ".join(missing), GUIDE))
        return 1
    try:
        client = make_client(env, client_factory)
    except ValueError:
        report.error("Sekret ASC_KEY_P8 nie jest poprawnym kluczem .p8 (kroki 4 i 6: %s)." % GUIDE)
        return 1
    bundle_id = identifiers(env)[0]
    status, body = client.get("/v1/apps", {"filter[bundleId]": bundle_id, "fields[apps]": "bundleId", "limit": "50"})
    apps = [item for item in (body or {}).get("data", [])
            if (item.get("attributes") or {}).get("bundleId") == bundle_id] if status == 200 else []
    if not apps:
        report.error(failure("Nie udało się znaleźć aplikacji %s w App Store Connect" % bundle_id, status, body))
        return 1
    status, body = client.get("/v1/apps/%s/betaFeedbackCrashSubmissions" % apps[0].get("id"), {
        "sort": "-createdDate", "limit": str(max(count, 10)), "include": "build", "fields[builds]": "version",
        "fields[betaFeedbackCrashSubmissions]": CRASH_FIELDS})
    if status != 200:
        report.error(failure("Nie udało się pobrać zgłoszeń awarii z TestFlight", status, body))
        return 1
    submissions = (body or {}).get("data") or []
    builds = {item.get("id"): (item.get("attributes") or {}).get("version")
              for item in (body or {}).get("included") or [] if item.get("type") == "builds"}
    if not submissions:
        report.notice("TestFlight: brak przesłanych zapisów awarii. Zapis trafia tu dopiero, gdy tester po awarii "
                      "otworzy aplikację na telefonie i wybierze „Udostępnij” w oknie TestFlight.")
        return 0
    overview = []
    for item in submissions:
        attributes = item.get("attributes") or {}
        build = ((item.get("relationships") or {}).get("build") or {}).get("data") or {}
        overview.append("%s — build %s, %s, iOS %s, działała %s s%s" % (
            attributes.get("createdDate") or "?", builds.get(build.get("id")) or "?",
            attributes.get("deviceModel") or "?", attributes.get("osVersion") or "?",
            "%.1f" % (attributes["appUptimeInMilliseconds"] / 1000.0)
            if isinstance(attributes.get("appUptimeInMilliseconds"), (int, float)) else "?",
            ", z komentarzem testera" if attributes.get("comment") else ""))
    for part in notice_parts("TestFlight: zgłoszenia awarii (%d, od najnowszego)" % len(submissions), overview):
        report.notice(part)
    for item in submissions[:count]:
        attributes = item.get("attributes") or {}
        title = "Awaria z %s" % (attributes.get("createdDate") or "?")
        status, body = client.get("/v1/betaFeedbackCrashSubmissions/%s/crashLog" % item.get("id"),
                                  {"fields[betaCrashLogs]": "logText"})
        text = (((body or {}).get("data") or {}).get("attributes") or {}).get("logText") if status == 200 else None
        if not text:
            report.warning(failure("%s: nie udało się pobrać zapisu" % title, status, body))
            continue
        lines = crash_summary(text)
        if attributes.get("comment"):
            lines.insert(0, "Komentarz testera: %s" % " ".join(str(attributes["comment"]).split())[:300])
        for part in notice_parts(title, lines):
            report.notice(part)
    return 0


# ---------------------------------------------------------------------------------------------------------

def main(argv):
    command = argv[1] if len(argv) > 1 else ""
    env = dict(os.environ)
    report = Report()
    if command == "preflight":
        return preflight(env, report, store=make_store(env))
    if command == "crashes":
        return crashes(env, report)
    if command == "write-key" and len(argv) == 3:
        try:
            write_key(argv[2], env.get("ASC_KEY_P8", ""))
        except ValueError:
            report.error("Sekret ASC_KEY_P8 nie jest poprawnym kluczem .p8 (kroki 4 i 6: %s)." % GUIDE)
            return 1
        return 0
    if command in ("provision", "cleanup") and len(argv) == 3:
        directory = os.path.abspath(argv[2])
        try:
            client = make_client(env)
        except ValueError:
            if command == "cleanup":
                report.info("Brak klucza API — pomijam sprzątanie.")
                return 0
            report.error("Sekret ASC_KEY_P8 nie jest poprawnym kluczem .p8 (kroki 4 i 6: %s)." % GUIDE)
            return 1
        if command == "cleanup":
            return cleanup(report, directory, client)
        try:
            provision(env, report, directory, client, store=make_store(env))
        except ProvisionError as error:
            report.error(str(error))
            cleanup(report, directory, client, stale=False)
            return 1
        report_clock(client, report)
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
