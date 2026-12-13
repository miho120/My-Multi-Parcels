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

# Wyłącznie materiały z 0121966:AppStore/product. Identyfikator to prefiks SHA-256
# użyty przy pierwszym załadowaniu, a rozmiar i nazwa pliku muszą się również zgadzać.
PREVIOUS = {
    "header": ("MMP-f7737323e6c6e9b1ad3b20d4a0", 6692076),
    "cs": ("MMP-56d9f3c2c2fca751eb315831f4", 472882),
    "da": ("MMP-15b4a943deb9613cce212f0bd8", 461737),
    "de": ("MMP-1cc8eed83a8f05b61c011e2b1e", 470371),
    "el": ("MMP-a8a84ec38de564175da173b8b1", 470944),
    "en": ("MMP-7b375d646fa904d8419817e525", 466575),
    "es": ("MMP-88c541ed91edab32f486a8d9e5", 466124),
    "fi": ("MMP-4922cc8ab8c1940e58ef93d052", 471368),
    "fr": ("MMP-cda5e5181de0fd6d95b023573f", 464103),
    "hr": ("MMP-ab965fc4407ab1f39f2b0359c9", 466606),
    "hu": ("MMP-41e71d731e8faa023f786f6055", 470515),
    "it": ("MMP-d1de303aff95a4b47194b5a151", 468542),
    "nl": ("MMP-55b070bfb02ab1806c1ed59b26", 467068),
    "pl": ("MMP-f9a8f8262e36fa8f7b2ad4e0bd", 472670),
    "pt": ("MMP-9e63a11476b2eadc44ffc1281c", 462093),
    "ro": ("MMP-6fc2c12f3927183a0462285762", 461358),
    "sk": ("MMP-f247be9f497db7bf3ebdede1bd", 444981),
    "sl": ("MMP-2553704983fb429deb81d8cec6", 466798),
    "sv": ("MMP-b6d7a80e2d19739c461d0a7965", 460306),
    "uk": ("MMP-bb837ec41b4b66bc4d9b324e39", 478131),
}
DRAFT_STATES = {"PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW"}


def _metadata(name, size):
    return {"fileName": name + ".png", "fileSize": size, "category": CATEGORY, "referenceName": name}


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
    attrs = _metadata(name, len(content))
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


def _previous(loc, entry, images):
    locale = loc.get("attributes", {}).get("locale")
    language = next((lang for lang, group in STORE_LOCALES.items() if locale in group), None)
    attrs = entry["attributes"]
    if (language not in PREVIOUS or entry["type"] != PLACEMENTS or attrs.get("placementGroup") != PROFILE
            or attrs.get("mediaType") != "IMAGE" or attrs["state"] not in
            {"PARENT_PREPARE_FOR_SUBMISSION", "PARENT_READY_FOR_REVIEW", "ACTIVE"}):
        raise StoreError("Miejsce w App Store zajmuje inny materiał lub wersja nie jest szkicem.")
    key = "header" if attrs["placementType"] == HEADER else language
    old = _image(images, _metadata(*PREVIOUS[key]))
    _check_slot(entry, old)
    if old["attributes"]["state"] not in DRAFT_STATES | {"COMPLETE"}:
        raise StoreError("Poprzednia grafika nie jest już w szkicu.")
    return old


def _recheck(api, loc, slot, original, old):
    # Przed zamianą sprawdź wersję i język po stronie Apple oraz pierwotne ID przypisania.
    result = api.request("GET", f"/v1/appStoreVersionLocalizations/{loc['id']}", {"include": "appStoreVersion"})
    parent = result["data"]
    versions = [v for v in result.get("included", []) if v["type"] == "appStoreVersions"]
    if (ref(parent) != ref(loc) or parent["attributes"]["locale"] != loc["attributes"]["locale"]
            or len(versions) != 1 or versions[0]["attributes"]["appVersionState"] not in DRAFT_STATES
            or versions[0]["attributes"]["platform"] != "IOS"):
        raise StoreError("Nie udało się potwierdzić szkicu i języka przed zamianą grafiki.")
    image = api.request("GET", f"/v1/{IMAGES}/{old['id']}")["data"]
    current = _slots(api, loc).get(slot)
    if ref(current) != ref(original) or ref(_previous(loc, current, [image])) != ref(old):
        raise StoreError("Przypisanie zmieniło się podczas przygotowania grafik.")


