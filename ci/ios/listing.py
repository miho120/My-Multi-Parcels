#!/usr/bin/env python3
"""Uzupełnij edytowalną wersję iOS z store/apple/fastlane. Bez wysyłki do recenzji."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import os
from pathlib import Path
import struct
import sys
import time

import asc
from store_api import StoreAPI, StoreError, ref

EXPORT = Path(asc.ROOT) / "store" / "apple" / "fastlane"
PREVIOUS = Path(asc.ROOT) / "build" / "previous-listing" / "screenshots"
EDITABLE = {"READY_FOR_REVIEW", "PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}
INFO = {"name": "name", "subtitle": "subtitle", "privacyPolicyUrl": "privacy_url"}
LISTING = {"description": "description", "keywords": "keywords", "supportUrl": "support_url",
           "promotionalText": "promotional_text"}
DUO = "APP_IPHONE_DUO"
SCREENS = {"APP_IPHONE_67": ("screenshots", "", 1320, 2868),
           "APP_IPAD_PRO_3GEN_129": ("screenshots", "ipad-", 2064, 2752),
           DUO: ("screenshots-duo", "", 2853, 2007)}


def metadata(folder, fields):
    attrs = {key: (folder / f"{stem}.txt").read_text(encoding="utf-8").strip() for key, stem in fields.items()}
    for key, value in attrs.items():
        if not value or (key.endswith("Url") and not value.startswith("https://")):
            raise StoreError(f"Niepoprawne pole {folder.name}/{key}")
    return attrs


def read_screens(locale, displays):
    screens = {}
    for display in displays:
        section, prefix, width, height = SCREENS[display]
        files = sorted((EXPORT / section / locale).glob(f"{prefix}[0-9][0-9]-*.png"))
        if [file.name[len(prefix):len(prefix)+2] for file in files] != [f"{i:02}" for i in range(1, 8)]:
            raise StoreError(f"{locale}/{display} - wymagane plansze od 01 do 07, znaleziono {len(files)}")
        for path in files:
            with path.open("rb") as stream:
                header = stream.read(26)
            if (header[:8] != b"\x89PNG\r\n\x1a\n" or header[16:24] != struct.pack(">II", width, height)
                    or len(header) < 26 or header[25] != 2):
                raise StoreError(f"{path.name} - oczekiwano PNG RGB {width} x {height}")
        screens[display] = files
    return screens


def read_files(folder, update):
    fields = LISTING.copy()
    if update:
        fields["whatsNew"] = "release_notes"
    if (folder / "marketing_url.txt").exists():
        fields["marketingUrl"] = "marketing_url"
    return metadata(folder, INFO), metadata(folder, fields), read_screens(folder.name, SCREENS)


def editable_version(api, app, number, states):
    root = f"/v1/apps/{app['id']}"
    versions = api.list(root + "/appStoreVersions", {"filter[platform]": "IOS"})
    editable_versions = [item for item in versions if item["attributes"]["versionString"] == number
                         and item["attributes"]["appVersionState"] in states]
    if len(editable_versions) != 1:
        raise StoreError(f"Brak jednoznacznej edytowalnej wersji iOS {number}.")
    update = any(item["attributes"]["appVersionState"] in {"READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION"}
                 for item in versions)
    return editable_versions[0], update


def editable(api, app, number):
    version, update = editable_version(api, app, number, EDITABLE)
    infos = [item for item in api.list(f"/v1/apps/{app['id']}/appInfos") if item["attributes"]["state"] in EDITABLE]
    if len(infos) != 1:
        raise StoreError("Brak jednoznacznej edytowalnej informacji o aplikacji.")
    return infos[0], version, update


def localize(api, parent, locale, fields):
    relationship = {"appInfos": "appInfo", "appStoreVersions": "appStoreVersion"}[parent["type"]]
    kind = relationship + "Localizations"
    path = f"/v1/{parent['type']}/{parent['id']}/{kind}"
    existing = [item for item in api.list(path) if item["attributes"]["locale"] == locale]
    if not existing:
        return api.create(kind, {"locale": locale, **fields}, **{relationship: parent})
    current = existing[0]
    changes = {key: value for key, value in fields.items() if value != current["attributes"].get(key)}
    return api.patch(current, changes) if changes else current


def delivery(item):
    return (item["attributes"].get("assetDeliveryState") or {}).get("state")


def checksum(file):
    return hashlib.md5(file.read_bytes()).hexdigest()


def replace_reminders(api, group, path, files, existing):
    """Zastąp tylko potwierdzoną planszę z etykietą Pro. Najpierw sprawdź nową, potem usuń starą."""
    if len(files) != 7 or len(existing) not in (7, 8):
        return existing
    file = files[2]
    if file.name not in ("03-reminders.png", "ipad-03-reminders.png"):
        return existing
    previous = PREVIOUS / file.parent.name / file.name
    if not previous.exists():
        return existing
    old, new = checksum(previous), checksum(file)
    if old == new:
        return existing

    def matches(item, digest):
        return delivery(item) == "COMPLETE" and (item["attributes"].get("sourceFileChecksum") or "").lower() == digest

    prior = next((item for item in existing if matches(item, old)), None)
    if not prior:
        return existing
    rest = [item for item in existing if item != prior]
    replacement = next((item for item in rest if matches(item, new)), None)
    others = [item for item in rest if item != replacement]
    if len(others) != 6 or any(not matches(item, checksum(f)) for item, f in zip(others, files[:2] + files[3:])):
        raise StoreError("Inna wersja galerii. Pozostawiono wszystkie plansze.")
    if not replacement:
        content = file.read_bytes()
        replacement = api.create("appScreenshots", {"fileName": file.stem + "-free.png", "fileSize": len(content)},
                                 appScreenshotSet=group)
        replacement = api.upload(replacement, content)
        for _ in range(24):
            if matches(replacement, new):
                break
            if delivery(replacement) == "FAILED":
                raise StoreError("Apple odrzuciło nową planszę przypomnień.")
            time.sleep(5)
            replacement = api.request("GET", "/v1/appScreenshots/" + replacement["id"])["data"]
        if not matches(replacement, new):
            raise StoreError("Apple nie potwierdziło nowej planszy, zachowano poprzednią.")
    desired = others[:2] + [replacement] + others[2:]
    order = [ref(item) for item in desired + [prior]]
    api.request("PATCH", f"/v1/appScreenshotSets/{group['id']}/relationships/appScreenshots", body={"data": order})
    if [ref(item) for item in api.list(path)] != order:
        raise StoreError("Apple nie potwierdziło kolejności, zachowano poprzednią planszę.")
    api.request("DELETE", "/v1/appScreenshots/" + prior["id"])
    return desired


def upload_set(api, group, files, *, migrate_reminders=True):
    path = f"/v1/appScreenshotSets/{group['id']}/appScreenshots"
    existing = api.list(path)
    if migrate_reminders:
        existing = replace_reminders(api, group, path, files, existing)
    # Nie nadpisuj ręcznie dobranych zdjęć. Wznów urwany eksport tylko po sprawdzeniu kolejności i treści.
    if len(existing) > len(files):
        raise StoreError("Istnieje dłuższa galeria, pozostawiono ją bez zmian.")
    for i, file in enumerate(files):
        if i < len(existing):
            shot = existing[i]
            attrs = shot["attributes"]
            if delivery(shot) == "AWAITING_UPLOAD" and attrs["fileName"] == file.name and attrs["fileSize"] == file.stat().st_size:
                shot = api.request("GET", f"/v1/appScreenshots/{shot['id']}")["data"]
            elif (delivery(shot) in {"COMPLETE", "UPLOAD_COMPLETE"}
                  and (attrs.get("sourceFileChecksum") or "").lower() == checksum(file)):
                continue
            else:
                raise StoreError(f"Konflikt przy {file.name}, stan {delivery(shot)}. Nie usunięto żadnej planszy.")
        else:
            shot = api.create("appScreenshots", {"fileName": file.name, "fileSize": file.stat().st_size},
                              appScreenshotSet=group)
        api.upload(shot, file.read_bytes())
    for attempt in range(13):
        items = api.list(path)
        states = [delivery(item) for item in items]
        if states == ["COMPLETE"] * len(files):
            return
        if "FAILED" in states or attempt == 12:
            raise StoreError(f"Stan plansz w Apple {states}")
        time.sleep(5)


def upload_locale(work):
    locale, localized, screens = work
    api = StoreAPI.from_env()
    errors = []
    try:
        groups = api.list(f"/v1/appStoreVersionLocalizations/{localized['id']}/appScreenshotSets")
        by_display = {g["attributes"]["screenshotDisplayType"]: g for g in groups}
    except StoreError as exc:
        return [f"{locale}: {exc}"]
    for display, files in screens.items():
        try:
            group = by_display.get(display) or api.create("appScreenshotSets", {"screenshotDisplayType": display},
                                                         appStoreVersionLocalization=localized)
            upload_set(api, group, files, migrate_reminders=display != DUO)
            print(f"{locale} {display} - potwierdzono {len(files)} plansz", flush=True)
        except (OSError, StoreError) as exc:
            errors.append(f"{locale} {display}: {exc}")
    return errors


def update_names(api, info, version, folders, *, texts=False, update=False):
    """Aktualizuj i zweryfikuj istniejące pola wyszukiwania bez modyfikacji galerii."""
    version_fields = {"keywords": "keywords"}
    if texts:
        version_fields.update(description="description", promotionalText="promotional_text")
        if update:
            version_fields["whatsNew"] = "release_notes"
    fields = ((info, "appInfoLocalizations", {"name": "name", "subtitle": "subtitle"}),
              (version, "appStoreVersionLocalizations", version_fields))
    updates = []
    for parent, kind, keys in fields:
        path = f"/v1/{parent['type']}/{parent['id']}/{kind}"
        by_locale = {item["attributes"]["locale"]: item for item in api.list(path)}
        for folder in folders:
            item = by_locale.get(folder.name)
            if not item:
                raise StoreError(f"Brak istniejącej lokalizacji {folder.name} w {kind}.")
            expected = metadata(folder, keys)
            changes = {key: value for key, value in expected.items() if item["attributes"].get(key) != value}
            if changes:
                updates.append((item, changes))
    for item, changes in updates:
        result = api.patch(item, changes)
        if any(result["attributes"].get(k) != v for k, v in changes.items()):
            raise StoreError(f"Apple nie potwierdziło zmian dla {item['attributes']['locale']}.")
        if "name" in changes:
            print(f"{item['attributes']['locale']} - {changes['name']}", flush=True)
    content = "teksty strony" if texts else "nazwy, podtytuły i słowa kluczowe"
    print(f"Potwierdzono {content} w {len(folders)} lokalizacjach.")
    return 0


def update_promo(api, version, folders):
    """Zmień tylko tekst promocyjny w istniejących lokalizacjach i odczytaj go ponownie."""
    path = f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations"
    expected = {folder.name: metadata(folder, {"promotionalText": "promotional_text"}) for folder in folders}

    def changes():
        items = api.list(path)
        by_locale = {item["attributes"]["locale"]: item for item in items}
        if len(by_locale) != len(items) or not expected.keys() <= by_locale.keys():
            raise StoreError("Brak jednoznacznego kompletu lokalizacji tekstu promocyjnego.")
        return [(by_locale[locale], fields) for locale, fields in expected.items()
                if by_locale[locale]["attributes"].get("promotionalText") != fields["promotionalText"]]

    updates = changes()
    for item, fields in updates:
        api.patch(item, fields)
    if updates and changes():
        raise StoreError("Apple nie potwierdziło wszystkich tekstów promocyjnych.")
    print(f"Potwierdzono tekst promocyjny w {len(folders)} lokalizacjach. Zmieniono {len(updates)}.")
    return 0


def upload_jobs(jobs, report):
    with ThreadPoolExecutor(max_workers=4) as pool:
        for errors in pool.map(upload_locale, jobs):
            for message in errors:
                report.error(message)
    return int(bool(report.errors))


def upload_duo(api, app, number):
    """Wyłącznie galerie Duo w istniejących lokalizacjach. Sprawdź całość przed pierwszym zapisem."""
    version, _ = editable_version(api, app, number, EDITABLE)
    items = api.list(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")
    existing = {item["attributes"]["locale"]: item for item in items}
    locales = {folder.name for folder in (EXPORT / "screenshots-duo").iterdir() if folder.is_dir()}
    if len(locales) != 20 or not locales.issubset(existing):
        raise StoreError("Wymagany komplet galerii Duo dla 20 istniejących lokalizacji. "
                         f"Brak w Apple: {sorted(locales - existing.keys())}. W eksporcie: {len(locales)}.")
    jobs = [(locale, existing[locale], read_screens(locale, [DUO])) for locale in sorted(locales)]
    return upload_jobs(jobs, asc.Report())


def prepare(api, number, names_only=False, duo_only=False, texts_only=False, promo_only=False):
    app = api.app(os.environ.get("APP_BUNDLE_ID") or asc.DEFAULT_BUNDLE_ID)
    if duo_only:
        return upload_duo(api, app, number)
    info, version, update = editable(api, app, number)
    folders = [p for p in (EXPORT / "metadata").iterdir() if p.is_dir()]
    priority = [app["attributes"]["primaryLocale"], "pl", "en-GB", "en-US"]
    if not set(priority).issubset({p.name for p in folders}):
        raise StoreError("Brak głównej wersji językowej w store/apple/fastlane/metadata.")
    folders.sort(key=lambda p: priority.index(p.name) if p.name in priority else len(priority))
    if promo_only:
        return update_promo(api, version, folders)
    if names_only or texts_only:
        return update_names(api, info, version, folders, texts=texts_only, update=update)
    packages = {folder.name: read_files(folder, update) for folder in folders}
    report = asc.Report()
    jobs = []
    for locale, (app_fields, listing_fields, screens) in packages.items():
        try:
            localize(api, info, locale, app_fields)
            localized = localize(api, version, locale, listing_fields)
            print(f"{locale} - teksty gotowe", flush=True)
            jobs.append((locale, localized, screens))
        except StoreError as exc:
            # Niektóre wersje API odrzucają słoweński, mimo obsługi przez iOS.
            if locale == "sl-SI" and locale not in priority and exc.status in (400, 409) and "locale" in str(exc).lower():
                report.warning(f"Apple nie przyjmuje {locale}. {exc}")
            else:
                report.error(f"{locale}: {exc}")
    return upload_jobs(jobs, report)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True)
    scope = parser.add_mutually_exclusive_group()
    scope.add_argument("--names-only", action="store_true")
    scope.add_argument("--texts-only", action="store_true")
    scope.add_argument("--promo-only", action="store_true")
    scope.add_argument("--duo-only", action="store_true")
    args = parser.parse_args()
    try:
        sys.exit(prepare(StoreAPI.from_env(), args.version, args.names_only, args.duo_only, args.texts_only, args.promo_only))
    except (OSError, ValueError, StoreError) as error:
        asc.Report().error(str(error))
        sys.exit(1)
