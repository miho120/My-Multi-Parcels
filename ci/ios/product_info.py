#!/usr/bin/env python3
"""Odczytaj stan wersji, dystrybucji w Polsce i wymagania dla strony produktu."""

import os
from collections import Counter
from decimal import Decimal
import hashlib
from pathlib import Path
import sys
import json

import asc
import subscriptions
from store_api import StoreAPI, StoreError

HEADER = "PRODUCT_PAGE_HEADER_ASSET"
SEARCH = "APP_STORE_SEARCH_RESULTS_ASSET"


def polish_prices(api, sub):
    """Odczyt cennika bez wprowadzania zmian, także gdy jest zaplanowana nowa cena."""
    root = subscriptions.path(sub)
    params = {"filter[territory]": "POL", "filter[planType]": "UPFRONT"}
    points = api.list(root + "/pricePoints", {**params, "limit": 8000})
    amounts = {p["id"]: Decimal(p["attributes"]["customerPrice"]) for p in points}
    # Końcówki stosowane w polskim cenniku Pro. Pomiń zagraniczne ceny i wpływy wydawcy.
    tiers = sorted({v for v in amounts.values() if 0 < v < 120 and v % 1 == Decimal("0.99")})
    print("Dostępne ceny PLN z końcówką 99 gr do 120 zł", ", ".join(map(str, tiers)))
    prices = api.list(root + "/prices", {**params, "include": "subscriptionPricePoint", "limit": 200})
    for row in prices:
        attrs = row.get("attributes") or {}
        price = row["relationships"]["subscriptionPricePoint"]["data"]["id"]
        print("Cennik POL", amounts.get(price, "?"), "PLN od", attrs.get("startDate") or "początku",
              "zachowana dla dotychczasowych klientów", bool(attrs.get("preserved")))
    for offer in api.list(root + "/introductoryOffers", {"filter[territory]": "POL"}):
        attrs = offer["attributes"]
        print("Oferta wstępna POL", attrs["offerMode"], attrs["duration"], attrs["numberOfPeriods"],
              attrs.get("startDate"), attrs.get("endDate"))
    codes = api.list(root + "/offerCodes", {"filter[territory]": "POL"})
    print("Liczba ofert z kodami POL", len(codes))


def check_app(api, app):
    root = f"/v1/apps/{app['id']}"
    for version in api.list(root + "/appStoreVersions", {"filter[platform]": "IOS"}):
        attrs = version["attributes"]
        print("iOS", attrs["versionString"], attrs["appVersionState"], "releaseType", attrs.get("releaseType"))
        if attrs["appVersionState"] in {"PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "DEVELOPER_REJECTED"}:
            review = api.request("GET", f"/v1/appStoreVersions/{version['id']}/appStoreReviewDetail",
                                 params={"fields[appStoreReviewDetails]": "notes"}, optional=True)
            notes = ((review or {}).get("data") or {}).get("attributes", {}).get("notes")
            print("Warunki cenowe w uwagach dla App Review", subscriptions.PRICE_NOTE in (notes or ""))
        build = api.request("GET", f"/v1/appStoreVersions/{version['id']}/build", optional=True)
        if (build or {}).get("data"):
            properties = build["data"]["attributes"]
            print("Build", properties["version"], properties["processingState"],
                  "usesNonExemptEncryption", properties.get("usesNonExemptEncryption"))
    print("Content Rights", app["attributes"].get("contentRightsDeclaration"))
    for info in api.list(root + "/appInfos"):
        print("App Information", info["attributes"]["state"])
    record = api.request("GET", root + "/appAvailabilityV2")["data"]
    markets = api.list(f"/v2/appAvailabilities/{record['id']}/territoryAvailabilities",
                       {"include": "territory", "limit": 200})
    poland = next(m["attributes"] for m in markets if m["relationships"]["territory"]["data"]["id"] == "POL")
    print("POL - dostępność", poland.get("available"), "status", poland.get("contentStatuses"))
    drafts = api.list(root + "/reviewSubmissions", {"filter[platform]": "IOS", "filter[state]": "READY_FOR_REVIEW"})
    for draft in drafts:
        kinds = "appStoreVersion,subscriptionGroupVersion,subscriptionVersion,appAssetLibraryImage"
        items = api.list(f"/v1/reviewSubmissions/{draft['id']}/items", {"include": kinds, "limit": 200})
        counts = Counter((key, item["attributes"]["state"]) for item in items
                         for key, rel in item.get("relationships", {}).items() if rel.get("data"))
        print("Szkic iOS", draft["attributes"]["state"], "wysłany", bool(draft["attributes"].get("submittedDate")),
              "liczba pozycji", len(items), dict(counts))
    with open(Path(asc.ROOT) / "store/apple/review/paywall.png", "rb") as file:
        expected = hashlib.md5(file.read()).hexdigest()
    plans = {p["productID"]: p for p in subscriptions.catalog()["subscriptions"]}
    for group in api.list(root + "/subscriptionGroups"):
        for sub in api.list(f"/v1/subscriptionGroups/{group['id']}/subscriptions"):
            product = sub["attributes"]["productId"]
            if product not in plans:
                continue
            plan = plans[product]
            descriptions = {loc["locale"]: loc["description"] for loc in plan["localizations"]}
            rows = api.list(f"/v1/subscriptions/{sub['id']}/subscriptionLocalizations")
            matched = {loc["attributes"]["locale"] for loc in rows if loc["attributes"].get("description") ==
                       descriptions["pl_PL" if loc["attributes"]["locale"] == "pl" else "en_US"]}
            art = api.request("GET", f"/v1/subscriptions/{sub['id']}/appStoreReviewScreenshot", optional=True)
            image = ((art or {}).get("data") or {}).get("attributes", {})
            verified = ((image.get("sourceFileChecksum") or "").lower() == expected and
                        (image.get("assetDeliveryState") or {}).get("state") == "COMPLETE")
            notes = sub["attributes"].get("reviewNote") or ""
            print("Subskrypcja", product, sub["attributes"]["state"], "aktualne opisy", sorted(matched),
                  "aktualny zrzut Pro", verified, "warunki cenowe w uwagach", subscriptions.PRICE_NOTE in notes)
            polish_prices(api, sub)


def specifications(api):
    entries = api.list("/v1/appAssetLibraryRefData")
    output = []
    for entry in entries:
        attrs = entry["attributes"]
        for asset_type in (HEADER, SEARCH):
            for feature in attrs.get("features") or []:
                if feature["featureId"] == "APP_STORE_VERSIONS":
                    for policy in feature.get("placementPolicies") or []:
                        if policy["placementType"] == asset_type:
                            print("Wersje iOS", json.dumps(policy))
            for placement in attrs.get("placementTypes") or []:
                if placement["placementTypeId"] == asset_type:
                    print("Typ", json.dumps(placement))
                    ids = {m["placementGroupId"] for m in placement["specMappings"]}
                    groups = [g for g in attrs["placementProfileGroups"] if g["placementProfileGroupId"] in ids]
                    print("Grupy", json.dumps(groups))
                    output.extend(groups)
            for spec in attrs.get("imageSpecs") or []:
                if asset_type in (spec.get("compatiblePlacementTypes") or []):
                    print("Grafika", json.dumps(spec))
    return output


if __name__ == "__main__":
    try:
        api = StoreAPI.from_env()
        check_app(api, api.app(os.environ.get("APP_BUNDLE_ID") or asc.DEFAULT_BUNDLE_ID))
        specifications(api)
    except (OSError, ValueError, StoreError) as error:
        asc.Report().error(str(error))
        sys.exit(1)