def _confirm(api, loc, desired, previous=None):
    for _ in range(30):
        actual = _slots(api, loc)
        ready = True
        for slot, image in desired.items():
            entry = actual.get(slot)
            if previous and ref(entry) == ref(previous) and entry["relationships"]["image"]["data"] != ref(image):
                ready = False
                continue
            _check_slot(entry, image)
            if not entry or entry["attributes"]["state"] not in PLACEMENT_READY:
                ready = False
        if ready:
            return
        time.sleep(2)
    raise StoreError("Apple nie potwierdziło przypisania grafiki do wersji językowej.")


def _assign(api, loc, slot, image, original=None):
    attrs = {"placementType": slot[0], "placementGroup": slot[1]}
    rels = {"appStoreVersionLocalization": loc, "image": image}
    if original:
        rels["placementToSwapOut"] = original
    try:
        return api.create(PLACEMENTS, attrs, **rels)
    except StoreError as exc:
        if exc.status not in {0, 409, 500, 502, 503, 504}:
            raise
        entry = _slots(api, loc).get(slot)
        if not entry or ref(entry) == ref(original):
            raise
        _check_slot(entry, image)
        return entry


def _replace(api, loc, slot, image, original, old):
    _recheck(api, loc, slot, original, old)
    try:
        # Zamiana w jednym żądaniu zachowuje grafikę w bibliotece i nie opróżnia miejsca.
        _assign(api, loc, slot, image, original)
    except StoreError as exc:
        # W starszym wariancie API brak relacji zamiany. Błąd uprawnień, stanu,
        # konflikt lub brak odpowiedzi nie oznacza braku obsługi tej relacji.
        reason = str(exc).lower()
        if (exc.status not in {400, 409, 422} or "placementtoswapout" not in reason
                or not any(word in reason for word in ("unknown relationship", "not supported", "not a relationship",
                                                       "unexpected relationship", "not a valid relationship"))):
            raise
        _recheck(api, loc, slot, original, old)
        try:
            api.request("DELETE", f"/v1/{PLACEMENTS}/{original['id']}")
            _assign(api, loc, slot, image)
            _confirm(api, loc, {slot: image}, previous=original)
        except StoreError as failure:
            # Przy utraconej odpowiedzi nigdy nie nadpisuj nowego lub ręcznego przypisania.
            actual = _slots(api, loc).get(slot)
            if not actual:
                _assign(api, loc, slot, old)
                _confirm(api, loc, {slot: old})
                raise StoreError("Przywrócono poprzednią grafikę po błędzie zamiany.") from failure
            raise
        return
    _confirm(api, loc, {slot: image}, previous=original)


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
    occupied, replacements = {}, {}
    for key, loc in locales.items():
        occupied[key] = _slots(api, loc)
        for slot, name in slots[key].items():
            entry = occupied[key].get(slot)
            if entry and entry.get("relationships", {}).get("image", {}).get("data") != ref(images[name]):
                replacements[key, slot] = _previous(loc, entry, existing)
            else:
                _check_slot(entry, images[name])

    # Zanim ruszymy pierwsze istniejące przypisanie, wszystkie pliki muszą być gotowe.
    for name, (content, attrs) in assets.items():
        images[name] = _prepare_image(api, library, images[name], attrs, content)

    for key, loc in locales.items():
        desired = {slot: images[name] for slot, name in slots[key].items()}
        for slot, image in desired.items():
            if (key, slot) in replacements:
                _replace(api, loc, slot, image, occupied[key][slot], replacements[key, slot])
            elif slot not in occupied[key]:
                _assign(api, loc, slot, image)
        _confirm(api, loc, desired)
        print(f"Potwierdzono grafiki {loc.get('attributes', {}).get('locale', '')}", flush=True)
    return sum(map(len, slots.values()))


def prepare(api, number):
    app = api.app(os.environ.get("APP_BUNDLE_ID") or asc.DEFAULT_BUNDLE_ID)
    version, _ = editable_version(api, app, number, EDITABLE)
    rows = api.list(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")
    localized = {item["attributes"]["locale"]: item for item in rows}
    root = Path(asc.ROOT) / "store" / "apple" / "product"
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
