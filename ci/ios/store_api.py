"""Wspólne operacje App Store Connect dla metadanych i subskrypcji (autoryzacja w asc.py)."""

import hashlib
import os
import re
import time
import urllib.parse
import urllib.request

import asc


class StoreError(Exception):
    def __init__(self, message, status=None):
        super().__init__(message)
        self.status = status


def review_issues(response):
    """Diagnostyka zgłoszenia bez wypisywania wartości pól i surowych odpowiedzi Apple."""
    topics = {
        "privacy": "prywatność aplikacji", "contentrights": "prawa do treści",
        "copyright": "prawa autorskie", "contact": "kontakt App Review",
        "firstname": "imię", "lastname": "nazwisko", "phone": "telefon", "email": "e-mail",
        "agreement": "umowa", "agerating": "klasyfikacja wieku",
        "trader": "status przedsiębiorcy", "encryption": "szyfrowanie", "exportcompliance": "eksport",
        "screenshot": "zrzuty ekranu", "subscription": "subskrypcje", "localization": "lokalizacja",
        "availability": "dostępność", "price": "cena", "build": "build", "demoaccount": "konto demo",
        "routing": "nawigacja", "supporturl": "adres pomocy",
        "category": "kategoria", "description": "opis", "tax": "podatki", "eula": "EULA",
    }
    found = set()

    def visit(node):
        if isinstance(node, dict):
            code = node.get("code")
            if isinstance(code, str) and re.fullmatch(r"[A-Z][A-Z0-9._-]{1,140}", code):
                found.add(code)
            for value in node.values():
                visit(value)
        elif isinstance(node, list):
            for value in node:
                visit(value)
        elif isinstance(node, str):
            text = re.sub("[^a-z]", "", node.lower())
            found.update(label for phrase, label in topics.items() if phrase in text)

    visit(response)
    return ", ".join(sorted(found)) or "Apple nie podało szczegółów"


def ref(item):
    return {"type": item["type"], "id": item["id"]} if item else None


def resource(kind, attrs, relationships):
    data = {"type": kind}
    if attrs is not None:
        data["attributes"] = attrs
    if relationships:
        data["relationships"] = {
            key: {"data": [ref(v) for v in value] if isinstance(value, list) else ref(value)}
            for key, value in relationships.items()
        }
    return data


class StoreAPI:
    def __init__(self, client, refresh=None):
        self.client = client
        self.refresh = refresh
        self.created = time.monotonic()

    @classmethod
    def from_env(cls):
        missing = [key for key in asc.REQUIRED[:3] if not os.environ.get(key, "").strip()]
        if missing:
            raise StoreError("Brakuje sekretów " + ", ".join(missing))

        def new_client():
            return asc.make_client(os.environ)

        return cls(new_client(), refresh=new_client)

    def request(self, method, path, params=None, body=None, optional=False):
        if self.refresh and time.monotonic() - self.created > 720:
            self.client = self.refresh()
            self.created = time.monotonic()
        status, response = self.client.request(method, path, params=params, body=body)
        if optional and method == "GET" and status == 404:
            return None
        if status not in (200, 201, 202, 204):
            # Apple potrafi zwrócić odrzuconą wartość pola kontaktowego w treści błędu.
            if path == "/v1/reviewSubmissionItems":
                raise StoreError(f"Apple HTTP {status} - {review_issues(response)}", status)
            if "reviewdetail" in path.lower():
                response = None
            raise StoreError(asc.failure(f"{method} {path.split('?')[0]}", status, response), status)
        return response

    def pages(self, path, params=None):
        """Każda strona zawiera własne zasoby powiązane w included."""
        visited = set()
        while path:
            if path in visited:
                raise StoreError("Powtarzający się odsyłacz w odpowiedzi App Store Connect.")
            visited.add(path)
            page = self.request("GET", path, params=params)
            yield page
            link = (page.get("links") or {}).get("next")
            if not link:
                break
            url = urllib.parse.urlsplit(link)
            if url.netloc and url.netloc != urllib.parse.urlsplit(asc.API).netloc:
                raise StoreError("Odrzucono odsyłacz poza App Store Connect.")
            path, params = url.path + "?" + url.query, None

    def list(self, path, params=None):
        return [item for page in self.pages(path, params) for item in page["data"]]

    def app(self, bundle_id):
        apps = self.list("/v1/apps", {"filter[bundleId]": bundle_id})
        matches = [a for a in apps if a["attributes"]["bundleId"] == bundle_id]
        if len(matches) != 1:
            raise StoreError(f"Nie znaleziono jednej aplikacji o identyfikatorze {bundle_id}.")
        return matches[0]

    def create(self, kind, attrs=None, *, version="v1", **relationships):
        data = resource(kind, attrs, relationships)
        return self.request("POST", f"/{version}/{kind}", body={"data": data})["data"]

    def patch(self, item, attrs=None, *, version="v1", **relationships):
        data = resource(item["type"], attrs, relationships)
        data["id"] = item["id"]
        path = f"/{version}/{item['type']}/{item['id']}"
        return self.request("PATCH", path, body={"data": data})["data"]

    def upload(self, item, content):
        """Wyślij zrzut partiami, bez tokena JWT w magazynie plików i bez URL-i z podpisem w logach."""
        operations = item["attributes"].get("uploadOperations") or []
        if not operations or sum(op["length"] for op in operations) != len(content):
            raise StoreError("Rozmiar zrzutu nie odpowiada rezerwacji Apple.")
        for op in operations:
            if not op["url"].startswith("https://") or op["method"] != "PUT":
                raise StoreError("Nieobsługiwana operacja przesyłania pliku.")
            start = op["offset"]
            chunk = content[start:start + op["length"]]
            headers = {h["name"]: h["value"] for h in op.get("requestHeaders") or []}
            request = urllib.request.Request(op["url"], data=chunk, headers=headers, method="PUT")
            for attempt in range(3):
                try:
                    with urllib.request.urlopen(request, timeout=90) as response:
                        if 200 <= response.status < 300:
                            break
                except OSError:
                    pass
                if attempt == 2:
                    raise StoreError(f"Nie udało się przesłać zrzutu {item['id']}.") from None
                time.sleep(2 ** attempt)
        if item["type"] == "appAssetLibraryImages":
            return self.patch(item, {"uploaded": True})
        # W starszym API zrzutów Apple wymaga MD5 jako sumy kontrolnej przesłanego pliku.
        return self.patch(item, {"uploaded": True, "sourceFileChecksum": hashlib.md5(content).hexdigest()})
