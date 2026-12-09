#!/usr/bin/env python3
"""Testy ci/asc.py — uruchamiane na Linuksie, bez sieci i bez prawdziwego klucza.

    python3 tools/test_asc.py
"""

import base64
import io
import json
import os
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


class FakeClient:
    """Atrapa API: odpowiedzi według ścieżki, zapis wykonanych żądań."""

    def __init__(self, responses):
        self.responses = responses
        self.calls = []

    def get(self, path, params=None):
        self.calls.append(("GET", path, params))
        return self.responses.get(path, (404, None))

    def delete(self, path):
        self.calls.append(("DELETE", path, None))
        return self.responses.get("DELETE " + path, (204, None))


def run_preflight(env, responses):
    stream = io.StringIO()
    report = asc.Report(stream=stream, annotations=False)
    client = FakeClient(responses)
    code = asc.preflight(env, report, client_factory=lambda token: client)
    return code, report, client, stream.getvalue()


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
    check(payload["exp"] - payload["iat"] == 600, "token ważny 10 minut")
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


def test_preflight(key_path):
    with open(key_path) as handle:
        pem = handle.read()
    env = {"ASC_KEY_ID": "ABCDE12345", "ASC_ISSUER_ID": "11111111-2222-3333-4444-555555555555",
           "ASC_KEY_P8": pem, "APPLE_TEAM_ID": "TEAM123456"}
    app = {"data": [{"id": "1", "attributes": {"bundleId": asc.DEFAULT_BUNDLE_ID, "name": "Multi Parcels"}}]}
    device = {"data": [{"id": "d1"}]}

    code, report, client, output = run_preflight({}, {})
    check(code == 1 and "ASC_KEY_ID" in report.errors[0] and "APPLE_TEAM_ID" in report.errors[0],
          "brak sekretów: lista brakujących")
    check(client.calls == [], "bez sekretów nie ma żadnych żądań")

    code, report, _, _ = run_preflight(dict(env, ASC_KEY_P8="śmieci"), {})
    check(code == 1 and "ASC_KEY_P8" in report.errors[0], "zły klucz: czytelny błąd")

    code, report, _, _ = run_preflight(env, {"/v1/apps": (401, None)})
    check(code == 1 and "401" in report.errors[0], "odrzucony klucz (401)")

    forbidden = {"errors": [{"title": "Forbidden", "detail": "A required agreement is missing or has expired."}]}
    code, report, _, _ = run_preflight(env, {"/v1/apps": (403, forbidden)})
    check(code == 1 and "Admin" in report.errors[0] and "agreement" in report.errors[0], "brak uprawnień (403)")

    code, report, _, _ = run_preflight(env, {"/v1/apps": (200, {"data": []})})
    check(code == 1 and asc.DEFAULT_BUNDLE_ID in report.errors[0], "brak rekordu aplikacji")

    other = {"data": [{"id": "2", "attributes": {"bundleId": asc.DEFAULT_BUNDLE_ID + ".Widget", "name": "X"}}]}
    code, _, _, _ = run_preflight(env, {"/v1/apps": (200, other)})
    check(code == 1, "podobny identyfikator to nie ta aplikacja")

    code, report, _, _ = run_preflight(env, {"/v1/apps": (200, app), "/v1/devices": (200, {"data": []})})
    check(code == 0 and len(report.warnings) == 1 and "urządzenia" in report.warnings[0],
          "brak urządzeń to ostrzeżenie, nie błąd")

    code, report, client, output = run_preflight(env, {"/v1/apps": (200, app), "/v1/devices": (200, device)})
    check(code == 0 and not report.errors and not report.warnings, "komplet: bez błędów i ostrzeżeń")
    check(client.calls[0][2]["filter[bundleId]"] == asc.DEFAULT_BUNDLE_ID, "zapytanie o właściwy identyfikator")
    check("Multi Parcels" in output, "nazwa aplikacji w wyniku")
    for secret in [pem.splitlines()[1], env["ASC_ISSUER_ID"], env["APPLE_TEAM_ID"]]:
        check(secret not in output, "wynik nie zawiera sekretów")

    custom = {"data": [{"id": "3", "attributes": {"bundleId": "pl.ktos.Paczki", "name": "Paczki"}}]}
    code, _, client, _ = run_preflight(dict(env, APP_BUNDLE_ID="pl.ktos.Paczki"),
                                       {"/v1/apps": (200, custom), "/v1/devices": (200, device)})
    check(code == 0 and client.calls[0][2]["filter[bundleId]"] == "pl.ktos.Paczki", "własny identyfikator aplikacji")

    code, report, _, _ = run_preflight(env, {"/v1/apps": (0, None), "/v1/devices": (0, None)})
    check(code == 0 and len(report.warnings) == 2, "błąd sieci nie blokuje builda")

    code, report, _, _ = run_preflight(dict(env, APPLE_TEAM_ID="zły"),
                                       {"/v1/apps": (200, app), "/v1/devices": (200, device)})
    check(code == 0 and any("APPLE_TEAM_ID" in text for text in report.warnings), "dziwny Team ID: ostrzeżenie")


