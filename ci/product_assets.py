"""Nagłówek i wyniki wyszukiwania w App Store. Bez usuwania grafik i wysyłania do oceny."""

import argparse
import hashlib
import os
from pathlib import Path
import struct
import sys
import time

import asc
from listing import editable_version, EDITABLE
from store_api import StoreAPI, StoreError, ref

sys.path.insert(0, str(Path(asc.ROOT) / 'tools'))
from store import STORE_LOCALES

HEADER = "PRODUCT_PAGE_HEADER_ASSET"
SEARCH = "APP_STORE_SEARCH_RESULTS_ASSET"
PROFILE = "DEFAULT_PROFILE"
CATEGORY = "CREATIVE_ASSETS"
IMAGES = "appAssetLibraryImages"
PLACEMENTS = "appAssetLibraryPlacements"
IMAGE_READY = {"COMPLETE", "PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "APPROVED"}
PLACEMENT_READY = {"ACTIVE", "PARENT_PREPARE_FOR_SUBMISSION", "PARENT_READY_FOR_REVIEW", "PARENT_APPROVED"}


def _artwork(file):
    # Wymiary z App Store Connect Help > Creative assets specifications. PNG RGB bez tRNS.
    content = Path(file).read_bytes()
    if (len(content) < 33 or content[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
            or content[25] != 2 or content[24] not in (8, 16)):
        raise StoreError("Oczekiwano pliku PNG RGB bez kanału alfa.")
    position = 33
    pixels = False
    while position + 12 <= len(content):
        length, chunk = struct.unpack_from(">I4s", content, position)
        position += 12 + length
        if chunk in (b"tRNS", b"acTL"):
            raise StoreError("Grafika nie może zawierać przezroczystości ani animacji.")
        if chunk == b"IDAT" and length:
            pixels = True
        if chunk == b"IEND":
            break
    if not pixels or chunk != b"IEND" or position != len(content):
        raise StoreError("Niepełny plik PNG.")

    # Apple nie udostępnia sumy kontrolnej w Asset Library. Obie nazwy identyfikują treść.
    name = "MMP-" + hashlib.sha256(content).hexdigest()[:26]
    attrs = {"fileName": name + ".png", "fileSize": len(content), "category": CATEGORY, "referenceName": name}
    return content, attrs, struct.unpack_from(">II", content, 16)


def _check_size(kind, size):
    width, height = size
    if size == (5244, 2950):  # uniwersalny format Apple
        return
    if kind == HEADER and size == (3840, 1646):
        return
    if kind == SEARCH and width * 2 == height * 3 and 1920 <= width <= 3840:
        return
    raise StoreError(f"Niepoprawny rozmiar {kind} ({width} x {height}).")


def _image(images, attrs):
    matches = [item for item in images if any(item["attributes"].get(key) == attrs[key]
                                               for key in ("fileName", "referenceName"))]
    if not matches:
        return None
    if len(matches) != 1 or any(matches[0]["attributes"].get(k) != v for k, v in attrs.items()):
        raise StoreError("Niejednoznaczna grafika w Asset Library. Zachowano oryginał.")
    return matches[0]


def _prepare_image(api, library, image, attrs, content):
    if not image:
        image = api.create(IMAGES, attrs, assetLibrary=library)
    url = f"/v1/{IMAGES}/{image['id']}"
    if image["attributes"]["state"] == "AWAITING_UPLOAD":
        if not image["attributes"].get("uploadOperations"):
            image = api.request("GET", url)["data"]
        if image["attributes"]["state"] == "AWAITING_UPLOAD":
            image = api.upload(image, content)
    for _ in range(60):
        state = image["attributes"]["state"]
        if state in IMAGE_READY:
            if not _image([image], attrs):
                raise StoreError("Apple nie potwierdziło tożsamości grafiki.")
            return image
        if state not in {"AWAITING_UPLOAD", "UPLOAD_COMPLETE"}:
            raise StoreError(f"Nie można użyć grafiki. Stan Apple {state}.")
        time.sleep(3)
        image = api.request("GET", url)["data"]
    raise StoreError("Apple jeszcze przetwarza grafikę. Ponowienie wznowi sprawdzanie.")


def _slots(api, loc):
    entries = api.list(f"/v1/appStoreVersionLocalizations/{loc['id']}/placements",
                       {"filter[placementType]": HEADER + "," + SEARCH, "include": "image", "limit": 200})
    result = {}
    for entry in entries:
        attrs = entry["attributes"]
        kind = attrs["placementType"]
        if kind not in {HEADER, SEARCH}:
            continue
        slot = (kind, attrs.get("placementGroup") or PROFILE)
        if slot in result:
            raise StoreError(f"Więcej niż jedna grafika w miejscu {kind}.")
        result[slot] = entry
    return result


def _check_slot(entry, image):
    if entry:
        linked = entry.get("relationships", {}).get("image", {}).get("data")
        if not image or linked != ref(image):
            raise StoreError("Miejsce w App Store zajmuje inny materiał. Zachowano oryginał.")
        state = entry["attributes"]["state"]
        if state not in PLACEMENT_READY and state != "ASSET_PROCESSING":
            raise StoreError(f"Nie można potwierdzić przypisania grafiki. Stan Apple {state}.")


def _confirm(api, loc, desired):
    for _ in range(30):
        actual = _slots(api, loc)
        ready = True
        for slot, image in desired.items():
            entry = actual.get(slot)
            _check_slot(entry, image)
            if not entry or entry["attributes"]["state"] not in PLACEMENT_READY:
                ready = False
        if ready:
            return
        time.sleep(2)
    raise StoreError("Apple nie potwierdziło przypisania grafiki do wersji językowej.")


def apply(api, app, placements):
    """Przyjmij listę (lokalizacja wersji, typ, profil, ścieżka PNG). Zwróć liczbę potwierdzonych miejsc."""
    files, assets, locales, slots = {}, {}, {}, {}
    for loc, kind, profile, file in placements:
        if loc["type"] != "appStoreVersionLocalizations" or kind not in {HEADER, SEARCH}:
            raise StoreError("Obsługiwane są tylko nagłówek i wyniki wyszukiwania dla lokalizacji wersji.")
        if profile not in {PROFILE, None}:
            raise StoreError("Wymagany jest profil DEFAULT_PROFILE.")
        if file not in files:
            files[file] = _artwork(file)
        content, attrs, size = files[file]
        _check_size(kind, size)
        name = attrs["referenceName"]
        assets[name] = content, attrs
        locales[loc["id"]] = loc
        per_locale = slots.setdefault(loc["id"], {})
        slot = (kind, profile or PROFILE)
        if slot in per_locale:
            raise StoreError(f"Powtórzone miejsce {kind} w jednej wersji językowej.")
        per_locale[slot] = name
    if not slots:
        raise StoreError("Brak grafik do przypisania.")

    library = api.request("GET", f"/v1/apps/{app['id']}/assetLibrary")["data"]
    if not library or library["type"] != "appAssetLibraries":
        raise StoreError("Apple nie zwróciło biblioteki grafik tej aplikacji.")
    existing = api.list(f"/v1/appAssetLibraries/{library['id']}/images", {"filter[category]": CATEGORY, "limit": 200})
    images = {name: _image(existing, attrs) for name, (_, attrs) in assets.items()}

    # Przed pierwszym zapisem sprawdź wszystkie języki, również przy wznowieniu przerwanego zadania.
    occupied = {}
    for key, loc in locales.items():
        occupied[key] = _slots(api, loc)
        for slot, name in slots[key].items():
            _check_slot(occupied[key].get(slot), images[name])

    for key, loc in locales.items():
        desired = {}
        for (kind, profile), name in slots[key].items():
            content, attrs = assets[name]
            image = _prepare_image(api, library, images[name], attrs, content)
            images[name] = image
            desired[(kind, profile)] = image
            if (kind, profile) in occupied[key]:
                continue
            try:
                api.create(PLACEMENTS, {"placementType": kind, "placementGroup": profile},
                           appStoreVersionLocalization=loc, image=image)
            except StoreError as exc:
                # Możliwy równoległy zapis lub utracona odpowiedź. Uznaj tylko ten sam obraz w tym samym miejscu.
                if exc.status not in {0, 409, 500, 502, 503, 504}:
                    raise
                entry = _slots(api, loc).get((kind, profile))
                if not entry:
                    raise
                _check_slot(entry, image)
        _confirm(api, loc, desired)
        print(f"Potwierdzono grafiki {loc.get('attributes', {}).get('locale', '')}", flush=True)
    return sum(map(len, slots.values()))


def prepare(api, number):
    app = api.app(os.environ.get("APP_BUNDLE_ID") or asc.DEFAULT_BUNDLE_ID)
    version, _ = editable_version(api, app, number, EDITABLE)
    rows = api.list(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")
    localized = {item["attributes"]["locale"]: item for item in rows}
    root = Path(asc.ROOT) / "AppStore" / "product"
    placements = []
    for lang, locales in STORE_LOCALES.items():
        for locale in locales:
            if locale not in localized:
                raise StoreError(f"Brak strony produktu dla {locale}.")
            item = localized[locale]
            placements.append((item, HEADER, PROFILE, root / "header.png"))
            placements.append((item, SEARCH, PROFILE, root / "search" / f"{lang}.png"))
    return apply(api, app, placements)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True)
    args = parser.parse_args()
    try:
        count = prepare(StoreAPI.from_env(), args.version)
        asc.Report().notice(f"Apple potwierdziło {count} przypisań nagłówka i grafiki wyszukiwania.")
    except (OSError, ValueError, StoreError) as error:
        asc.Report().error(str(error))
        sys.exit(1)
