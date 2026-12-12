#!/usr/bin/env python3
"""Uzupełnij edytowalną wersję iOS bez publikacji. Poczekaj na konkretny build TestFlight."""

import argparse
from decimal import Decimal
import os
import sys
import time

import asc
from listing import editable
from store_api import StoreAPI, StoreError, resource
from subscriptions import TERRITORY, path

PREVIOUS_NOTES = """Multi Parcels tracks parcels in Poland. No app account is required. Skip optional onboarding
steps and use Parcels > + to track by number. Linking a carrier is optional and may require SMS.
To review without a real parcel, turn on Settings > About > Demo mode and relaunch the app. Demo mode
uses isolated sample data. Turn it off and relaunch to return to the real free account.
In normal mode, tap the Pro card at the top of Settings to purchase or restore. Free includes one phone
number, three carrier connections and location reminders. Both subscriptions unlock additional phone
numbers and carrier connections. An eligible Apple Account gets a single two-week trial across the group.
Location is optional. The system monitors pickup points and home for reminders on the device."""
NOTES = """Multi Parcels tracks parcels in Poland. No app account is required. Skip optional onboarding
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


def review(api, app, version, report):
    detail = related(api, version, "appStoreReviewDetail")
    saved = detail["attributes"] if detail else {}
    beta = related(api, app, "betaAppReviewDetail", {"fields[betaAppReviewDetails]": ",".join(CONTACT)})
    fallback = beta["attributes"] if beta else {}
    attrs = {}
    if not saved.get("contactEmail"):
        attrs["contactEmail"] = "hello@home-labs.pl"
    if saved.get("demoAccountRequired") is None:
        attrs["demoAccountRequired"] = False
    notes = saved.get("notes") or ""
    if PREVIOUS_NOTES in notes:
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


def availability(api, app):
    record = related(api, app, "appAvailabilityV2")
    if record:
        markets = api.list(f"/v2/appAvailabilities/{record['id']}/territoryAvailabilities",
                           {"include": "territory", "limit": 200})
        active = [m for m in markets if m["attributes"]["available"]]
        if len(active) != 1 or active[0]["relationships"]["territory"]["data"]["id"] != TERRITORY["id"]:
            raise StoreError("Istniejąca dostępność nie odpowiada jednemu rynkowi w Polsce. Zachowano ustawienia.")
        print("Potwierdzono dostępność aplikacji w Polsce.", flush=True)
        return
    # Przy pierwszym zapisie Apple wymaga jawnego stanu każdego terytorium.
    territories = api.list("/v1/territories", {"limit": 200})
    if not any(t["id"] == TERRITORY["id"] for t in territories):
        raise StoreError("Brak Polski w wykazie terytoriów Apple.")
    entries = []
    for territory in territories:
        attrs = {"available": territory["id"] == TERRITORY["id"], "preOrderEnabled": False}
        entry = resource("territoryAvailabilities", attrs, {"territory": territory})
        entry["id"] = "${" + territory["id"] + "}"
        entries.append(entry)
    data = resource("appAvailabilities", {"availableInNewTerritories": False},
                    {"app": app, "territoryAvailabilities": entries})
    api.request("POST", "/v2/appAvailabilities", body={"data": data, "included": entries})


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


def prepare(api, args, report):
    app = api.app(asc.identifiers(os.environ)[0])
    report.notice(f"https://appstoreconnect.apple.com/apps/{app['id']}/distribution/ios/version/inflight")
    info, version, update = editable(api, app, args.version)
    steps = [("Kategorie", lambda: categories(api, info)), ("Wiek", lambda: age_rating(api, info)),
             ("Recenzja", lambda: review(api, app, version, report))]
    if not version["attributes"].get("copyright"):
        copyright_text = os.getenv("APP_COPYRIGHT") or "2026 Home Labs"
        steps.append(("Prawa autorskie", lambda: api.patch(version, {"copyright": copyright_text})))
    if not update:
        steps.extend([("Pobranie", lambda: free_download(api, app)), ("Rynek", lambda: availability(api, app))])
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
    parser.add_argument("--build", required=True)
    args = parser.parse_args()
    try:
        sys.exit(prepare(StoreAPI.from_env(), args, asc.Report()))
    except (OSError, ValueError, StoreError) as error:
        asc.Report().error(str(error))
        sys.exit(1)
