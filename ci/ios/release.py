#!/usr/bin/env python3
"""Uzupełnij edytowalną wersję iOS bez publikacji. Poczekaj na konkretny build TestFlight."""

import argparse
from collections import defaultdict
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation
from hashlib import sha256
import os
from pathlib import Path
import re
import sys
import time

import asc
from listing import editable, EXPORT, metadata
from store_api import StoreAPI, StoreError, ref, resource
from subscriptions import PRICE_NOTE, TERRITORY, draft_items, path

sys.path.insert(0, asc.ROOT)
from tools import release_history, store

PREVIOUS_NOTES = """Multi Parcels tracks parcels in Poland. No app account is required. Skip optional onboarding
steps and use Parcels > + to track by number. Linking a carrier is optional and may require SMS.
To review without a real parcel, turn on Settings > About > Demo mode and relaunch the app. Demo mode
uses isolated sample data. Turn it off and relaunch to return to the real free account.
In normal mode, tap the Pro card at the top of Settings to purchase or restore. Free includes one phone
number, three carrier connections and one named place. Pickup point reminders are always free.
Both plans unlock additional phone numbers, more carrier connections and up to eight saved places.
An eligible Apple Account gets a single two-week trial across the group.
Open Settings > Location reminders to add a place, set a name and choose its radius. The system monitors
pickup points and saved places on the device. Location access is optional. During onboarding, you may
skip the Always option and keep While Using the App for location reminders."""
NOTES = PREVIOUS_NOTES + "\n" + PRICE_NOTE
CONTACT = {"contactFirstName": "REVIEW_FIRST_NAME", "contactLastName": "REVIEW_LAST_NAME",
           "contactPhone": "REVIEW_PHONE"}
BOOLEANS = """advertising datingAndRelationships gambling healthOrWellnessTopics lootBox messagingAndChat
parentalControls ageAssurance sharedLocation socialMedia socialMediaAgeRestricted unrestrictedWebAccess
userGeneratedContent""".split()
FREQUENCY = """alcoholTobaccoOrDrugUseOrReferences contests gamblingSimulated gunsOrOtherWeapons
medicalOrTreatmentInformation profanityOrCrudeHumor sexualContentGraphicAndNudity sexualContentOrNudity
horrorOrFearThemes matureOrSuggestiveThemes violenceCartoonOrFantasy violenceRealisticProlongedGraphicOrSadistic
violenceRealistic""".split()


def related(api, parent, name, params=None):
    response = api.request("GET", path(parent) + "/" + name, params=params, optional=True)
    return (response or {}).get("data")


def review(api, app, version, report, previous=None):
    detail = related(api, version, "appStoreReviewDetail")
    saved = detail["attributes"] if detail else {}
    beta = related(api, app, "betaAppReviewDetail", {"fields[betaAppReviewDetails]": ",".join(CONTACT)})
    fallback = beta["attributes"] if beta else {}
    if previous and any(not (saved.get(k) or os.getenv(s) or fallback.get(k)) for k, s in CONTACT.items()):
        prior = related(api, previous, "appStoreReviewDetail")
        for key in CONTACT:
            if prior and not fallback.get(key):
                fallback[key] = prior["attributes"].get(key)
    attrs = {}
    if not saved.get("contactEmail"):
        attrs["contactEmail"] = "hello@home-labs.pl"
    if saved.get("demoAccountRequired") is None:
        attrs["demoAccountRequired"] = False
    notes = saved.get("notes") or ""
    if PREVIOUS_NOTES in notes and NOTES not in notes:
        attrs["notes"] = notes.replace(PREVIOUS_NOTES, NOTES)
    elif NOTES not in notes:
        attrs["notes"] = "\n\n".join(filter(None, [notes, NOTES]))
    for key, secret in CONTACT.items():
        value = os.getenv(secret) or fallback.get(key)
        if not saved.get(key):
            if value:
                attrs[key] = value
            else:
                report.error("Brakuje pola kontaktowego App Review. Dodaj sekret " + secret)
    if any(not (saved.get(k) or attrs.get(k)) for k in CONTACT):
        # Apple odrzuca każdy niekompletny zestaw danych kontaktowych.
        attrs = {k: v for k, v in attrs.items() if not k.startswith("contact")}
    changes = {k: v for k, v in attrs.items() if saved.get(k) != v}
    if not changes:
        return
    try:
        if detail:
            api.patch(detail, changes)
        else:
            api.create("appStoreReviewDetails", changes, appStoreVersion=version)
    except StoreError as exc:
        # Nie wypisuj wartości prywatnych pól, które mogły trafić do odpowiedzi Apple.
        raise StoreError(f"Apple nie przyjęło danych kontaktowych lub uwag do recenzji (HTTP {exc.status}).") from None


