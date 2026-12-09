#!/usr/bin/env python3
"""Testy ci/asc.py — uruchamiane na Linuksie, bez sieci i bez prawdziwego klucza.

    python3 tools/test_asc.py
"""

import base64
import io
import json
import os
import plistlib
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ci"))
import asc  # noqa: E402

FAILURES = []


def check(condition, label):
    if not condition:
        FAILURES.append(label)
        print("✘ " + label)


def make_test_key(directory):
    """Klucz P-256 w PKCS#8 — ten sam format co plik .p8 z App Store Connect."""
    ec_path = os.path.join(directory, "ec.pem")
    key_path = os.path.join(directory, "key.p8")
    public_path = os.path.join(directory, "public.pem")
    subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", ec_path],
                   check=True, capture_output=True)
    subprocess.run(["openssl", "pkcs8", "-topk8", "-nocrypt", "-in", ec_path, "-out", key_path],
                   check=True, capture_output=True)
    subprocess.run(["openssl", "ec", "-in", ec_path, "-pubout", "-out", public_path],
                   check=True, capture_output=True)
    return key_path, public_path


def make_profile(group_ids, kvs=True, team="TEAM123456"):
    """Treść pliku .mobileprovision: plist otoczony bajtami podpisu (jak w prawdziwym profilu)."""
    entitlements = {"application-identifier": team + ".x", "beta-reports-active": True}
    if group_ids is not None:
        entitlements[asc.GROUPS_ENTITLEMENT] = list(group_ids)
    if kvs:
        entitlements[asc.KVS_ENTITLEMENT] = team + ".*"
    plist = plistlib.dumps({"Name": "x", "TeamIdentifier": [team], "Entitlements": entitlements})
    return b"\x30\x82\x01\x00podpis" + plist + b"\x00\x01koniec"