def test_annotations():
    stream = io.StringIO()
    report = asc.Report(stream=stream, annotations=True)
    report.error("100% pewności\ndruga linia")
    check(stream.getvalue() == "::error::100%25 pewności%0Adruga linia\n", "adnotacja z poprawnym kodowaniem")


def test_keychain_parsing():
    identities = """
Policy: Code Signing
  Matching identities
  1) 0123456789ABCDEF0123456789ABCDEF01234567 "Apple Development: Created via API (ABCDE12345)"
  2) 89ABCDEF0123456789ABCDEF0123456789ABCDEF "Apple Distribution: Jan Kowalski (TEAM123456)"
  3) fedcba9876543210fedcba9876543210fedcba98 "iPhone Developer: Stary Certyfikat (OLD1234567)"
     3 identities found
"""
    hashes = asc.parse_identities(identities)
    check(hashes == {"0123456789ABCDEF0123456789ABCDEF01234567", "FEDCBA9876543210FEDCBA9876543210FEDCBA98"},
          "tylko tożsamości deweloperskie")
    listing = """SHA-256 hash: AA
SHA-1 hash: 0123456789ABCDEF0123456789ABCDEF01234567
-----BEGIN CERTIFICATE-----
AAAA
-----END CERTIFICATE-----
SHA-256 hash: BB
SHA-1 hash: 89ABCDEF0123456789ABCDEF0123456789ABCDEF
-----BEGIN CERTIFICATE-----
BBBB
-----END CERTIFICATE-----
"""
    pairs = asc.parse_certificates(listing)
    check([sha for sha, _ in pairs] == ["0123456789ABCDEF0123456789ABCDEF01234567",
                                        "89ABCDEF0123456789ABCDEF0123456789ABCDEF"], "skróty certyfikatów")
    check(pairs[0][1] == "-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n", "treść certyfikatu")


def test_revoke(key_path):
    with open(key_path) as handle:
        pem = handle.read()
    certificates = {"data": [
        {"id": "mine", "attributes": {"serialNumber": "7A1B2C", "certificateType": "DEVELOPMENT"}},
        {"id": "padded", "attributes": {"serialNumber": "00ff10", "certificateType": "IOS_DEVELOPMENT"}},
        {"id": "other-dev", "attributes": {"serialNumber": "999999", "certificateType": "DEVELOPMENT"}},
        {"id": "distribution", "attributes": {"serialNumber": "7A1B2C", "certificateType": "DISTRIBUTION"}},
    ]}
    check(asc.certificates_to_revoke(certificates["data"], ["7a1b2c", "FF10"]) == ["mine", "padded"],
          "dopasowanie po numerze seryjnym, tylko deweloperskie")
    check(asc.certificates_to_revoke(certificates["data"], []) == [], "pusta lista z runnera: nic do usunięcia")
    check(asc.certificates_to_revoke(certificates["data"], ["", "0"]) == [], "puste numery niczego nie dopasują")

    env = {"GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted", "ASC_KEY_ID": "ABCDE12345",
           "ASC_ISSUER_ID": "11111111-2222-3333-4444-555555555555", "ASC_KEY_P8": pem}

    def run(environment, serials, responses):
        client = FakeClient(responses)
        report = asc.Report(stream=io.StringIO(), annotations=False)
        code = asc.revoke_runner_certs(environment, report, client_factory=lambda token: client,
                                       serials_provider=lambda: serials)
        return code, client

    code, client = run(env, ["7A1B2C"], {"/v1/certificates": (200, certificates)})
    deletes = [call[1] for call in client.calls if call[0] == "DELETE"]
    check(code == 0 and deletes == ["/v1/certificates/mine"], "usuwany tylko certyfikat z runnera")

    code, client = run(dict(env, GITHUB_ACTIONS=""), ["7A1B2C"], {"/v1/certificates": (200, certificates)})
    check(code == 0 and client.calls == [], "poza GitHub Actions nic nie jest usuwane")

    code, client = run(dict(env, RUNNER_ENVIRONMENT="self-hosted"), ["7A1B2C"],
                       {"/v1/certificates": (200, certificates)})
    check(code == 0 and client.calls == [], "na własnym runnerze nic nie jest usuwane")

    code, client = run(env, [], {"/v1/certificates": (200, certificates)})
    check(code == 0 and client.calls == [], "bez certyfikatów na runnerze nie ma żądań")

    code, client = run(env, ["7A1B2C"], {"/v1/certificates": (500, None)})
    check(code == 0 and all(call[0] != "DELETE" for call in client.calls), "błąd API nie wywraca sprzątania")


def main():
    with tempfile.TemporaryDirectory() as work:
        key_path = test_signature_roundtrip(work)
        test_der_conversion()
        test_normalize_key(key_path)
        test_write_key(work, key_path)
        test_preflight(key_path)
        test_annotations()
        test_keychain_parsing()
        test_revoke(key_path)
    if FAILURES:
        print("Niepowodzenia: %d" % len(FAILURES))
        return 1
    print("test_asc OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