def age_rating(api, info):
    current = related(api, info, "ageRatingDeclaration")
    if not current:
        raise StoreError("Brak deklaracji wieku do uzupełnienia.")
    defaults = {**dict.fromkeys(BOOLEANS, False), **dict.fromkeys(FREQUENCY, "NONE")}
    missing = {k: v for k, v in defaults.items() if current["attributes"].get(k) is None}
    if missing:
        api.patch(current, missing)


def categories(api, info):
    data = api.request("GET", path(info), {"include": "primaryCategory,secondaryCategory"})["data"]
    defaults = {"primaryCategory": "UTILITIES", "secondaryCategory": "SHOPPING"}
    relations = data["relationships"]
    existing = {(relations[key]["data"] or {}).get("id") for key in defaults}
    updates = {k: {"type": "appCategories", "id": v} for k, v in defaults.items()
               if not relations[k]["data"] and v not in existing}
    if updates:
        api.patch(info, **updates)


def has_free_price(api, app, point):
    # Apple potrafi zwrócić appPriceSchedule jeszcze przed dodaniem pierwszej ceny.
    schedule = related(api, app, "appPriceSchedule")
    if not schedule:
        return False
    prices = []
    for kind in ("manualPrices", "automaticPrices"):
        prices.extend(api.list(path(schedule) + "/" + kind, {"include": "territory,appPricePoint", "limit": 200}))
    if not prices:
        return False
    local = [p for p in prices if p["relationships"]["territory"]["data"]["id"] == TERRITORY["id"]]
    if not local or any(p["relationships"]["appPricePoint"]["data"]["id"] != point["id"] for p in local):
        raise StoreError("Istnieje inny cennik pobrania. Nie zmieniono cen.")
    return True


def free_download(api, app):
    points = api.list(path(app) + "/appPricePoints", {"filter[territory]": TERRITORY["id"], "limit": 200})
    point = next((p for p in points if Decimal(p["attributes"]["customerPrice"]) == 0), None)
    if not point:
        raise StoreError("Brak ceny 0 PLN dla aplikacji.")
    if not has_free_price(api, app, point):
        price = resource("appPrices", {"startDate": None}, {"appPricePoint": point})
        price["id"] = "${free}"
        schedule = resource("appPriceSchedules", None, {"app": app, "manualPrices": [price], "baseTerritory": TERRITORY})
        api.request("POST", "/v1/appPriceSchedules", body={"data": schedule, "included": [price]})
        for _ in range(6):
            if has_free_price(api, app, point):
                break
            time.sleep(5)
        else:
            raise StoreError("Apple jeszcze nie potwierdziło ceny 0 PLN.")
    print("Potwierdzono cenę pobrania w Polsce 0 PLN.", flush=True)


def verify_free_download(api, app, territories):
    """Sprawdź też ceny automatycznie przeliczone przez Apple. Nie zmieniaj cennika."""
    schedule = related(api, app, "appPriceSchedule")
    if not schedule:
        raise StoreError("Brak cennika pobrania aplikacji.")
    today = datetime.now(timezone.utc).date().isoformat()
    current = set()
    params = {"include": "territory,appPricePoint", "limit": 200}
    for kind in ("manualPrices", "automaticPrices"):
        for page in api.pages(path(schedule) + "/" + kind, params):
            points = {p["id"]: p for p in page.get("included", []) if p["type"] == "appPricePoints"}
            for price in page["data"]:
                dates = price.get("attributes") or {}
                if dates.get("endDate") and dates["endDate"] < today:
                    continue
                links = price["relationships"]
                code = links["territory"]["data"]["id"]
                point = points.get(links["appPricePoint"]["data"]["id"])
                try:
                    amount = Decimal(point["attributes"]["customerPrice"])
                except (KeyError, TypeError, InvalidOperation) as exc:
                    raise StoreError(f"Apple nie podało ceny pobrania w {code}.") from exc
                if amount != 0:
                    raise StoreError(f"Płatne pobranie aplikacji w {code}. Zachowano cennik.")
                if not dates.get("startDate") or dates["startDate"] <= today:
                    current.add(code)
    if missing := territories.keys() - current:
        raise StoreError(f"Brak aktualnych cen pobrania dla {sorted(missing)}.")
    print(f"Potwierdzono bezpłatne pobieranie w {len(territories)} sklepach.", flush=True)