class FakeApple:
    """Atrapa App Store Connect API z pamięcią: identyfikatory, uprawnienia, certyfikaty, profile."""

    def __init__(self, bundles=None, groups=None, kvs=True, apps_status=200, team="TEAM123456"):
        self.calls = []
        self.bundles = dict(bundles if bundles is not None else {"com.miho120.MyMultiParcels": "B1"})
        self.capabilities = {resource: set() for resource in self.bundles.values()}
        self.groups = groups if groups is not None else {"com.miho120.MyMultiParcels": [asc.DEFAULT_GROUP_ID],
                                                         "com.miho120.MyMultiParcels.Widget": [asc.DEFAULT_GROUP_ID]}
        self.kvs = kvs
        self.team = team
        self.apps_status = apps_status
        self.app_bundle = "com.miho120.MyMultiParcels"
        self.certificates = {}
        self.profiles = {}
        self.fail = {}          # (metoda, początek ścieżki) → (status, treść)
        self.counter = 100      # nowe zasoby dostają identyfikatory inne niż te wpisane w testach

    def _next(self, prefix):
        self.counter += 1
        return "%s%d" % (prefix, self.counter)

    def _failure(self, method, path):
        for (wanted_method, prefix), response in self.fail.items():
            if wanted_method == method and path.startswith(prefix):
                return response
        return None

    def get(self, path, params=None):
        self.calls.append(("GET", path, params))
        failure = self._failure("GET", path)
        if failure:
            return failure
        if path == "/v1/apps":
            if self.apps_status != 200:
                return self.apps_status, None
            return 200, {"data": [{"id": "1", "attributes": {"bundleId": self.app_bundle, "name": "Multi Parcels"}}]}
        if path == "/v1/bundleIds":
            wanted = params["filter[identifier]"]
            return 200, {"data": [{"id": resource, "attributes": {"identifier": identifier}}
                                  for identifier, resource in self.bundles.items() if identifier.startswith(wanted)]}
        if path.endswith("/bundleIdCapabilities"):
            resource = path.split("/")[3]
            return 200, {"data": [{"attributes": {"capabilityType": name}} for name in self.capabilities[resource]]}
        if path == "/v1/profiles":
            return 200, {"data": [{"id": identifier, "attributes": {"name": entry["name"],
                                                                    "createdDate": entry["created"]}}
                                  for identifier, entry in self.profiles.items()]}
        if path.startswith("/v1/profiles/") and path.endswith("/certificates"):
            entry = self.profiles[path.split("/")[3]]
            return 200, {"data": [{"id": entry["certificate"], "attributes": {"certificateType": "DISTRIBUTION"}}]
                         if entry["certificate"] in self.certificates else []}
        return 404, None

    def post(self, path, body):
        self.calls.append(("POST", path, body))
        failure = self._failure("POST", path)
        if failure:
            return failure
        data = body["data"]
        attributes = data.get("attributes", {})
        if path == "/v1/bundleIds":
            resource = self._next("B")
            self.bundles[attributes["identifier"]] = resource
            self.capabilities[resource] = set()
            return 201, {"data": {"id": resource}}
        if path == "/v1/bundleIdCapabilities":
            self.capabilities[data["relationships"]["bundleId"]["data"]["id"]].add(attributes["capabilityType"])
            return 201, {"data": {"id": self._next("CAP")}}
        if path == "/v1/certificates":
            identifier = self._next("C")
            self.certificates[identifier] = attributes
            return 201, {"data": {"id": identifier, "attributes": {
                "certificateContent": base64.b64encode(b"DER-CERT").decode(), "serialNumber": "AB12"}}}
        if path == "/v1/profiles":
            identifier = self._next("P")
            resource = data["relationships"]["bundleId"]["data"]["id"]
            bundle = [name for name, value in self.bundles.items() if value == resource][0]
            self.profiles[identifier] = {"name": attributes["name"], "created": "2026-12-09T07:00:00.000+00:00",
                                         "certificate": data["relationships"]["certificates"]["data"][0]["id"]}
            content = make_profile(self.groups.get(bundle), kvs=self.kvs, team=self.team)
            return 201, {"data": {"id": identifier, "attributes": {
                "uuid": "UUID-" + identifier, "name": attributes["name"],
                "profileContent": base64.b64encode(content).decode()}}}
        return 404, None

    def delete(self, path):
        self.calls.append(("DELETE", path, None))
        failure = self._failure("DELETE", path)
        if failure:
            return failure
        kind, identifier = path.split("/")[2], path.split("/")[3]
        store = self.certificates if kind == "certificates" else self.profiles
        if identifier in store:
            del store[identifier]
            return 204, None
        return 404, None

    def made(self, method, prefix):
        return [call for call in self.calls if call[0] == method and call[1].startswith(prefix)]


def new_report():
    stream = io.StringIO()
    return asc.Report(stream=stream, annotations=False), stream


def run_preflight(env, apple=None):
    report, stream = new_report()
    apple = apple or FakeApple()
    code = asc.preflight(env, report, client_factory=lambda token: apple)
    return code, report, apple, stream.getvalue()


def test_signature_roundtrip(work):
    key_path, public_path = make_test_key(work)
    token = asc.make_jwt(key_path, "ABCDE12345", "11111111-2222-3333-4444-555555555555", now=1_800_000_000)
    parts = token.split(".")
    check(len(parts) == 3, "JWT ma trzy części")
    pad = lambda text: text + "=" * (-len(text) % 4)  # noqa: E731
    header = json.loads(base64.urlsafe_b64decode(pad(parts[0])))
    payload = json.loads(base64.urlsafe_b64decode(pad(parts[1])))
    check(header == {"alg": "ES256", "kid": "ABCDE12345", "typ": "JWT"}, "nagłówek JWT")
    check(payload["aud"] == "appstoreconnect-v1" and payload["iss"].startswith("11111111"), "treść JWT")
    check(payload["exp"] - payload["iat"] == 900, "token ważny 15 minut (Apple dopuszcza 20)")
    check(payload["iat"] == 1_800_000_000 - 60, "czas wystawienia cofnięty o minutę (zegar runnera)")
    raw = base64.urlsafe_b64decode(pad(parts[2]))
    check(len(raw) == 64, "podpis w postaci r‖s ma 64 bajty")
    signature_path = os.path.join(work, "signature.der")
    message_path = os.path.join(work, "message.txt")
    with open(signature_path, "wb") as handle:
        handle.write(asc.raw_to_der(raw))
    with open(message_path, "wb") as handle:
        handle.write((parts[0] + "." + parts[1]).encode("ascii"))
    verify = subprocess.run(["openssl", "dgst", "-sha256", "-verify", public_path, "-signature", signature_path,
                             message_path], capture_output=True, text=True, check=False)
    check("Verified OK" in verify.stdout, "openssl weryfikuje podpis JWT")
    return key_path


