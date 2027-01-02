#!/usr/bin/env python3
"""Testy ci/ios/asc.py — uruchamiane na Linuksie, bez sieci i bez prawdziwego klucza.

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
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ci", "ios"))
import asc  # noqa: E402

FAILURES = []
# Prawdziwy plik uprawnień aplikacji; testy podmieniają asc.APP_ENTITLEMENTS na własny.
REPO_ENTITLEMENTS = asc.APP_ENTITLEMENTS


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


def make_profile(group_ids, kvs=True, team="TEAM123456", carplay=()):
    """Treść pliku .mobileprovision: plist otoczony bajtami podpisu (jak w prawdziwym profilu)."""
    entitlements = {"application-identifier": team + ".x", "beta-reports-active": True}
    for key in carplay:
        entitlements[key] = True
    if group_ids is not None:
        entitlements[asc.GROUPS_ENTITLEMENT] = list(group_ids)
    if kvs:
        entitlements[asc.KVS_ENTITLEMENT] = team + ".*"
    plist = plistlib.dumps({"Name": "x", "TeamIdentifier": [team], "Entitlements": entitlements})
    return b"\x30\x82\x01\x00podpis" + plist + b"\x00\x01koniec"


class FakeCA:
    """Wystawia prawdziwe certyfikaty z żądań CSR — żeby sprawdzić dopasowanie klucza do certyfikatu."""

    def __init__(self, directory):
        self.key = os.path.join(directory, "ca.key")
        self.certificate = os.path.join(directory, "ca.pem")
        self.serial = 0
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", self.key,
                        "-out", self.certificate, "-subj", "/CN=Atrapa Apple", "-days", "2"],
                       check=True, capture_output=True)

    def issue(self, csr):
        self.serial += 1
        result = subprocess.run(["openssl", "x509", "-req", "-CA", self.certificate, "-CAkey", self.key,
                                 "-set_serial", str(self.serial), "-days", "365", "-outform", "DER"],
                                input=csr.encode("ascii"), capture_output=True, check=True)
        return result.stdout


class FakeApple:
    """Atrapa App Store Connect API z pamięcią: identyfikatory, uprawnienia, certyfikaty, profile."""

    def __init__(self, bundles=None, groups=None, kvs=True, apps_status=200, team="TEAM123456", ca=None):
        self.ca = ca
        self.expiration = "2027-12-09T08:00:00.000+00:00"
        self.calls = []
        self.bundles = dict(bundles if bundles is not None else {"com.miho120.MyMultiParcels": "B1"})
        self.capabilities = {resource: set() for resource in self.bundles.values()}
        self.groups = groups if groups is not None else {"com.miho120.MyMultiParcels": [asc.DEFAULT_GROUP_ID],
                                                         "com.miho120.MyMultiParcels.Widget": [asc.DEFAULT_GROUP_ID]}
        self.kvs = kvs
        self.carplay = ()       # uprawnienia CarPlay zaznaczone przy identyfikatorze aplikacji w portalu Apple
        self.team = team
        self.apps_status = apps_status
        self.app_bundle = "com.miho120.MyMultiParcels"
        self.certificates = {}
        self.profiles = {}
        self.builds = []        # atrybuty buildów, od najnowszego
        self.crashes = {}       # identyfikator zgłoszenia awarii → {"attributes": …, "log": tekst albo None}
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
        if path == "/v1/builds":
            return 200, {"data": [{"id": "BUILD%d" % index, "attributes": attributes}
                                  for index, attributes in enumerate(self.builds[:int(params["limit"])])]}
        if path.endswith("/betaFeedbackCrashSubmissions"):
            return 200, {"data": [{"id": identifier, "attributes": dict(entry["attributes"]),
                                   "relationships": {"build": {"data": {"type": "builds", "id": "BUILD0"}}}}
                                  for identifier, entry in self.crashes.items()],
                         "included": [{"type": "builds", "id": "BUILD0", "attributes": {"version": "2612110721"}}]}
        if path.startswith("/v1/betaFeedbackCrashSubmissions/") and path.endswith("/crashLog"):
            entry = self.crashes.get(path.split("/")[3])
            if entry is None or entry.get("log") is None:
                return 404, {"errors": [{"title": "Not found"}]}
            return 200, {"data": {"id": "LOG", "attributes": {"logText": entry["log"]}}}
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
        if path.startswith("/v1/certificates/"):
            entry = self.certificates.get(path.split("/")[3])
            if entry is None:
                return 404, {"errors": [{"title": "Not found"}]}
            return 200, {"data": {"id": path.split("/")[3], "attributes": {
                "certificateType": entry.get("certificateType", "DISTRIBUTION"),
                "certificateContent": base64.b64encode(entry.get("content", b"DER-CERT")).decode(),
                "expirationDate": entry.get("expirationDate")}}}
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
            content = self.ca.issue(attributes["csrContent"]) if self.ca else b"DER-CERT"
            self.certificates[identifier] = dict(attributes, content=content, expirationDate=self.expiration)
            return 201, {"data": {"id": identifier, "attributes": {
                "certificateContent": base64.b64encode(content).decode(), "serialNumber": "AB12",
                "expirationDate": self.expiration}}}
        if path == "/v1/profiles":
            identifier = self._next("P")
            resource = data["relationships"]["bundleId"]["data"]["id"]
            bundle = [name for name, value in self.bundles.items() if value == resource][0]
            self.profiles[identifier] = {"name": attributes["name"], "created": "2026-12-09T07:00:00.000+00:00",
                                         "certificate": data["relationships"]["certificates"]["data"][0]["id"]}
            content = make_profile(self.groups.get(bundle), kvs=self.kvs, team=self.team,
                                   carplay=self.carplay if bundle == self.app_bundle else ())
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


class FakeStore:
    """Atrapa gałęzi ci-signing: pliki w pamięci, opcjonalne błędy odczytu i zapisu."""

    def __init__(self, writable=True, files=None):
        self.writable = writable
        self.branch = asc.SIGNING_BRANCH
        self.files = dict(files or {})
        self.read_error = None
        self.write_error = None
        self.writes = 0

    def read(self):
        if self.read_error:
            raise asc.StoreError(self.read_error)
        return {name: self.files[name] for name in (asc.STORE_META, asc.STORE_CERT, asc.STORE_KEY)
                if name in self.files}

    def write(self, files, message):
        if self.write_error:
            raise asc.StoreError(self.write_error)
        self.files = dict(files)
        self.writes += 1


def new_report():
    stream = io.StringIO()
    return asc.Report(stream=stream, annotations=False), stream


def run_preflight(env, apple=None, store=None):
    report, stream = new_report()
    apple = apple or FakeApple()
    code = asc.preflight(env, report, client_factory=lambda token: apple, store=store)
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
    check(apple.capabilities["B1"] == {"APP_GROUPS", "ICLOUD", "ASSOCIATED_DOMAINS"}, "aplikacja: grupy aplikacji i iCloud")
    check(apple.capabilities[apple.bundles[asc.DEFAULT_BUNDLE_ID + ".Widget"]] == {"APP_GROUPS"},
          "widżet: tylko grupy aplikacji")
    check(apple.certificates == {} and apple.profiles == {}, "po próbie generalnej nic nie zostaje na koncie")
    check(len(apple.made("POST", "/v1/certificates")) == 1 and len(apple.made("POST", "/v1/profiles")) == 2,
          "jeden certyfikat i dwa profile")
    for secret in [pem.splitlines()[1], env["ASC_ISSUER_ID"], env["APPLE_TEAM_ID"]]:
        check(secret not in output, "wynik nie zawiera sekretów")

    check("Ostatni build" not in output, "konto bez buildów: bez linii o ostatnim buildzie")
    apple = FakeApple()
    apple.builds = [{"version": "2612090847", "uploadedDate": "2026-12-09T00:53:10-08:00",
                     "processingState": "PROCESSING", "expired": False},
                    {"version": "2612010000", "uploadedDate": "2026-12-01T00:00:00-08:00", "processingState": "VALID"}]
    code, _, apple, output = run_preflight(env, apple)
    check(code == 0 and "Ostatni build w App Store Connect: 2612090847, wysłany 2026-12-09 08:53 UTC — "
          "Apple jeszcze go przetwarza" in output and "2612010000" not in output,
          "ostatni build: numer, czas w UTC i stan po polsku")
    request = apple.made("GET", "/v1/builds")[0][2]
    check(request["filter[app]"] == "1" and request["sort"] == "-uploadedDate", "zapytanie o najnowszy build tej aplikacji")
    apple = FakeApple()
    apple.builds = [{"version": "7", "uploadedDate": "kiedyś", "processingState": "NOWY_STAN", "expired": True}]
    check("Ostatni build w App Store Connect: 7, wysłany kiedyś — NOWY_STAN (wygasł)" in run_preflight(env, apple)[3],
          "nieznany stan i data pokazane bez zgadywania")
    apple = FakeApple()
    apple.fail[("GET", "/v1/builds")] = (500, None)
    code, report, _, output = run_preflight(env, apple)
    check(code == 0 and not report.warnings and "Ostatni build" not in output, "błąd przy buildach nie psuje testu wstępnego")

    # Drugi przebieg na tym samym koncie: nic nie jest rejestrowane ponownie.
    again = FakeApple(bundles={asc.DEFAULT_BUNDLE_ID: "B1", asc.DEFAULT_BUNDLE_ID + ".Widget": "B2"})
    again.capabilities = {"B1": {"APP_GROUPS", "ICLOUD", "ASSOCIATED_DOMAINS", "PUSH_NOTIFICATIONS"}, "B2": {"APP_GROUPS"}}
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

    # Jednorazowego certyfikatu nie da się unieważnić: jest ostrzeżenie, profile i tak znikają,
    # a następne sprzątanie (krok „always” w workflow) próbuje jeszcze raz.
    apple = FakeApple()
    directory = os.path.join(work, "signing2")
    asc.provision(env, new_report()[0], directory, apple)
    apple.fail[("DELETE", "/v1/certificates")] = (500, None)
    report, _ = new_report()
    check(asc.cleanup(report, directory, apple, stale=False) == 0, "sprzątanie nigdy nie kończy się błędem")
    check(apple.profiles == {} and len(apple.certificates) == 1 and len(report.warnings) == 1,
          "nieudane unieważnienie: ostrzeżenie, profile usunięte")
    apple.fail.clear()
    asc.cleanup(new_report()[0], directory, apple, stale=False)
    check(apple.certificates == {}, "kolejne sprzątanie ponawia unieważnienie jednorazowego certyfikatu")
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
    check(sorted(apple.certificates) == ["C-new", "C-old", "C-user"],
          "sprzątanie pozostałości nie dotyka certyfikatów (profile są przypięte do trwałego)")
    check(not apple.made("DELETE", "/v1/certificates"), "żadnego żądania unieważnienia certyfikatu")
    apple.fail[("GET", "/v1/profiles")] = (500, None)
    check(asc.cleanup_stale(apple, new_report()[0], now=now) == 0, "błąd API nie wywraca sprzątania")


def test_key_encryption(work, key_path):
    env = base_env(key_path)
    pem = env["ASC_KEY_P8"]
    passphrase = asc.signing_passphrase(env)
    check(len(passphrase) == 64 and passphrase not in pem, "hasło: 256 bitów w zapisie szesnastkowym")
    check(asc.signing_passphrase({"ASC_KEY_P8": pem.replace("\n", "\\n")}) == passphrase
          and asc.signing_passphrase({"ASC_KEY_P8": base64.b64encode(pem.encode()).decode()}) == passphrase,
          "hasło nie zależy od sposobu wklejenia sekretu")
    other = os.path.join(work, "other")
    os.makedirs(other)
    other_env = base_env(make_test_key(other)[0])
    check(asc.signing_passphrase(other_env) != passphrase, "inny klucz API to inne hasło")
    try:
        asc.signing_passphrase({"ASC_KEY_P8": "śmieci"})
        check(False, "hasło z czegoś, co nie jest kluczem")
    except ValueError:
        pass

    plain = os.path.join(work, "rsa.key")
    subprocess.run(["openssl", "genrsa", "-out", plain, "2048"], check=True, capture_output=True)
    encrypted = asc.encrypt_key(plain, passphrase)
    check(encrypted.startswith(b"-----BEGIN ENCRYPTED PRIVATE KEY-----"), "zapisany klucz jest zaszyfrowany (PKCS#8)")
    check(open(plain, "rb").read().split(b"\n")[1] not in encrypted, "w zaszyfrowanym pliku nie ma treści klucza")
    restored = os.path.join(work, "restored.key")
    check(asc.decrypt_key(encrypted, restored, passphrase), "odszyfrowanie właściwym hasłem")
    check(oct(os.stat(restored).st_mode & 0o777) == "0o600", "odszyfrowany klucz: prawa 600")
    public = lambda path: subprocess.run(["openssl", "pkey", "-in", path, "-pubout"],  # noqa: E731
                                         capture_output=True, check=True).stdout
    check(public(restored) == public(plain), "odszyfrowany klucz to ten sam klucz")
    wrong = os.path.join(work, "wrong.key")
    check(not asc.decrypt_key(encrypted, wrong, asc.signing_passphrase(other_env)) and not os.path.exists(wrong),
          "złe hasło: brak klucza, bez wyjątku")
    check(not asc.decrypt_key(b"to nie klucz", wrong, passphrase), "uszkodzony plik: brak klucza")

    ca = FakeCA(work)
    request = subprocess.run(["openssl", "req", "-new", "-key", plain, "-subj", "/CN=x"],
                             capture_output=True, check=True).stdout.decode("ascii")
    certificate = ca.issue(request)
    check(asc.key_matches_certificate(plain, certificate), "klucz pasuje do swojego certyfikatu")
    stranger = os.path.join(work, "stranger.key")
    subprocess.run(["openssl", "genrsa", "-out", stranger, "2048"], check=True, capture_output=True)
    check(not asc.key_matches_certificate(stranger, certificate), "obcy klucz nie pasuje")
    check(not asc.key_matches_certificate(plain, b"DER-CERT"), "śmieci zamiast certyfikatu nie pasują")
    return ca


def test_stored_certificate(work, key_path, ca):
    env = dict(base_env(key_path), BUILD_NUMBER="2612090900")
    secret = asc.signing_passphrase(env)

    # Pierwszy test wstępny: certyfikat powstaje raz i trafia do zapisu; nic nie jest unieważniane.
    apple = FakeApple(ca=ca)
    store = FakeStore()
    code, report, apple, output = run_preflight(env, apple, store)
    check(code == 0 and not report.errors and not report.warnings, "pierwszy przebieg z zapisem: bez błędów")
    check(len(apple.certificates) == 1 and apple.profiles == {}, "certyfikat zostaje, profile z próby znikają")
    check(not apple.made("DELETE", "/v1/certificates"), "pierwszy przebieg niczego nie unieważnia")
    check(sorted(store.files) == ["README.md", asc.STORE_CERT, asc.STORE_KEY, asc.STORE_META] and store.writes == 1,
          "zapis: certyfikat, klucz, metadane i opis")
    certificate_id = list(apple.certificates)[0]
    meta = json.loads(store.files[asc.STORE_META])
    check(meta["certificateId"] == certificate_id and meta["expirationDate"] == apple.expiration,
          "metadane wskazują certyfikat i datę ważności")
    check(store.files[asc.STORE_KEY].startswith(b"-----BEGIN ENCRYPTED PRIVATE KEY-----"),
          "klucz w zapisie jest zaszyfrowany")
    check(store.files[asc.STORE_CERT] == apple.certificates[certificate_id]["content"], "certyfikat w zapisie")
    check("zapisany w gałęzi" in output and secret not in output, "komunikat o zapisie, bez hasła")
    for content in store.files.values():
        check(secret.encode() not in content and env["ASC_KEY_P8"].splitlines()[1].encode() not in content,
              "w zapisie nie ma hasła ani klucza API")

    # Drugi test wstępny: ten sam certyfikat, zero żądań tworzenia i unieważniania.
    apple.calls.clear()
    code, report, apple, output = run_preflight(env, apple, store)
    check(code == 0 and "z zapisu" in output, "drugi przebieg bierze certyfikat z zapisu")
    check(not apple.made("POST", "/v1/certificates") and not apple.made("DELETE", "/v1/certificates")
          and store.writes == 1, "drugi przebieg: bez nowego certyfikatu, bez unieważnień, bez zapisu")
    check(list(apple.certificates) == [certificate_id] and apple.profiles == {}, "na koncie bez zmian")

    # Zadanie macOS: tylko odczyt. Klucz i certyfikat lądują w katalogu, sprzątanie zostawia certyfikat.
    reader = FakeStore(writable=False, files=store.files)
    directory = os.path.join(work, "stored-read")
    report, _ = new_report()
    state = asc.provision(env, report, directory, apple, store=reader)
    check(state["certificateId"] == certificate_id and state["ownsCertificate"] is False, "przebieg używa trwałego")
    check(asc.key_matches_certificate(os.path.join(directory, "dist.key"), open(os.path.join(directory, "dist.cer"),
                                                                              "rb").read()),
          "odszyfrowany klucz pasuje do certyfikatu z Apple")
    profile = apple.made("POST", "/v1/profiles")[-1][2]["data"]
    check(profile["relationships"]["certificates"]["data"][0]["id"] == certificate_id, "profile na trwałym certyfikacie")
    asc.cleanup(new_report()[0], directory, apple, stale=False)
    check(list(apple.certificates) == [certificate_id] and apple.profiles == {} and reader.writes == 0,
          "sprzątanie po wysyłce: profile znikają, trwały certyfikat zostaje")
    check(not os.path.exists(os.path.join(directory, "dist.key")), "klucz usunięty z dysku runnera")

    # Certyfikat usunięty po stronie Apple (404): powstaje nowy, nie ma czego unieważniać.
    apple.certificates.clear()
    apple.calls.clear()
    code, _, apple, _ = run_preflight(env, apple, store)
    replaced = list(apple.certificates)
    check(code == 0 and len(replaced) == 1 and replaced[0] != certificate_id and store.writes == 2,
          "certyfikat nieznany Apple: nowy i nowy zapis")
    check(not apple.made("DELETE", "/v1/certificates"), "po 404 nie ma unieważnienia")

    # Kończy się ważność: wymiana, stary unieważniony dopiero po zapisie nowego (jeden mail).
    apple.certificates[replaced[0]]["expirationDate"] = "2026-12-20T00:00:00.000+00:00"
    apple.calls.clear()
    now = asc.parse_date("2026-12-09T08:00:00.000+00:00")
    report, stream = new_report()
    directory = os.path.join(work, "stored-renew")
    os.makedirs(directory)
    new_id, disposable = asc.ensure_certificate(env, report, directory, apple, store, now=now)
    check(not disposable and list(apple.certificates) == [new_id] and new_id != replaced[0] and store.writes == 3,
          "wygasający certyfikat wymieniony")
    check(len(apple.made("DELETE", "/v1/certificates")) == 1 and "jednego maila" in stream.getvalue(),
          "stary unieważniony raz, z uprzedzeniem o mailu")
    check(json.loads(store.files[asc.STORE_META])["createdAt"] == "2026-12-09T08:00:00Z", "data utworzenia w zapisie")
    apple.certificates[new_id]["expirationDate"] = "2028-02-01T00:00:00.000+00:00"
    apple.calls.clear()
    asc.ensure_certificate(env, new_report()[0], directory, apple, store, now=now)
    check(not apple.made("POST", "/") and not apple.made("DELETE", "/"), "ponad 30 dni ważności: bez wymiany")

    # Zmieniony klucz API: zapisanego klucza nie da się odszyfrować.
    other = os.path.join(work, "rotated")
    os.makedirs(other)
    rotated = dict(base_env(make_test_key(other)[0]), BUILD_NUMBER="2612090901")
    reader = FakeStore(writable=False, files=store.files)
    apple.calls.clear()
    report, _ = new_report()
    directory = os.path.join(work, "rotated-read")
    state = asc.provision(rotated, report, directory, apple, store=reader)
    check(state["ownsCertificate"] is True and state["certificateId"] != new_id and len(report.warnings) == 1
          and "jednorazowego" in report.warnings[0], "tylko odczyt + zły klucz: certyfikat jednorazowy z ostrzeżeniem")
    check(new_id in apple.certificates and not apple.made("DELETE", "/"), "trwałego certyfikatu nikt nie rusza")
    asc.cleanup(new_report()[0], directory, apple, stale=False)
    check(list(apple.certificates) == [new_id], "jednorazowy unieważniony po przebiegu, trwały został")
    apple.calls.clear()
    code, _, apple, output = run_preflight(rotated, apple, store)
    check(code == 0 and len(apple.certificates) == 1 and new_id not in apple.certificates
          and "odszyfrować" in output, "zapis + zły klucz: wymiana certyfikatu")
    check(asc.decrypt_key(store.files[asc.STORE_KEY], os.path.join(work, "rotated.key"),
                          asc.signing_passphrase(rotated)), "nowy zapis otwiera się nowym kluczem API")

    # Zapisu nie da się wypchnąć: nowy certyfikat cofnięty, stary (jeśli był) zostaje.
    apple = FakeApple(ca=ca)
    broken = FakeStore()
    broken.write_error = "nie udało się wypchnąć gałęzi"
    code, report, apple, _ = run_preflight(env, apple, broken)
    check(code == 1 and "nie udało się zapisać" in report.errors[0] and "cofnięty" in report.errors[0],
          "nieudany zapis: czytelny błąd")
    check(apple.certificates == {} and apple.profiles == {} and broken.files == {}, "nieudany zapis: konto czyste")

    # Gałęzi nie da się odczytać: przy zapisie błąd bez tworzenia czegokolwiek, przy odczycie certyfikat jednorazowy.
    apple = FakeApple(ca=ca)
    offline = FakeStore()
    offline.read_error = "nie udało się sprawdzić gałęzi"
    code, report, apple, _ = run_preflight(env, apple, offline)
    check(code == 1 and asc.SIGNING_BRANCH in report.errors[0] and not apple.made("POST", "/v1/certificates"),
          "nieczytelna gałąź przy zapisie: błąd, bez nowego certyfikatu")
    offline.writable = False
    report, _ = new_report()
    state = asc.provision(env, report, os.path.join(work, "offline"), apple, store=offline)
    check(state["ownsCertificate"] is True and len(report.warnings) == 1, "nieczytelna gałąź przy odczycie: jednorazowy")

    # Apple nie odpowiada na pytanie o certyfikat: to nie powód do wymiany.
    apple = FakeApple(ca=ca)
    store = FakeStore()
    run_preflight(env, apple, store)
    kept = list(apple.certificates)
    apple.fail[("GET", "/v1/certificates/")] = (500, None)
    apple.calls.clear()
    code, report, apple, _ = run_preflight(env, apple, store)
    check(code == 1 and "zapisanego certyfikatu" in report.errors[0] and list(apple.certificates) == kept
          and not apple.made("POST", "/v1/certificates") and store.writes == 1,
          "błąd API przy sprawdzaniu: certyfikat zostaje, nic nowego nie powstaje")
    apple.fail.clear()

    # Klucz w zapisie otwiera się właściwym hasłem, ale nie należy do certyfikatu (podmieniony plik): nie używamy go.
    swapped = FakeStore(writable=False, files=dict(store.files, **{
        asc.STORE_KEY: asc.encrypt_key(os.path.join(work, "stranger.key"), secret)}))
    report, _ = new_report()
    directory = os.path.join(work, "swapped")
    state = asc.provision(env, report, directory, apple, store=swapped)
    check(state["ownsCertificate"] is True and state["certificateId"] not in kept and len(report.warnings) == 1,
          "klucz niepasujący do certyfikatu: przebieg na jednorazowym")
    asc.cleanup(new_report()[0], directory, apple, stale=False)
    check(list(apple.certificates) == kept, "po takim przebiegu trwały certyfikat nadal jest")

    # Zapis wskazuje cudzy certyfikat (np. deweloperski): nie ruszamy go, tworzymy własny.
    apple.certificates["C-dev"] = {"certificateType": "DEVELOPMENT", "content": b"x", "expirationDate": apple.expiration}
    foreign = FakeStore(files={asc.STORE_META: json.dumps({"certificateId": "C-dev"}).encode(),
                               asc.STORE_KEY: store.files[asc.STORE_KEY]})
    apple.calls.clear()
    code, _, apple, _ = run_preflight(env, apple, foreign)
    check(code == 0 and "C-dev" in apple.certificates and not apple.made("DELETE", "/v1/certificates"),
          "certyfikat innego typu z zapisu nie jest unieważniany")
    for bad in [b"{", json.dumps({"certificateId": "../apps"}).encode(), json.dumps({"certificateId": 7}).encode()]:
        check(asc.stored_certificate(apple, {asc.STORE_META: bad, asc.STORE_KEY: b"x"}, secret, work) == (None, "missing"),
              "uszkodzone metadane znaczą: brak zapisu")

    check(asc.make_store({}) is None and asc.make_store({"SIGNING_STORE": "tak"}) is None, "bez SIGNING_STORE: brak zapisu")
    check(asc.make_store({"SIGNING_STORE": "write"}).writable and not asc.make_store({"SIGNING_STORE": " Read "}).writable,
          "SIGNING_STORE: write albo read")


def test_git_store(work):
    """Store na prawdziwym git: lokalne repozytorium --bare udaje GitHuba."""
    remote = os.path.join(work, "remote.git")
    clone = os.path.join(work, "clone")
    git = lambda *arguments: subprocess.run(["git"] + list(arguments), capture_output=True, text=True,  # noqa: E731
                                            check=True).stdout.strip()
    git("init", "-q", "--bare", remote)
    git("init", "-q", clone)
    git("-C", clone, "remote", "add", "origin", remote)
    store = asc.Store(clone, writable=True)
    check(store.read() == {}, "brak gałęzi to pusty zapis, nie błąd")
    files = {asc.STORE_META: b'{"certificateId": "C1"}\n', asc.STORE_CERT: b"\x30\x82\x00\xff binarne",
             asc.STORE_KEY: b"-----BEGIN ENCRYPTED PRIVATE KEY-----\n", "README.md": "opis ąę".encode("utf-8")}
    store.write(files, "Pierwszy zapis")
    check(git("--git-dir", remote, "rev-list", "--count", asc.SIGNING_BRANCH) == "1", "gałąź ma jeden commit")
    expected = {name: content for name, content in files.items() if name != "README.md"}
    check(store.read() == expected, "odczyt zwraca zapisane pliki bajt w bajt")
    store.write(dict(files, **{asc.STORE_META: b'{"certificateId": "C2"}\n'}), "Drugi zapis")
    check(git("--git-dir", remote, "rev-list", "--count", asc.SIGNING_BRANCH) == "1", "nowy zapis zastępuje historię")
    second = os.path.join(work, "clone2")
    git("init", "-q", second)
    git("-C", second, "remote", "add", "origin", remote)
    check(asc.Store(second, writable=False).read()[asc.STORE_META] == b'{"certificateId": "C2"}\n',
          "inny klon (zadanie macOS) widzi nowy zapis")
    check(git("--git-dir", remote, "ls-tree", "--name-only", asc.SIGNING_BRANCH).split()
          == ["README.md", asc.STORE_CERT, asc.STORE_KEY, asc.STORE_META], "w gałęzi tylko cztery pliki")
    lost = asc.Store(clone, writable=True, remote=os.path.join(work, "nie-ma.git"))
    for action in (lost.read, lambda: lost.write(files, "x")):
        try:
            action()
            check(False, "niedostępne repozytorium powinno dać StoreError")
        except asc.StoreError as error:
            check("nie-ma.git" not in str(error), "komunikat bez adresu repozytorium")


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


DRIVING_TASK = "com.apple.developer.carplay-driving-task"


def write_entitlements(path, carplay=()):
    """Plik uprawnień aplikacji na potrzeby testu — testy nie zależą od tego, co akurat jest w repozytorium."""
    content = {asc.GROUPS_ENTITLEMENT: [asc.DEFAULT_GROUP_ID], asc.KVS_ENTITLEMENT: "$(TeamIdentifierPrefix)x"}
    for key in carplay:
        content[key] = True
    with open(path, "wb") as handle:
        plistlib.dump(content, handle)


def read_env(directory, names):
    """Wartości z signing.env tak, jak zobaczy je bash w ci/ios/testflight.sh."""
    script = 'source "$1" && shift && for name in "$@"; do printf "%s=[%s]\\n" "$name" "${!name}"; done'
    shell = subprocess.run(["bash", "-c", script, "bash", os.path.join(directory, "signing.env")] + list(names),
                           capture_output=True, text=True, check=False)
    return shell.stdout.splitlines()


def test_carplay(work, key_path):
    parking = "com.apple.developer.carplay-parking"
    check(asc.carplay_keys({DRIVING_TASK: True, parking: False, asc.KVS_ENTITLEMENT: "x", "inne": True}) == [DRIVING_TASK]
          and asc.carplay_keys(None) == [], "uprawnienia CarPlay: tylko włączone klucze z rodziny carplay")
    profile = asc.profile_plist(make_profile([asc.DEFAULT_GROUP_ID], carplay=(parking,)))
    check(asc.carplay_status(profile, {DRIVING_TASK: True}) == ([], [DRIVING_TASK], [parking])
          and asc.carplay_status(profile, {}) == ([], [], [parking])
          and asc.carplay_status(None, {DRIVING_TASK: True}) == ([], [DRIVING_TASK], []),
          "porównanie uprawnień aplikacji z profilem")
    check(asc.declared_entitlements(os.path.join(work, "nie-ma.entitlements")) == {}, "brak pliku uprawnień to brak uprawnień")
    # Aplikacja może prosić tylko o jedną kategorię CarPlay — Apple nie pozwala ich łączyć.
    check(asc.carplay_keys(asc.declared_entitlements(REPO_ENTITLEMENTS)) == [DRIVING_TASK],
          "ios/Config/MyMultiParcels.entitlements: jedna kategoria CarPlay (driving task)")

    env = dict(base_env(key_path), BUILD_NUMBER="2612101900")
    previous = asc.APP_ENTITLEMENTS
    asc.APP_ENTITLEMENTS = os.path.join(work, "carplay.entitlements")
    try:
        write_entitlements(asc.APP_ENTITLEMENTS, carplay=(DRIVING_TASK,))

        # Zgoda Apple jest, ale uprawnienie nie zostało jeszcze zaznaczone przy identyfikatorze: build bez CarPlay.
        report, stream = new_report()
        directory = os.path.join(work, "carplay-missing")
        state = asc.provision(env, report, directory, FakeApple())
        check(state["carplay"] == {"ready": [], "missing": [DRIVING_TASK]}, "stan: uprawnienia CarPlay brakuje w profilu")
        check(len(report.warnings) == 1 and not report.errors and DRIVING_TASK in report.warnings[0]
              and "developer.apple.com" in report.warnings[0] and asc.DEFAULT_BUNDLE_ID in report.warnings[0]
              and "Save" in report.warnings[0], "brak uprawnienia w profilu: ostrzeżenie mówi, co kliknąć")
        check(read_env(directory, ["CARPLAY_READY", "CARPLAY_MISSING"])
              == ["CARPLAY_READY=[]", "CARPLAY_MISSING=[%s]" % DRIVING_TASK], "signing.env: uprawnienie do pominięcia")

        # Uprawnienie zaznaczone w portalu: profil je ma, build idzie z aplikacją CarPlay.
        apple = FakeApple()
        apple.carplay = (DRIVING_TASK,)
        report, stream = new_report()
        directory = os.path.join(work, "carplay-ready")
        state = asc.provision(env, report, directory, apple)
        check(state["carplay"] == {"ready": [DRIVING_TASK], "missing": []} and not report.warnings and not report.errors,
              "profil z uprawnieniem CarPlay: bez ostrzeżeń")
        check("INFO: CarPlay: profil aplikacji ma uprawnienie %s" % DRIVING_TASK in stream.getvalue(),
              "profil z uprawnieniem CarPlay: informacja przy przebiegu")
        check(read_env(directory, ["CARPLAY_READY", "CARPLAY_MISSING"])
              == ["CARPLAY_READY=[%s]" % DRIVING_TASK, "CARPLAY_MISSING=[]"], "signing.env: uprawnienie gotowe")
        widget = asc.profile_plist(open(os.path.join(directory, "widget.mobileprovision"), "rb").read())
        check(asc.carplay_keys(widget["Entitlements"]) == [], "widżet nie dostaje uprawnienia CarPlay")

        # Apple przyznał inną kategorię niż ta w pliku aplikacji: ostrzeżenie ją wymienia.
        apple = FakeApple()
        apple.carplay = (parking,)
        report, _ = new_report()
        asc.provision(env, report, os.path.join(work, "carplay-other"), apple)
        check(len(report.warnings) == 1 and parking in report.warnings[0] and DRIVING_TASK in report.warnings[0],
              "inna kategoria w profilu: ostrzeżenie wymienia obie")

        # Aplikacja bez CarPlay: nic do sprawdzania i nic do zgłaszania, cokolwiek jest w profilu.
        write_entitlements(asc.APP_ENTITLEMENTS)
        report, stream = new_report()
        directory = os.path.join(work, "carplay-none")
        state = asc.provision(env, report, directory, apple)
        check(state["carplay"] == {"ready": [], "missing": []} and not report.warnings
              and "CarPlay" not in stream.getvalue(), "aplikacja bez CarPlay: cisza")
        check(read_env(directory, ["CARPLAY_READY", "CARPLAY_MISSING"]) == ["CARPLAY_READY=[]", "CARPLAY_MISSING=[]"],
              "signing.env: puste wartości CarPlay")

        # Test wstępny mówi to samo co wysyłka, więc brak uprawnienia widać bez zużywania minut macOS.
        write_entitlements(asc.APP_ENTITLEMENTS, carplay=(DRIVING_TASK,))
        code, report, _, _ = run_preflight(env)
        check(code == 0 and len(report.warnings) == 1 and DRIVING_TASK in report.warnings[0],
              "test wstępny: brak uprawnienia CarPlay to ostrzeżenie, nie błąd")
    finally:
        asc.APP_ENTITLEMENTS = previous


def test_client_retries(key_path):
    notes = []
    client = asc.Client("token", sleep=lambda seconds: None, log=notes.append)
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
    notes.clear()
    answers[:] = [(0, None), (0, None), (0, None)]
    check(client.delete("/v1/x")[0] == 0 and len(seen) == 3, "po trzech próbach wraca błąd")
    check(len(notes) == 3 and all("brak odpowiedzi" in note and "DELETE /v1/x" in note for note in notes)
          and "próba 3 z 3" in notes[-1], "każda nieudana próba zostawia ślad w logu")
    notes.clear()
    answers[:] = [(200, {})]
    check(client.get("/v1/x", {"filter[name]": "tajne"})[0] == 200 and not notes, "udane żądanie: cisza")
    answers[:] = [(503, None), (200, {})]
    client.get("/v1/x", {"filter[name]": "tajne"})
    check(len(notes) == 1 and "odpowiedź 503" in notes[0] and "tajne" not in notes[0],
          "ślad w logu podaje ścieżkę bez parametrów")
    answers[:] = [(0, None)]
    notes.clear()
    check(client.post("/v1/x", {})[0] == 0 and len(notes) == 1 and "próba 1 z 1" in notes[0],
          "POST bez odpowiedzi: jedna próba i ślad w logu")

    # Zegar: różnica względem nagłówka Date z odpowiedzi Apple.
    now = asc.parse_date("2026-12-09T08:22:40.000+00:00")
    check(asc.clock_offset("Wed, 09 Dec 2026 08:22:37 GMT", now) == 3, "zegar runnera 3 s do przodu")
    check(asc.clock_offset("Wed, 09 Dec 2026 08:23:40 GMT", now + 0.4) == -60, "zegar runnera minutę do tyłu")
    check(asc.clock_offset(None, now) is None and asc.clock_offset("śmieci", now) is None, "brak nagłówka: nie wiadomo")
    client._note_clock({"Date": "Wed, 09 Dec 2026 08:22:37 GMT"})
    first = client.clock_offset
    client._note_clock({"Date": "Wed, 09 Dec 2020 08:22:37 GMT"})
    check(first is not None and client.clock_offset == first, "różnica zegara zapamiętana z pierwszej odpowiedzi")
    for offset, warned in ((2, False), (-45, True), (None, False)):
        report, stream = new_report()
        client.clock_offset = offset
        asc.report_clock(client, report)
        check(bool(report.warnings) == warned and (offset is None) == (stream.getvalue() == ""),
              "komunikat o zegarze dla różnicy %r" % offset)
    asc.report_clock(FakeApple(), new_report()[0])  # atrapa bez pomiaru: bez błędu


def test_annotations():
    stream = io.StringIO()
    report = asc.Report(stream=stream, annotations=True)
    report.error("100% pewności\ndruga linia")
    check(stream.getvalue() == "::error::100%25 pewności%0Adruga linia\n", "adnotacja z poprawnym kodowaniem")
    stream = io.StringIO()
    report = asc.Report(stream=stream, annotations=True)
    report.notice("CarPlay gotowy")
    check(stream.getvalue() == "::notice::CarPlay gotowy\n" and not report.warnings and not report.errors,
          "informacja jako adnotacja, bez wpływu na wynik")


def test_tool_limits(work):
    """Zawieszone polecenie kończy się błędem po limicie, a nie czeka do końca zadania."""
    started = time.time()
    hung = asc.run_tool([sys.executable, "-c", "import time; time.sleep(30)"], timeout=1)
    check(hung.returncode == asc.TIMED_OUT and time.time() - started < 10, "polecenie ucięte po limicie czasu")
    asking = asc.run_tool([sys.executable, "-c", "import sys; sys.exit(7 if sys.stdin.read() == '' else 0)"],
                          timeout=10)
    check(asking.returncode == 7, "polecenie bez danych dostaje puste wejście zamiast czekać")
    fed = asc.run_tool([sys.executable, "-c", "import sys; sys.stdout.write(sys.stdin.read().upper())"], data=b"abc")
    check(fed.returncode == 0 and fed.stdout == b"ABC", "dane wejściowe nadal trafiają do polecenia")
    try:
        asc.run_tool([os.path.join(work, "nie-ma-takiego-polecenia")])
        check(False, "brak narzędzia powinien dać OSError")
    except OSError:
        pass

    store = asc.Store(work, writable=True)
    previous = asc.run_tool
    asc.run_tool = lambda arguments, data=None, env=None, timeout=None: subprocess.CompletedProcess(
        arguments, asc.TIMED_OUT, b"", b"")
    try:
        for action in (store.read, lambda: store.write({"a": b"b"}, "x")):
            try:
                action()
                check(False, "git bez odpowiedzi powinien dać StoreError")
            except asc.StoreError as error:
                check("nie odpowiedział" in str(error), "komunikat mówi, że git nie odpowiedział")
        check(asc.run_openssl(["version"]).returncode == asc.TIMED_OUT, "openssl bez odpowiedzi: wynik z kodem błędu")
    finally:
        asc.run_tool = previous


IPS_LOG = "\n".join([
    json.dumps({"app_name": "MyMultiParcels", "app_version": "1.0", "build_version": "2612110721",
                "os_version": "iPhone OS 26.2 (23C55)", "incident_id": "AAAA-BBBB", "bug_type": "309"}),
    json.dumps({
        "crashReporterKey": "0123456789abcdef",
        "exception": {"codes": "0x0000000000000000, 0x0000000000000000", "type": "EXC_CRASH", "signal": "SIGABRT"},
        "termination": {"namespace": "SIGNAL", "code": 6, "indicator": "Abort trap: 6"},
        "asi": {"libsystem_c.dylib": ["abort() called"]},
        "usedImages": [{"name": "CoreFoundation"}, {"name": "CarPlay"}, {"name": "MyMultiParcels"},
                       {"name": "libdispatch.dylib"}],
        "lastExceptionBacktrace": [
            {"imageIndex": 0, "imageOffset": 100, "symbol": "__exceptionPreprocess", "symbolLocation": 164},
            {"imageIndex": 1, "imageOffset": 200, "symbol": "-[CPInterfaceController setRootTemplate:]",
             "symbolLocation": 12},
            {"imageIndex": 2, "imageOffset": 4242},
            {"imageIndex": 3, "imageOffset": 300, "symbol": "_dispatch_lane_serial_drain", "symbolLocation": 8}],
        "faultingThread": 0,
        "threads": [{"triggered": True, "queue": "com.apple.main-thread",
                     "frames": [{"imageIndex": 0, "imageOffset": 1, "symbol": "__pthread_kill",
                                 "symbolLocation": 8}] * 30},
                    {"frames": [{"imageIndex": 3, "imageOffset": 9, "symbol": "inny_watek", "symbolLocation": 0}]}],
    })])

TEXT_LOG = """Incident Identifier: 11111111-2222
CrashReporter Key:   abcdef0123
Hardware Model:      iPhone17,1
Version:             1.0 (2612110721)
OS Version:          iPhone OS 26.2 (23C55)