def setup_download(api, app):
    """Pierwsze wydanie. Brak potwierdzenia darmowej ceny zatrzymuje udostępnianie."""
    free_download(api, app)
    territories = {row["id"]: row for row in api.list("/v1/territories", {"limit": 200})}
    verify_free_download(api, app, territories)
    availability(api, app, apply=True)


def _markets(api, app):
    record = related(api, app, "appAvailabilityV2")
    if not record:
        return None, {}
    rows = api.list(f"/v2/appAvailabilities/{record['id']}/territoryAvailabilities",
                    {"include": "territory", "limit": 200})
    markets = {m["relationships"]["territory"]["data"]["id"]: m for m in rows}
    if len(markets) != len(rows):
        raise StoreError("Apple zwróciło kilka ustawień dostępności dla tego samego rynku.")
    return record, markets


def _create_availability(api, app, territories):
    # POST v2 tworzy tylko pierwszy zapis. Tylko wtedy Apple pozwala ustawić nowe terytoria.
    entries = []
    for territory in territories:
        attrs = {"available": True, "preOrderEnabled": False}
        entry = resource("territoryAvailabilities", attrs, {"territory": territory})
        entry["id"] = "${" + territory["id"] + "}"
        entries.append(entry)
    data = resource("appAvailabilities", {"availableInNewTerritories": True},
                    {"app": app, "territoryAvailabilities": entries})
    api.request("POST", "/v2/appAvailabilities", body={"data": data, "included": entries})


def _report_markets(record, markets, expected):
    active = set()
    statuses = defaultdict(list)
    for code, row in markets.items():
        attrs = row["attributes"]
        if attrs["available"]:
            active.add(code)
        for status in attrs.get("contentStatuses") or []:
            statuses[status].append(code)
    print(f"Pobieranie włączone w {len(active & expected)}/{len(expected)} sklepach.", flush=True)
    if record and not record["attributes"]["availableInNewTerritories"]:
        print("Nowe rynki nie są włączane automatycznie. Apple udostępnia zmianę tej opcji w App Store Connect.")
    for status, codes in sorted(statuses.items()):
        # Włączenie terytorium nie oznacza jeszcze dostępności dla użytkowników.
        details = "" if status == "AVAILABLE" else " — " + ", ".join(sorted(codes))
        print(f"App Store {status} ({len(codes)}){details}", flush=True)
    if missing := expected - markets.keys():
        print(f"Brak ustawień terytoriów w Apple — {sorted(missing)}", flush=True)
    return active


def availability(api, app, *, apply=False):
    """Włącz pobieranie na wszystkich aktualnych rynkach, bez edycji zgłoszeń i deklaracji."""
    territories = api.list("/v1/territories", {"limit": 200})
    expected = {t["id"] for t in territories}
    if TERRITORY["id"] not in expected or len(expected) != len(territories):
        raise StoreError("Nieprawidłowy wykaz terytoriów Apple.")
    record, markets = _markets(api, app)
    if not apply:
        return _report_markets(record, markets, expected)
    pending = {code for code, row in markets.items() if code in expected and not row["attributes"]["available"]}
    # Na istniejącym koncie jedyną operacją aktualizacji jest PATCH v1 dla pojedynczego rynku.
    # Odczytujemy ponownie po każdej partii i ponawiamy tylko niepotwierdzone błędy przejściowe.
    create = not record
    for attempt in range(3):
        if expected <= {code for code, row in markets.items() if row["attributes"]["available"]}:
            break
        if create:
            try:
                _create_availability(api, app, territories)
                create = False
            except StoreError as exc:
                if exc.status not in (0, 409) and (exc.status or 0) < 500:
                    raise
                print(f"Apple nie potwierdziło utworzenia ustawień dostępności — {exc}", flush=True)
                create = exc.status != 409
        retry = set()
        for code in sorted(pending):
            try:
                api.patch(markets[code], {"available": True})
            except StoreError as exc:
                if exc.status == 0 or (exc.status or 0) >= 500:
                    retry.add(code)
                elif exc.status not in (409, 422):
                    raise
                print(f"Apple nie potwierdziło włączenia {code} — {exc}", flush=True)
        time.sleep(2 ** attempt)
        record, markets = _markets(api, app)
        create = create and not record
        pending = {code for code in retry if code in markets and not markets[code]["attributes"]["available"]}
    active = _report_markets(record, markets, expected)
    if missing := expected - active:
        raise StoreError(f"Nie potwierdzono włączenia pobierania w {sorted(missing)}.")
    return active