def test_der_conversion():
    # r i s z wiodącym bajtem zerowym (najstarszy bit ustawiony) oraz krótsze niż 32 bajty.
    r = int.from_bytes(b"\xff" * 32, "big")
    s = 0x1234
    raw = r.to_bytes(32, "big") + s.to_bytes(32, "big")
    der = asc.raw_to_der(raw)
    check(asc.der_to_raw(der) == raw, "DER → r‖s → DER zachowuje wartości")
    try:
        asc.der_to_raw(b"\x02\x01\x00")
        check(False, "zły DER powinien zostać odrzucony")
    except ValueError:
        pass


def test_normalize_key(key_path):
    with open(key_path) as handle:
        pem = handle.read()
    body = "".join(line for line in pem.splitlines() if "-----" not in line)
    check(asc.normalize_key(pem) == pem, "klucz w postaci PEM bez zmian")
    check(asc.normalize_key(pem.replace("\n", "\\n")) == pem, "klucz z „\\n” zamiast nowych linii")
    check(asc.normalize_key(pem.replace("\n", "\r\n")) == pem, "klucz z końcami linii Windows")
    check(asc.normalize_key(base64.b64encode(pem.encode()).decode()) == pem, "klucz jako base64 całego pliku")
    check(asc.normalize_key(body) == pem, "klucz jako sama zawartość base64")
    for bad in ["", "   ", "to nie klucz", "-----BEGIN PRIVATE KEY-----\nabc"]:
        try:
            asc.normalize_key(bad)
            check(False, "odrzucenie złego klucza: %r" % bad)
        except ValueError:
            pass


def test_write_key(work, key_path):
    with open(key_path) as handle:
        pem = handle.read()
    target = os.path.join(work, "out", "AuthKey_TEST.p8")
    asc.write_key(target, pem)
    asc.write_key(target, pem)  # nadpisanie istniejącego pliku nie może się wywrócić
    check(open(target).read() == pem, "zapisany klucz jest identyczny")
    check(oct(os.stat(target).st_mode & 0o777) == "0o600", "klucz ma prawa 600")


def base_env(key_path):
    with open(key_path) as handle:
        pem = handle.read()
    return {"ASC_KEY_ID": "ABCDE12345", "ASC_ISSUER_ID": "11111111-2222-3333-4444-555555555555",
            "ASC_KEY_P8": pem, "APPLE_TEAM_ID": "TEAM123456"}