Exception Type:  EXC_CRASH (SIGABRT)
Exception Codes: 0x0000000000000000, 0x0000000000000000
Termination Reason: SIGNAL 6 Abort trap: 6
Triggered by Thread:  0

Last Exception Backtrace:
0   CoreFoundation                0x18c0 __exceptionPreprocess + 164
1   CarPlay                       0x1f00 -[CPTemplateApplicationScene _deliverInterfaceControllerToDelegate] + 300

Thread 0 name:   Dispatch queue: com.apple.main-thread
Thread 0 Crashed:
0   libsystem_kernel.dylib        0x1d00 __pthread_kill + 8
1   libsystem_c.dylib             0x1e00 abort + 180

Thread 1:
0   libsystem_kernel.dylib        0x1d10 inny_watek + 8
"""


def test_crash_summary():
    lines = asc.crash_summary(IPS_LOG)
    text = "\n".join(lines)
    check(lines[0] == "Aplikacja 1.0 (2612110721), system iPhone OS 26.2 (23C55)", "ips: wersja aplikacji i systemu")
    check("Exception Type: EXC_CRASH (SIGABRT)" in lines, "ips: rodzaj wyjątku")
    check("Termination: SIGNAL 6 Abort trap: 6" in lines, "ips: powód zakończenia")
    check("libsystem_c.dylib: abort() called" in lines, "ips: informacja systemu")
    check(" 1 CarPlay -[CPInterfaceController setRootTemplate:] + 12" in lines, "ips: ramka z symbolem")
    check(" 2 MyMultiParcels +4242" in lines, "ips: ramka aplikacji bez symbolu ma przesunięcie")
    check(" 3 libdispatch.dylib _dispatch_lane_serial_drain + 8" in lines, "ips: zwykła ramka nie jest wycinana")
    check(text.count("__pthread_kill") == 10, "ips: przy śladzie wyjątku wątek pokazuje tylko początek")
    check("inny_watek" not in text, "ips: tylko wątek, który padł")
    check("0123456789abcdef" not in text and "AAAA-BBBB" not in text, "ips: bez identyfikatorów urządzenia")

    lines = asc.crash_summary(TEXT_LOG)
    text = "\n".join(lines)
    check("Exception Type:  EXC_CRASH (SIGABRT)" in lines, "tekst: rodzaj wyjątku")
    check("Termination Reason: SIGNAL 6 Abort trap: 6" in lines, "tekst: powód zakończenia")
    check("_deliverInterfaceControllerToDelegate" in text, "tekst: ślad wyjątku")
    check("__pthread_kill" in text and "abort + 180" in text, "tekst: wątek, który padł")
    check("inny_watek" not in text, "tekst: tylko wątek, który padł")
    check("abcdef0123" not in text and "11111111-2222" not in text, "tekst: bez identyfikatorów urządzenia")
    check("Version:             1.0 (2612110721)" in lines, "tekst: wersja aplikacji")

    lines = asc.crash_summary("coś zupełnie innego\nCrashReporter Key: tajne\ndruga linia")
    check(lines == ["coś zupełnie innego", "druga linia"], "nieznany format: początek bez linii z identyfikatorem")
    check(asc.crash_summary("") == [], "pusty zapis: brak linii")

    parts = asc.notice_parts("Tytuł", ["x" * 50] * 10, limit=200)
    check(len(parts) == 4 and parts[0].startswith("Tytuł (część 1 z 4)\n"), "adnotacja: podział na części")
    check(all(len(part) < 260 for part in parts), "adnotacja: części mieszczą się w limicie")
    check(asc.notice_parts("Tytuł", ["a", "b"]) == ["Tytuł\na\nb"], "adnotacja: krótki opis w jednej części")
    check(asc.notice_parts("Tytuł", []) == [], "adnotacja: nic do pokazania")


def run_crashes(env, apple):
    report, stream = new_report()
    code = asc.crashes(env, report, client_factory=lambda token: apple)
    return code, report, stream.getvalue()


def test_crashes(key_path):
    env = base_env(key_path)
    apple = FakeApple()
    code, report, output = run_crashes(env, apple)
    check(code == 0 and "brak przesłanych zapisów awarii" in output, "awarie: brak zgłoszeń to informacja, nie błąd")

    apple = FakeApple()
    apple.crashes = {
        "S1": {"attributes": {"createdDate": "2026-12-11T07:40:00Z", "deviceModel": "iPhone17,1",
                              "osVersion": "26.2", "appUptimeInMilliseconds": 1234,
                              "comment": "pada  w\naucie", "email": "ktos@example.com"}, "log": IPS_LOG},
        "S2": {"attributes": {"createdDate": "2026-12-10T10:00:00Z", "deviceModel": "iPhone17,1",
                              "osVersion": "26.2"}, "log": None},
    }
    code, report, output = run_crashes(env, apple)
    check(code == 0, "awarie: kod 0")
    check("zgłoszenia awarii (2, od najnowszego)" in output, "awarie: przegląd zgłoszeń")
    check("2026-12-11T07:40:00Z — build 2612110721, iPhone17,1, iOS 26.2, działała 1.2 s, z komentarzem testera"
          in output, "awarie: wiersz przeglądu")
    check("Awaria z 2026-12-11T07:40:00Z" in output and "Exception Type: EXC_CRASH (SIGABRT)" in output,
          "awarie: opis zapisu")
    check("Komentarz testera: pada w aucie" in output, "awarie: komentarz w jednej linii")
    check("Awaria z 2026-12-10T10:00:00Z: nie udało się pobrać zapisu" in output and len(report.warnings) == 1,
          "awarie: brak zapisu to ostrzeżenie")
    check("ktos@example.com" not in output, "awarie: adres e-mail nie trafia do logu")
    listing = apple.made("GET", "/v1/apps/1/betaFeedbackCrashSubmissions")[0][2]
    check("email" not in listing["fields[betaFeedbackCrashSubmissions]"]
          and "tester" not in listing["fields[betaFeedbackCrashSubmissions]"]
          and listing["include"] == "build", "awarie: nie prosimy o adres e-mail ani dane testera")

    apple = FakeApple()
    apple.fail[("GET", "/v1/apps/1/betaFeedbackCrashSubmissions")] = (403, {"errors": [{"title": "Forbidden"}]})
    code, report, output = run_crashes(env, apple)
    check(code == 1 and "Nie udało się pobrać zgłoszeń awarii" in output and "Forbidden" in output,
          "awarie: odmowa API to błąd z opisem")

    apple = FakeApple()
    apple.app_bundle = "com.example.inna"
    code, report, output = run_crashes(env, apple)
    check(code == 1 and "Nie udało się znaleźć aplikacji" in output, "awarie: brak aplikacji to błąd")

    code, report, output = run_crashes({}, FakeApple())
    check(code == 1 and "Brakuje sekretów" in output, "awarie: brak sekretów to błąd")


def main():
    with tempfile.TemporaryDirectory() as work:
        # Pozostałe testy działają na pliku uprawnień bez CarPlay, niezależnie od zawartości repozytorium.
        asc.APP_ENTITLEMENTS = os.path.join(work, "app.entitlements")
        write_entitlements(asc.APP_ENTITLEMENTS)
        key_path = test_signature_roundtrip(work)
        test_der_conversion()
        test_normalize_key(key_path)
        test_write_key(work, key_path)
        test_preflight(key_path)
        test_provision_files(work, key_path)
        test_stale_cleanup()
        ca = test_key_encryption(work, key_path)
        test_stored_certificate(work, key_path, ca)
        test_git_store(work)
        test_profile_parsing()
        test_carplay(work, key_path)
        test_client_retries(key_path)
        test_tool_limits(work)
        test_annotations()
        test_crash_summary()
        test_crashes(key_path)
    if FAILURES:
        print("Niepowodzenia: %d" % len(FAILURES))
        return 1
    print("test_asc OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