def attach(api, app, version, number, report):
    filters = {"filter[app]": app["id"], "filter[version]": number, "filter[preReleaseVersion.platform]": "IOS",
               "filter[preReleaseVersion.version]": version["attributes"]["versionString"]}
    for attempt in range(60):
        builds = api.list("/v1/builds", filters)
        if len(builds) > 1:
            raise StoreError("Niejednoznaczny numer builda.")
        if builds:
            build = builds[0]
            attrs = build["attributes"]
            if attrs["version"] != number or attrs["processingState"] in ("FAILED", "INVALID") or attrs["expired"]:
                raise StoreError("Nieprawidłowy build " + number)
            if attrs["processingState"] == "VALID":
                if attrs.get("buildAudienceType") == "INTERNAL_ONLY":
                    raise StoreError(f"Build {number} jest przeznaczony tylko dla testerów wewnętrznych.")
                if attrs.get("usesNonExemptEncryption") is None:
                    api.patch(build, {"usesNonExemptEncryption": False})
                selected = related(api, version, "build")
                if not selected or selected["id"] != build["id"]:
                    api.patch(version, build=build)
                    # W szkicu mógł już być inny build. Potwierdź zmianę po stronie Apple.
                    for _ in range(6):
                        saved = related(api, version, "build")
                        if saved and saved["id"] == build["id"]:
                            break
                        time.sleep(5)
                    else:
                        raise StoreError(f"Apple nie potwierdziło przypisania builda {number} do wersji iOS.")
                report.notice(f"TestFlight VALID. Przypisano build {number} do wersji iOS.")
                return
        if attempt % 4 == 0:
            report.info(f"Czekam na przetworzenie builda {number} przez Apple.")
        time.sleep(30)
    raise StoreError("Apple jeszcze nie potwierdziło przetworzenia builda " + number)