def test_preflight(key_path):
    env = base_env(key_path)
    pem = env["ASC_KEY_P8"]

    code, report, apple, _ = run_preflight({})
    check(code == 1 and "ASC_KEY_ID" in report.errors[0] and "APPLE_TEAM_ID" in report.errors[0],
          "brak sekretów: lista brakujących")
    check(apple.calls == [], "bez sekretów nie ma żadnych żądań")

    code, report, apple, _ = run_preflight(dict(env, ASC_KEY_P8="śmieci"))
    check(code == 1 and "ASC_KEY_P8" in report.errors[0] and apple.calls == [], "zły klucz: czytelny błąd")

    code, report, apple, _ = run_preflight(env, FakeApple(apps_status=401))
    check(code == 1 and "401" in report.errors[0], "odrzucony klucz (401)")
    check(not apple.made("POST", "/"), "po 401 niczego nie tworzymy")

    apple = FakeApple()
    apple.fail[("GET", "/v1/apps")] = (403, {"errors": [{"title": "Forbidden",
                                                         "detail": "A required agreement is missing or has expired."}]})
    code, report, _, _ = run_preflight(env, apple)
    check(code == 1 and "Admin" in report.errors[0] and "agreement" in report.errors[0], "brak uprawnień (403)")

    apple = FakeApple()
    apple.app_bundle = asc.DEFAULT_BUNDLE_ID + ".Widget"
    code, report, _, _ = run_preflight(env, apple)
    check(code == 1 and asc.DEFAULT_BUNDLE_ID in report.errors[0], "podobny identyfikator to nie ta aplikacja")

    # Komplet: identyfikator widżetu i uprawnienia powstają, próba generalna przechodzi i po sobie sprząta.
    code, report, apple, output = run_preflight(env)
    check(code == 0 and not report.errors and not report.warnings, "komplet: bez błędów i ostrzeżeń")
    check(apple.calls[0][2]["filter[bundleId]"] == asc.DEFAULT_BUNDLE_ID, "zapytanie o właściwy identyfikator")
    check("Multi Parcels" in output and "można budować" in output, "nazwa aplikacji i wynik w komunikatach")
    check(asc.DEFAULT_BUNDLE_ID + ".Widget" in apple.bundles, "identyfikator widżetu zarejestrowany")
    check(apple.capabilities["B1"] == {"APP_GROUPS", "ICLOUD"}, "aplikacja: grupy aplikacji i iCloud")
    check(apple.capabilities[apple.bundles[asc.DEFAULT_BUNDLE_ID + ".Widget"]] == {"APP_GROUPS"},
          "widżet: tylko grupy aplikacji")
    check(apple.certificates == {} and apple.profiles == {}, "po próbie generalnej nic nie zostaje na koncie")
    check(len(apple.made("POST", "/v1/certificates")) == 1 and len(apple.made("POST", "/v1/profiles")) == 2,
          "jeden certyfikat i dwa profile")
    for secret in [pem.splitlines()[1], env["ASC_ISSUER_ID"], env["APPLE_TEAM_ID"]]:
        check(secret not in output, "wynik nie zawiera sekretów")

    # Drugi przebieg na tym samym koncie: nic nie jest rejestrowane ponownie.
    again = FakeApple(bundles={asc.DEFAULT_BUNDLE_ID: "B1", asc.DEFAULT_BUNDLE_ID + ".Widget": "B2"})
    again.capabilities = {"B1": {"APP_GROUPS", "ICLOUD", "PUSH_NOTIFICATIONS"}, "B2": {"APP_GROUPS"}}
    code, _, again, _ = run_preflight(env, again)
    check(code == 0 and not again.made("POST", "/v1/bundleIds") and not again.made("POST", "/v1/bundleIdCapabilities"),
          "istniejące identyfikatory i uprawnienia zostają bez zmian")

    # Grupa nieprzypisana do widżetu: błąd z instrukcją, a certyfikat i profile i tak znikają.
    apple = FakeApple(groups={asc.DEFAULT_BUNDLE_ID: [asc.DEFAULT_GROUP_ID], asc.DEFAULT_BUNDLE_ID + ".Widget": []})
    code, report, apple, _ = run_preflight(env, apple)
    check(code == 1 and asc.DEFAULT_GROUP_ID in report.errors[0] and "Configure" in report.errors[0],
          "brak grupy w profilu: instrukcja przypisania")
    check(asc.DEFAULT_BUNDLE_ID + ".Widget" in report.errors[0].split("Apple nie pozwala")[0]
          and (asc.DEFAULT_BUNDLE_ID + ",") not in report.errors[0].split("Apple nie pozwala")[0],
          "błąd wskazuje tylko identyfikator bez grupy")
    check(apple.certificates == {} and apple.profiles == {}, "sprzątanie także po błędzie")

    apple = FakeApple(groups={})
    code, report, _, _ = run_preflight(env, apple)
    check(code == 1 and "Widget" in report.errors[0], "grupa nieprzypisana nigdzie")

    code, report, apple, _ = run_preflight(env, FakeApple(kvs=False))
    check(code == 1 and "iCloud" in report.errors[0] and apple.certificates == {}, "brak iCloud w profilu aplikacji")

    code, report, _, _ = run_preflight(env, FakeApple(team="OTHERTEAM1"))
    check(code == 1 and "APPLE_TEAM_ID" in report.errors[0], "Team ID z innego zespołu")
    check("OTHERTEAM1" not in report.errors[0] and "TEAM123456" not in report.errors[0],
          "komunikat nie zdradza identyfikatorów zespołu")

    apple = FakeApple()
    apple.fail[("POST", "/v1/certificates")] = (403, {"errors": [{"title": "Forbidden", "detail": "role"}]})
    code, report, apple, _ = run_preflight(env, apple)
    check(code == 1 and "Admin" in report.errors[0] and apple.profiles == {}, "klucz bez prawa do certyfikatów")

    apple = FakeApple()
    apple.fail[("POST", "/v1/certificates")] = (409, {"errors": [{"title": "Conflict", "detail": "limit reached"}]})
    code, report, _, _ = run_preflight(env, apple)
    check(code == 1 and "limit reached" in report.errors[0] and "Certificates" in report.errors[0],
          "limit certyfikatów dystrybucyjnych")

    apple = FakeApple()
    apple.fail[("POST", "/v1/profiles")] = (500, None)
    code, report, apple, _ = run_preflight(env, apple)
    check(code == 1 and "profilu" in report.errors[0] and apple.certificates == {},
          "błąd przy profilu: certyfikat unieważniony")

    custom = FakeApple(bundles={"pl.ktos.Paczki": "B1"},
                       groups={"pl.ktos.Paczki": ["group.pl.ktos.Paczki"],
                               "pl.ktos.Paczki.Widget": ["group.pl.ktos.Paczki"]})
    custom.app_bundle = "pl.ktos.Paczki"
    code, _, custom, _ = run_preflight(dict(env, APP_BUNDLE_ID="pl.ktos.Paczki", APP_GROUP_ID="group.pl.ktos.Paczki"),
                                       custom)
    check(code == 0 and "pl.ktos.Paczki.Widget" in custom.bundles, "własny identyfikator aplikacji i grupy")

    code, report, _, _ = run_preflight(dict(env, APPLE_TEAM_ID="zły"), FakeApple(team="zły"))
    check(code == 0 and any("APPLE_TEAM_ID" in text for text in report.warnings), "dziwny Team ID: ostrzeżenie")

    apple = FakeApple()
    apple.fail[("GET", "/v1/")] = (0, None)
    code, report, _, _ = run_preflight(env, apple)
    check(code == 1 and "błąd sieci" in report.errors[0], "bez sieci próba generalna kończy się błędem")


