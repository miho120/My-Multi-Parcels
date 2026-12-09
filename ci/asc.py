#!/usr/bin/env python3
"""Mały klient App Store Connect API dla wysyłki do TestFlight (sam Python + polecenie openssl).

Użycie:
    python3 ci/asc.py preflight            — tani test przed buildem (Linux): sekrety, klucz, rekord aplikacji
                                             i próba generalna podpisu (certyfikat + profile → kontrola → sprzątanie)
    python3 ci/asc.py provision <katalog>  — tworzy certyfikat dystrybucyjny i profile App Store dla aplikacji
                                             i widżetu; zapisuje je w katalogu razem ze state.json i signing.env
    python3 ci/asc.py cleanup <katalog>    — unieważnia certyfikat i usuwa profile zapisane w state.json
    python3 ci/asc.py write-key <ścieżka>  — zapisuje klucz .p8 z sekretu ASC_KEY_P8 (prawa 600)

Podpisywaniem nie zarządza Xcode: certyfikat i profile powstają tutaj, przez publiczne API, a Xcode tylko
podpisuje nimi lokalnie. Dzięki temu całą część „Apple” da się sprawdzić na Linuksie, zanim ruszy runner macOS.

Zmienne środowiskowe: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, APPLE_TEAM_ID, opcjonalnie APP_BUNDLE_ID,
APP_GROUP_ID i BUILD_NUMBER. Skrypt nigdy nie wypisuje wartości sekretów.
"""

import base64
import calendar
import json
import os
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
DISTRIBUTION_TYPES = {"DISTRIBUTION", "IOS_DISTRIBUTION"}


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

    def __init__(self, token, base=API, timeout=60, sleep=time.sleep):
        self.token = token
        self.base = base
        self.timeout = timeout
        self.sleep = sleep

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
                return response.status, parse_json(response.read())
        except urllib.error.HTTPError as error:
            return error.code, parse_json(error.read())
        except Exception:  # noqa: BLE001 — sieć, DNS, TLS: wszystko traktujemy jako „nie udało się”
            return 0, None

    def get(self, path, params=None):
        return self.request("GET", path, params)

    def post(self, path, body):
        return self.request("POST", path, body=body)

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
    """Nowy klucz RSA i certyfikat „Apple Distribution”. Klucz prywatny nie opuszcza katalogu roboczego."""
    key_path = os.path.join(directory, "dist.key")
    csr_path = os.path.join(directory, "dist.csr")
    result = subprocess.run(["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", key_path,
                             "-out", csr_path, "-subj", "/CN=My Multi Parcels CI"],
                            capture_output=True, check=False)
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
    return data.get("id")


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


def provision(env, report, directory, client, label=None):
    """Tworzy komplet do podpisu i zapisuje go w katalogu. Każdy utworzony zasób trafia od razu do state.json,
    żeby sprzątanie zadziałało także po błędzie w połowie. Rzuca ProvisionError."""
    bundle_id, widget_id, group_id = identifiers(env)
    team_id = (env.get("APPLE_TEAM_ID") or "").strip()
    label = label or (env.get("BUILD_NUMBER") or "").strip() or time.strftime("%y%m%d%H%M%S", time.gmtime())
    os.makedirs(directory, mode=0o700, exist_ok=True)
    state = {"certificateId": None, "profileIds": [], "profiles": {}}
    save_state(directory, state)

    app_resource = ensure_bundle_id(client, bundle_id, "My Multi Parcels", report)
    widget_resource = ensure_bundle_id(client, widget_id, "My Multi Parcels Widget", report)
    icloud = [{"key": "ICLOUD_VERSION", "options": [{"key": "XCODE_6"}]}]
    ensure_capabilities(client, app_resource, bundle_id, [("APP_GROUPS", []), ("ICLOUD", icloud)], report)
    ensure_capabilities(client, widget_resource, widget_id, [("APP_GROUPS", [])], report)

    state["certificateId"] = create_certificate(client, directory)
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
    with open(os.path.join(directory, "signing.env"), "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")
    report.info("Podpis: certyfikat dystrybucyjny i profile App Store gotowe (grupa aplikacji i iCloud w profilach).")
    return state


def parse_date(text):
    match = re.match(r"(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)", text or "")
    if not match:
        return None
    return calendar.timegm(tuple(int(part) for part in match.groups()) + (0, 0, 0))


def cleanup_stale(client, report, now=None):
    """Pozostałości po przerwanych przebiegach: wyłącznie profile z naszym prefiksem starsze niż dwie godziny
    i certyfikaty dystrybucyjne do nich przypięte (zawsze utworzone razem z profilem, przez ten skrypt)."""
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
        status, linked = client.get("/v1/profiles/%s/certificates" % item.get("id"))
        if status == 200:
            for certificate in (linked or {}).get("data", []):
                if (certificate.get("attributes") or {}).get("certificateType") in DISTRIBUTION_TYPES:
                    client.delete("/v1/certificates/%s" % certificate.get("id"))
        client.delete("/v1/profiles/%s" % item.get("id"))
        removed += 1
    if removed:
        report.info("Usunięte pozostałości po przerwanych przebiegach (profile „%s …”): %d" % (PROFILE_PREFIX, removed))
    return removed


def cleanup(report, directory, client, stale=True):
    """Unieważnia certyfikat i usuwa profile zapisane w state.json — tylko to, co utworzył ten przebieg.
    Nigdy nie kończy się błędem: to sprzątanie, a nie warunek powodzenia."""
    state = load_state(directory)
    gone = (200, 204, 404)
    certificate_id = state.get("certificateId")
    if certificate_id:
        status, _ = client.delete("/v1/certificates/%s" % certificate_id)
        if status in gone:
            certificate_id = None
            report.info("Certyfikat dystrybucyjny z tego przebiegu unieważniony.")
    remaining = []
    if certificate_id is None:
        for profile_id in state.get("profileIds") or []:
            status, _ = client.delete("/v1/profiles/%s" % profile_id)
            if status not in gone:
                remaining.append(profile_id)
    else:
        # Certyfikat został — profile też zostają: po nich znajdzie go sprzątanie pozostałości.
        remaining = list(state.get("profileIds") or [])
        report.warning("Nie udało się unieważnić certyfikatu z tego przebiegu. Zniknie przy następnym przebiegu "
                       "albo usuń go ręcznie: developer.apple.com → Certificates („Created via API”).")
    if state:
        state["certificateId"] = certificate_id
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

    # Próba generalna podpisu: te same żądania, które za chwilę wykona runner macOS. Tutaj kosztują grosze,
    # a wszystko, co powstanie, jest od razu usuwane.
    cleanup_stale(client, report)
    work = tempfile.mkdtemp(prefix="asc-signing-")
    code = 0
    try:
        label = "%s check" % ((env.get("BUILD_NUMBER") or "").strip() or time.strftime("%y%m%d%H%M%S", time.gmtime()))
        try:
            provision(env, report, work, client, label=label)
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

def main(argv):
    command = argv[1] if len(argv) > 1 else ""
    env = dict(os.environ)
    report = Report()
    if command == "preflight":
        return preflight(env, report)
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
            provision(env, report, directory, client)
        except ProvisionError as error:
            report.error(str(error))
            cleanup(report, directory, client, stale=False)
            return 1
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