# SHA-256 tekstów whatsNew wygenerowanych i wysłanych przez ten pipeline.
# 1.0.1: szkic z eksportu ad2357c1da6d75053f42de1615ce6eec0ca12cb2.
# 1.0.2: zgłoszenie z commita 7874385edd8222b19fec80493e761fde5b8c1d36 (shared/Releases/1.0.2-ios.json).
# CI pobiera tylko końcowy commit, więc późniejsza korekta katalogu nie może odtworzyć tych tekstów z gita.
# Każdy skrót obowiązuje wyłącznie w swojej wersji i lokalizacji. Wartość może być jednym skrótem albo listą
# wcześniejszych tekstów tej samej wersji. Bieżący katalog nadal porównujemy jako dokładny tekst.
DRAFT_NOTES_SHA256 = {
    "1.0.1": {
        "pl": "ca88ab3297f0ab89cee1f6e9f6483e97be496f7fc5c6f6296ea0abc7d0acf118",
        "en-GB": "2707524e7253afc108d075ac1cafd48821da01bc0df9d563d9489be5fe9cebab",
        "en-US": "2707524e7253afc108d075ac1cafd48821da01bc0df9d563d9489be5fe9cebab",
        "uk": "dbeb76526c3ae906fa56ff1f34192e8581b9ad6eae32aa54fe11d49f2949860c",
        "cs": "985cc3004bf27e971de75a8e7e67dc0246329cb826c44b076e2777da7ed5d163",
        "sk": "d0b4384fc750b9457ed20ed2a08c1d669b5bbe2e2279ac7b1f81cd999abc9f83",
        "de-DE": "5be45724b41b95857833dd0c924cc54d7ad2f7c03b54599b7a4222b708437ec8",
        "fr-FR": "ac93f568e5bc90dbabaf7e48316743b9e7f31c89f182a5e1d0a4d27d9d3b1e3a",
        "es-ES": "4a066b0b0e4ab9fb52406d146f1fa52fe4dd8b1d0e37df26bde87e5c68a961a6",
        "it": "dcf0959dc0b6e35caa7b60a3fc93ff36fab4e06a7d9e99c87f719137144d547f",
        "pt-PT": "464cdb55b8cce6796fd89bba5437828595ee5518a8da461c93813c23b46532fb",
        "nl-NL": "c3c3f2639f06f74f16b3201e8c317a976c9a099b29cd98b8be9d6a56cfd5e86f",
        "sv": "c02351694267a1f447e543addc92f6ff8236eda5369d62943166e875c97a0c5d",
        "da": "b9bf9cdbcd26e12eec182812f2bdf2e2996507aca8c7008962113b2a18c3b88d",
        "fi": "37024db27700f2552d197f6eafb6f54ee834b7ce5b4de4f5d877a317cbc84279",
        "el": "223d8fc2a5f9a5702c683632a3a8d6eacf0006448aba0741e713d17d86709317",
        "hu": "9ab1546429fd8acc60677c8cb65691e45aaaf1a5deee651d7c7b45b5e1364c73",
        "ro": "84a4f05ed39f28fc30165eea4c5ec3d66818c7f4a920a8d737d8683b10571e04",
        "hr": "4dabfd04be7cd71a3d8f62a166c6a3075d1fdd137162cda04be6c5acb448e326",
        "sl-SI": "4fb4e3efec504013598ead680e233c542e9f6fb326874f56b1a867f96a8b00b5"
    },
    "1.0.2": {
        "pl": "be5f50e7bfd8edbe2547d082154676c41c4d88e71adac462e4d4fa790d581c32",
        "en-GB": "fc4266acdadeb4a89ab99d7f81034edac4bdb624b234f248a62c07f39fb3b505",
        "en-US": "fc4266acdadeb4a89ab99d7f81034edac4bdb624b234f248a62c07f39fb3b505",
        "uk": "c597edd89fe8b4725a769cd727eb99c26ea27137434d17c0fbb77e807ed7d17a",
        "cs": "0d0d07fea31d7ba71a84fcb56c89ee941d2947a795bdf2a64db53c6b3d5a746a",
        "sk": "7157266d9ef06d22288a2813f56f37d19fe9655e184bf3973b0375fb6d533ebf",
        "de-DE": "a635ad10e2e2687176915674a4a079d117692ac4f58c03d633debfb6c60a53d3",
        "fr-FR": "88f9cf9b599d21a50e8335c63392edf6723f1b7b8eda71d9ee76ff5ad7f87dc6",
        "es-ES": "bbe2a59eeed6bc82070121fde9cac09e5a5b103b161bfe1328fa5223805c3a2c",
        "it": "abb3c6d29e97b3ece883b312acb5c516a356196f976c06bf9c67dff9e13a1ef7",
        "pt-PT": "0a924dedc8714938dce18e47b3eb1ff4008c6fb5955de3a79578812fd7eef7a6",
        "nl-NL": "dace8f420c39b42d93043b351eda74b33483fab148b5acdf93fa3f12c7d03c7e",
        "sv": "cbdaf7ef47293903be7b8e6cd880733773f4cdb92e3a20c92a30b46d693573f8",
        "da": "f3edfe47ba370f8ca4889754b33ce124f0daca6c118721e880dcd49478f12f10",
        "fi": "7f2bb04c538f6a754c496c9b62877b821b25390b030181f06fe44c380f2e2b4f",
        "el": "9c38f896226ab56d16f648532d2f140acf21eed1b6b3f5d8680989800362d70f",
        "hu": "997cb156e0bdbbf70ada68b819320cf74fb2d8a7b43b76bb3e7f67ad1a862155",
        "ro": "ead1002b4302017ef7da6241eacd66a70b6052c5fba9e6b6d25d870652ef3e32",
        "hr": "03204825d23b4f0797a204d708a7a8efe81cebfb1f4561521676246e1e2f08a2",
        "sl-SI": "30118b67d54ba1bccd53392eb300a46b3e0bc63fa0ae426a98cb8da1fd358693"
    }
}