def test_provision_files(work, key_path):
    env = dict(base_env(key_path), BUILD_NUMBER="2612090741")
    apple = FakeApple()
    report, stream = new_report()
    directory = os.path.join(work, "signing")
    state = asc.provision(env, report, directory, apple)
    check(state["profiles"]["app"]["name"] == "MMP CI 2612090741 app"
          and state["profiles"]["widget"]["name"] == "MMP CI 2612090741 widget", "nazwy profili z numerem builda")
    names = sorted(os.listdir(directory))
    check(names == ["app.mobileprovision", "dist.cer", "dist.key", "signing.env", "state.json", "widget.mobileprovision"],
          "komplet plików do podpisu: %s" % names)
    check(oct(os.stat(os.path.join(directory, "dist.key")).st_mode & 0o777) == "0o600", "klucz certyfikatu: prawa 600")
    check(open(os.path.join(directory, "dist.cer"), "rb").read() == b"DER-CERT", "certyfikat zapisany binarnie")
    request = apple.made("POST", "/v1/certificates")[0][2]["data"]
    check(request["attributes"]["certificateType"] == "DISTRIBUTION"
          and "BEGIN CERTIFICATE REQUEST" in request["attributes"]["csrContent"], "żądanie certyfikatu z CSR")
    verify = subprocess.run(["openssl", "req", "-noout", "-verify"], input=request["attributes"]["csrContent"],
                            capture_output=True, text=True, check=False)
    check(verify.returncode == 0, "CSR jest poprawny według openssl")
    profile = apple.made("POST", "/v1/profiles")[1][2]["data"]
    check(profile["attributes"] == {"name": "MMP CI 2612090741 widget", "profileType": "IOS_APP_STORE"}
          and profile["relationships"]["bundleId"]["data"]["id"] == apple.bundles[asc.DEFAULT_BUNDLE_ID + ".Widget"]
          and profile["relationships"]["certificates"]["data"] == [{"type": "certificates", "id": state["certificateId"]}],
          "żądanie profilu: typ, identyfikator i certyfikat")
    icloud = [call[2]["data"]["attributes"] for call in apple.made("POST", "/v1/bundleIdCapabilities")
              if call[2]["data"]["attributes"]["capabilityType"] == "ICLOUD"]
    check(icloud == [{"capabilityType": "ICLOUD", "settings": [{"key": "ICLOUD_VERSION",
                                                                "options": [{"key": "XCODE_6"}]}]}],
          "iCloud włączany w wersji zgodnej z CloudKit/KVS")
    shell = subprocess.run(["bash", "-c", 'source "$1" && printf "%s|%s|%s|%s" "$APP_PROFILE_NAME" "$WIDGET_BUNDLE" '
                            '"$WIDGET_PROFILE_UUID" "$CERT_KEY"', "bash", os.path.join(directory, "signing.env")],
                           capture_output=True, text=True, check=False)
    check(shell.stdout == "MMP CI 2612090741 app|%s.Widget|UUID-%s|%s"
          % (asc.DEFAULT_BUNDLE_ID, state["profileIds"][1], os.path.join(directory, "dist.key")),
          "signing.env czytelny dla basha: %r" % shell.stdout)
    check(env["ASC_KEY_P8"].splitlines()[1] not in stream.getvalue(), "komunikaty bez sekretów")

    # Sprzątanie: najpierw certyfikat, potem profile; drugi raz nie robi już nic.
    report, _ = new_report()
    asc.cleanup(report, directory, apple, stale=False)
    check(apple.certificates == {} and apple.profiles == {}, "sprzątanie usuwa certyfikat i profile")
    check(not os.path.exists(os.path.join(directory, "dist.key")), "klucz prywatny usunięty z dysku")
    deletes = len(apple.made("DELETE", "/"))
    asc.cleanup(report, directory, apple, stale=False)
    check(len(apple.made("DELETE", "/")) == deletes, "powtórne sprzątanie niczego nie usuwa")

    # Certyfikatu nie da się unieważnić: profile zostają jako ślad, jest ostrzeżenie.
    apple = FakeApple()
    directory = os.path.join(work, "signing2")
    asc.provision(env, new_report()[0], directory, apple)
    apple.fail[("DELETE", "/v1/certificates")] = (500, None)
    report, _ = new_report()
    check(asc.cleanup(report, directory, apple, stale=False) == 0, "sprzątanie nigdy nie kończy się błędem")
    check(len(apple.profiles) == 2 and len(report.warnings) == 1, "bez unieważnienia certyfikatu profile zostają")
    asc.cleanup(new_report()[0], os.path.join(work, "nie-ma"), FakeApple(), stale=False)


def test_stale_cleanup():
    apple = FakeApple()
    apple.certificates = {"C-old": {}, "C-new": {}, "C-user": {}}
    apple.profiles = {
        "P-old": {"name": "MMP CI 2612010000 app", "created": "2026-12-09T04:00:00.000+00:00", "certificate": "C-old"},
        "P-new": {"name": "MMP CI 2612090741 app", "created": "2026-12-09T07:30:00.000+00:00", "certificate": "C-new"},
        "P-user": {"name": "Moj profil App Store", "created": "2025-01-01T00:00:00.000+00:00", "certificate": "C-user"},
        "P-similar": {"name": "MMP CIvil", "created": "2025-01-01T00:00:00.000+00:00", "certificate": "C-user"},
        "P-nodate": {"name": "MMP CI bez daty", "created": None, "certificate": "C-user"},
    }
    now = asc.parse_date("2026-12-09T08:00:00.000+00:00")
    check(now == 1796803200, "data z API jako czas UTC")
    removed = asc.cleanup_stale(apple, new_report()[0], now=now)
    check(removed == 1 and sorted(apple.profiles) == ["P-new", "P-nodate", "P-similar", "P-user"],
          "znika tylko stary profil z naszym prefiksem")
    check(sorted(apple.certificates) == ["C-new", "C-user"], "i tylko jego certyfikat")
    apple.fail[("GET", "/v1/profiles")] = (500, None)
    check(asc.cleanup_stale(apple, new_report()[0], now=now) == 0, "błąd API nie wywraca sprzątania")