def _note_hashes(version):
    """Zwróć skróty tekstów, które pipeline wcześniej zapisał dla tej wersji i lokalizacji."""
    known = {}
    for locale, value in DRAFT_NOTES_SHA256.get(version, {}).items():
        known[locale] = {value} if isinstance(value, str) else set(value)
    return known


def update_notes(number):
    """Do not publish the previous release's notes by accident."""
    root = Path(asc.ROOT)
    if release_history.installed_versions(root)["ios"] != number:
        raise StoreError("Wersja aktualizacji różni się od wersji projektu iOS.")
    return catalog_notes(number, check_export=True)


def catalog_notes(number, *, check_export=False):
    """Odtwórz teksty wygenerowane dla konkretnej wersji i języka App Store."""
    directory = Path(asc.ROOT) / release_history.CATALOG
    separate = directory / f"{number}-ios.json"
    entry = release_history.read(separate if separate.is_file() else directory / f"{number}.json")
    if entry["version"] != number or "ios" not in entry["platforms"]:
        raise StoreError("Brak historii zmian iOS dla wskazanej wersji.")
    notes = {}
    for language, locales in store.STORE_LOCALES.items():
        expected = "\n".join("- " + item for item in entry["notes"][language])
        if check_export and store.text_file(language, "whats_new.txt") != expected:
            raise StoreError(f"Zaktualizuj opis zmian {language} przed wydaniem {number}.")
        for locale in locales:
            localized = expected
            if locale == "en-US":
                for british, american in store.AMERICAN.items():
                    localized = localized.replace(british, american)
            if check_export:
                folder = EXPORT / "metadata" / locale
                if metadata(folder, {"whatsNew": "release_notes"})["whatsNew"] != localized:
                    raise StoreError(f"Eksport opisu zmian dla {locale} nie odpowiada historii wydania {number}.")
            notes[locale] = localized
    return notes