def test_profile_parsing():
    plist = asc.profile_plist(make_profile([asc.DEFAULT_GROUP_ID]))
    check(asc.profile_problems(plist, asc.DEFAULT_GROUP_ID, True, "TEAM123456") == [], "profil z kompletem uprawnień")
    check(asc.profile_problems(asc.profile_plist(make_profile(None, kvs=False)), asc.DEFAULT_GROUP_ID, True, "TEAM123456")
          == ["group", "kvs"], "profil bez grupy i bez iCloud")
    check(asc.profile_problems(asc.profile_plist(make_profile(["group.inna"], kvs=False)), asc.DEFAULT_GROUP_ID, False,
                               "TEAM123456") == ["group"], "inna grupa to nie ta grupa; widżet nie potrzebuje iCloud")
    try:
        asc.profile_plist(b"to nie profil")
        check(False, "odrzucenie pliku, który nie jest profilem")
    except ValueError:
        pass


def test_client_retries(key_path):
    client = asc.Client("token", sleep=lambda seconds: None)
    answers = []
    seen = []

    def once(method, url, data):
        seen.append((method, data))
        return answers.pop(0)
    client._once = once
    answers[:] = [(503, None), (200, {"ok": True})]
    check(client.post("/v1/x", {"a": 1}) == (200, {"ok": True}) and len(seen) == 2, "503 ponawiamy także dla POST")
    check(json.loads(seen[0][1]) == {"a": 1}, "treść żądania jako JSON")
    seen.clear()
    answers[:] = [(500, None), (200, None)]
    check(client.post("/v1/x", {})[0] == 500 and len(seen) == 1, "500 po POST nie jest ponawiane (ryzyko duplikatu)")
    seen.clear()
    answers[:] = [(0, None), (500, None), (200, {})]
    check(client.get("/v1/x")[0] == 200 and len(seen) == 3, "GET ponawiany po błędzie sieci i 5xx")
    seen.clear()
    answers[:] = [(0, None), (0, None), (0, None)]
    check(client.delete("/v1/x")[0] == 0 and len(seen) == 3, "po trzech próbach wraca błąd")


def test_annotations():
    stream = io.StringIO()
    report = asc.Report(stream=stream, annotations=True)
    report.error("100% pewności\ndruga linia")
    check(stream.getvalue() == "::error::100%25 pewności%0Adruga linia\n", "adnotacja z poprawnym kodowaniem")


def main():
    with tempfile.TemporaryDirectory() as work:
        key_path = test_signature_roundtrip(work)
        test_der_conversion()
        test_normalize_key(key_path)
        test_write_key(work, key_path)
        test_preflight(key_path)
        test_provision_files(work, key_path)
        test_stale_cleanup()
        test_profile_parsing()
        test_client_retries(key_path)
        test_annotations()
    if FAILURES:
        print("Niepowodzenia: %d" % len(FAILURES))
        return 1
    print("test_asc OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