def version_for_update(api, app, number):
    versions = api.list(path(app) + "/appStoreVersions", {"filter[platform]": "IOS"})
    live = [v for v in versions if v["attributes"]["appVersionState"] == "READY_FOR_DISTRIBUTION"]
    if len(live) != 1 or release_history.number(number) <= release_history.number(live[0]["attributes"]["versionString"]):
        raise StoreError("Wymagana jest aktualizacja nowsza od jednej publicznej wersji iOS.")
    pending = [v for v in versions if v["attributes"]["appVersionState"] not in
               {"READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION"}]
    if pending:
        attrs = pending[0]["attributes"]
        # Po wycofaniu zgłoszenia przez wydawcę Apple pozwala podmienić build w tej samej wersji.
        editable_states = {"PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "DEVELOPER_REJECTED"}
        if (len(pending) != 1 or attrs["versionString"] != number or
                attrs["appVersionState"] not in editable_states):
            raise StoreError("W App Store jest inne lub nieedytowalne wydanie. Zachowano je bez zmian.")
        return pending[0], live[0]
    version = api.create("appStoreVersions", {"platform": "IOS", "versionString": number,
                         "releaseType": "MANUAL"}, app=app)
    return version, live[0]


def _note_rows(api, version):
    items = api.list(path(version) + "/appStoreVersionLocalizations")
    result = {item["attributes"]["locale"]: item for item in items}
    if len(result) != len(items):
        raise StoreError("Nie można jednoznacznie ustalić lokalizacji wydania.")
    return result


def check_notes(api, version, previous, notes, *, replaced_notes=None, replaced_version=None):
    """Sprawdź wszystkie teksty przed wycofaniem zgłoszenia i ponownie przed zapisem."""
    before = _note_rows(api, previous)
    rows = _note_rows(api, version)
    if "pl" not in rows or not before.keys() <= rows.keys() <= notes.keys():
        raise StoreError("Sprawdź lokalizacje odziedziczone z poprzedniego wydania.")
    known = _note_hashes(version["attributes"]["versionString"])
    replaced_known = _note_hashes(replaced_version) if replaced_version else {}
    for locale, row in rows.items():
        if not notes[locale].strip():
            raise StoreError(f"Brakuje opisu zmian dla {locale}.")
        text = row["attributes"].get("whatsNew")
        inherited = before.get(locale, {}).get("attributes", {}).get("whatsNew")
        if text in (None, "", notes[locale], inherited, (replaced_notes or {}).get(locale)):
            continue
        digest = sha256(text.encode("utf-8")).hexdigest() if isinstance(text, str) else None
        if digest not in known.get(locale, ()) and digest not in replaced_known.get(locale, ()):
            raise StoreError(f"Zachowano ręczny opis zmian dla {locale}.")
    return rows


def write_notes(api, version, previous, notes, report, *, replaced_notes=None, replaced_version=None):
    rows = check_notes(api, version, previous, notes, replaced_notes=replaced_notes,
                       replaced_version=replaced_version)
    for locale, row in rows.items():
        if row["attributes"].get("whatsNew") != notes[locale]:
            api.patch(row, {"whatsNew": notes[locale]})
    saved = _note_rows(api, version)
    if saved.keys() != rows.keys() or any(v["attributes"].get("whatsNew") != notes[k] for k, v in saved.items()):
        raise StoreError("Apple nie potwierdziło wszystkich opisów zmian.")
    report.info(f"Potwierdzono opisy zmian w {len(saved)} lokalizacjach.")


def prepare_update(api, app, number, build, report, *, replaced_notes=None, replaced_version=None):
    if not re.fullmatch(r"[0-9]+", build):
        raise StoreError("Nieprawidłowy numer kompilacji.")
    notes = update_notes(number)
    version, previous = version_for_update(api, app, number)
    report.info(f"iOS {number} - {version['attributes']['appVersionState']}")
    attach(api, app, version, build, report)
    write_notes(api, version, previous, notes, report, replaced_notes=replaced_notes,
                replaced_version=replaced_version)
    review(api, app, version, report, previous)
    if report.errors:
        return 1
    if not version["attributes"].get("copyright"):
        copyright_text = os.getenv("APP_COPYRIGHT") or previous["attributes"].get("copyright") or "2026 Home Labs"
        api.patch(version, {"copyright": copyright_text})
    selected = related(api, version, "build")
    if not selected or selected["attributes"]["version"] != build or selected["attributes"]["processingState"] != "VALID":
        raise StoreError("Przypisana kompilacja zmieniła się przed przygotowaniem szkicu.")
    submission = draft_items(api, app, [version])
    items = api.list(path(submission) + "/items", {"include": "appStoreVersion"})
    active = [item for item in items if item["attributes"]["state"] != "REMOVED"]
    if (len(active) != 1 or active[0]["relationships"].get("appStoreVersion", {}).get("data") != ref(version)
            or active[0]["attributes"]["state"] != "READY_FOR_REVIEW"):
        raise StoreError("Nie potwierdzono pojedynczej wersji w szkicu App Review.")
    report.notice(f"iOS {number} ({build}) - READY_FOR_REVIEW. Wersja pozostaje w szkicu.")
    return 0


def prepare(api, args, report):
    app = api.app(asc.identifiers(os.environ)[0])
    report.notice(f"https://appstoreconnect.apple.com/apps/{app['id']}/distribution/ios/version/inflight")
    if args.update:
        return prepare_update(api, app, args.version, args.build, report)
    info, version, update = editable(api, app, args.version)
    steps = [("Kategorie", lambda: categories(api, info)), ("Wiek", lambda: age_rating(api, info)),
             ("Recenzja", lambda: review(api, app, version, report))]
    if not version["attributes"].get("copyright"):
        copyright_text = os.getenv("APP_COPYRIGHT") or "2026 Home Labs"
        steps.append(("Prawa autorskie", lambda: api.patch(version, {"copyright": copyright_text})))
    if not update:
        steps.append(("Pobranie i dostępność", lambda: setup_download(api, app)))
    steps.append(("Build", lambda: attach(api, app, version, args.build, report)))
    for title, action in steps:
        try:
            action()
            report.info(title + " - zakończono")
        except StoreError as error:
            report.error(f"{title} - {error}")
    return int(bool(report.errors))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True)
    parser.add_argument("--update", action="store_true", help="Przygotuj tylko szkic aktualizacji istniejącej aplikacji.")
    parser.add_argument("--build", required=True)
    args = parser.parse_args()
    try:
        sys.exit(prepare(StoreAPI.from_env(), args, asc.Report()))
    except (OSError, ValueError, StoreError) as error:
        asc.Report().error(str(error))
        sys.exit(1)
