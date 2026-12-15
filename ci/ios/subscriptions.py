#!/usr/bin/env python3
"""Pro w App Store Connect. Nie wysyła do oceny i nie modyfikuje aktywnych cenników.

    python3 ci/ios/subscriptions.py --apply --screenshot paywall-light.png
    python3 ci/ios/subscriptions.py --draft 1.0 --build 123
"""

import argparse
from contextlib import contextmanager
import datetime
from decimal import Decimal
import hashlib
import json
import os
from pathlib import Path
import sys
import time
from zoneinfo import ZoneInfo

import asc
from promotion import verify_configured_prices
from store_api import StoreAPI, StoreError, ref, resource

TERRITORY = {"type": "territories", "id": "POL"}
PERIODS = {"P1M": "ONE_MONTH", "P1Y": "ONE_YEAR"}
OFFER = {"duration": "TWO_WEEKS", "offerMode": "FREE_TRIAL", "numberOfPeriods": 1}
PREVIOUS_DESCRIPTIONS = {
    "pl_PL": "Więcej numerów telefonu i integracji",
    "en_US": "More phone numbers and integrations",
}
# Zrzut z wersji a93848c. Apple wystawia MD5 w sourceFileChecksum.
PREVIOUS_PAYWALL_MD5 = "51f69726803538e39aa815fad90a30b1"
PRICE_NOTE = (
    "In Poland, subscriptions started through January 31, 2027 renew at the launch price "
    "(PLN 5.99 monthly or PLN 29.99 annually) while the same plan stays active. From February 1, "
    "2027 the standard prices for new subscriptions are PLN 9.99 and PLN 59.99 respectively. "
    "The 40% and 50% comparisons use those scheduled prices for the same billing period. "
    "This is a storefront price schedule. No redemption code is required."
)
PREVIOUS_REVIEW_NOTE = (
    "Complete or skip onboarding and open Settings > Pro (top card). Choose the monthly or yearly plan. "
    "Free includes one phone number, three carrier connections and one named place. Pickup point reminders "
    "are always free. Both plans unlock additional phone numbers, more than three carrier connections "
    "and up to eight saved places. A 14-day free trial is available once per eligible Apple Account in "
    "this group. No carrier credentials or location access are required to open the paywall or restore "
    "purchases. The intended storefront is Poland."
)
REVIEW_NOTE = PREVIOUS_REVIEW_NOTE.removesuffix(" The intended storefront is Poland.") + " " + PRICE_NOTE


def catalog():
    """Te same identyfikatory, ceny i teksty co w lokalnych testach StoreKit."""
    config = json.loads((Path(asc.ROOT) / "ios/Config/Pro.storekit").read_text(encoding="utf-8"))
    group, = config["subscriptionGroups"]
    plans = group["subscriptions"]
    expected = {"P1M": Decimal("5.99"), "P1Y": Decimal("29.99")}
    if len(plans) != 2 or {p["recurringSubscriptionPeriod"]: Decimal(p["displayPrice"]) for p in plans} != expected:
        raise StoreError("Niezgodne ceny lub okresy Pro.")
    for plan in plans:
        trial = plan["introductoryOffer"]
        if (trial["numberOfPeriods"], trial["paymentMode"], trial["subscriptionPeriod"]) != (1, "free", "P2W"):
            raise StoreError("Okres próbny Pro musi trwać dwa tygodnie.")
        for loc in plan["localizations"]:
            if not (1 <= len(loc["displayName"]) <= 30 and 1 <= len(loc["description"]) <= 45):
                raise StoreError(f"Niepoprawna długość tekstów Pro ({loc['locale']}).")
    return group


def path(item):
    return f"/v1/{item['type']}/{item['id']}"


def resolve(api, app, group, create):
    groups = api.list(path(app) + "/subscriptionGroups")
    matches = [g for g in groups if g["attributes"]["referenceName"] == group["name"]]
    if not matches and create:
        matches = [api.create("subscriptionGroups", {"referenceName": group["name"]}, app=app)]
    if len(matches) != 1:
        raise StoreError("Nie udało się wskazać grupy Multi Parcels Pro.")
    owner = matches[0]
    existing = api.list(path(owner) + "/subscriptions")
    known = {plan["productID"] for plan in group["subscriptions"]}
    if any(s["attributes"]["productId"] not in known for s in existing):
        raise StoreError("Istniejąca grupa zawiera inne produkty. Pozostawiono ją bez zmian.")
    if create and any(s["attributes"].get("state") not in {"MISSING_METADATA", "READY_TO_SUBMIT"}
                      for s in existing):
        raise StoreError("Produkty Pro nie są w stanie edytowalnym. Pomijam konfigurację.")
    subscriptions = []
    for plan in group["subscriptions"]:
        product = plan["productID"]
        sub = next((s for s in existing if s["attributes"]["productId"] == product), None)
        attrs = {"name": plan["referenceName"], "productId": product,
                 "subscriptionPeriod": PERIODS[plan["recurringSubscriptionPeriod"]],
                 "groupLevel": plan["groupNumber"], "reviewNote": REVIEW_NOTE}
        if not sub and create:
            sub = api.create("subscriptions", attrs, group=owner)
        if not sub or any(sub["attributes"].get(k) != attrs[k] for k in ("subscriptionPeriod", "groupLevel")):
            raise StoreError(f"Brak produktu lub niezgodny okres bądź poziom subskrypcji {product}.")
        note = sub["attributes"].get("reviewNote") or ""
        if create and REVIEW_NOTE not in note and (not note or PREVIOUS_REVIEW_NOTE in note):
            previous = PREVIOUS_REVIEW_NOTE + " " + PRICE_NOTE
            api.patch(sub, {"reviewNote": note.replace(previous if previous in note else PREVIOUS_REVIEW_NOTE,
                                                       REVIEW_NOTE) or REVIEW_NOTE})
        subscriptions.append(sub)
    return owner, subscriptions


def localize(api, item, plan, group_name=None):
    relationship = "subscriptionGroup" if group_name else "subscription"
    kind = relationship + "Localizations"
    existing = {v["attributes"]["locale"]: v for v in api.list(path(item) + "/" + kind)}
    for loc in plan["localizations"]:
        locales = {"pl_PL": ["pl"], "en_US": ["en-GB", "en-US"]}[loc["locale"]]
        for locale in locales:
            if locale not in existing:
                attrs = {"locale": locale, "name": group_name or loc["displayName"]}
                if not group_name:
                    attrs["description"] = loc["description"]
                api.create(kind, attrs, **{relationship: item})
            elif not group_name:
                current = existing[locale]
                if current["attributes"].get("description") == PREVIOUS_DESCRIPTIONS[loc["locale"]]:
                    result = api.patch(current, {"description": loc["description"]})
                    if result["attributes"].get("description") != loc["description"]:
                        raise StoreError("Apple nie potwierdziło zmiany opisu " + locale)


def current_prices(api, sub):
    rows = api.list(path(sub) + "/prices", {"filter[planType]": "UPFRONT",
                                             "include": "territory,subscriptionPricePoint", "limit": 200})
    result = {}
    for row in rows:
        rel = row["relationships"]
        territory = rel["territory"]["data"]["id"]
        if territory in result or (row.get("attributes") or {}).get("preserved"):
            raise StoreError("Istnieje złożony cennik Pro. Pozostawiono go bez zmian.")
        result[territory] = rel["subscriptionPricePoint"]["data"]["id"]
    return result


def pricing(api, sub, amount):
    base = TERRITORY["id"]
    points = api.list(path(sub) + "/pricePoints",
                      {"filter[territory]": base, "filter[planType]": "UPFRONT", "limit": 8000})
    point = next((p for p in points if Decimal(p["attributes"]["customerPrice"]) == Decimal(amount)), None)
    if not point:
        raise StoreError(f"Apple nie oferuje dokładnie {amount} PLN. Nie wybrano innej ceny.")
    # Apple wymaga cennika wszystkich krajów również dla subskrypcji sprzedawanej tylko w Polsce.
    territories = {t["id"]: t for t in api.list("/v1/territories", {"limit": 200})}
    existing = current_prices(api, sub)
    if existing and existing.get(base) != point["id"]:
        raise StoreError("Istnieje inna cena Pro w Polsce. Pozostawiono ją bez zmian.")
    if existing.keys() == territories.keys() and base in existing:
        print(f"Potwierdzono komplet cen ({len(existing)}) i {amount} PLN.", flush=True)
        return
    if existing and set(existing) != {base}:
        raise StoreError("Niepełny niestandardowy cennik poza Polską. Pozostawiono go bez zmian.")
    equivalents = api.list(path(point) + "/equalizations", {"include": "territory", "limit": 8000})
    by_country = {base: point}
    for item in equivalents:
        country = item["relationships"]["territory"]["data"]["id"]
        if country in by_country and by_country[country]["id"] != item["id"]:
            raise StoreError("Niejednoznaczne przeliczniki cen Apple.")
        by_country[country] = item
    if territories.keys() != by_country.keys():
        raise StoreError(f"Niekompletny zestaw przeliczników Apple. Brakuje {sorted(territories.keys() - by_country.keys())}, "
                         f"nadmiarowe {sorted(by_country.keys() - territories.keys())}.")
    rows = []
    for code, territory in sorted(territories.items()):
        row = resource("subscriptionPrices", {"planType": "UPFRONT"},
                       {"subscription": sub, "territory": territory, "subscriptionPricePoint": by_country[code]})
        row["id"] = "${price-" + str(len(rows) + 1) + "}"
        rows.append(row)
    data = {**ref(sub), "relationships": {"prices": {"data": [ref(row) for row in rows]}}}
    api.request("PATCH", path(sub), body={"data": data, "included": rows})
    expected = {code: p["id"] for code, p in by_country.items()}
    for _ in range(6):
        if current_prices(api, sub) == expected:
            print(f"Zapisano i odczytano komplet cen ({len(rows)}) wraz z {amount} PLN.", flush=True)
            return
        time.sleep(4)
    raise StoreError("Apple jeszcze nie potwierdziło wszystkich cen.")


def availability(api, sub):
    # UPFRONT = płatność za każdy okres z góry (także dla subskrypcji miesięcznej).
    plans = api.list(path(sub) + "/planAvailabilities", {"include": "availableTerritories"})
    upfront = next((p for p in plans if p["attributes"]["planType"] == "UPFRONT"), None)
    if not upfront:
        api.create("subscriptionPlanAvailabilities", {"planType": "UPFRONT", "availableInNewTerritories": False},
                   subscription=sub, availableTerritories=[TERRITORY])
        return
    if TERRITORY not in upfront["relationships"]["availableTerritories"]["data"]:
        # Zagnieżdżona relacja zawiera najwyżej 50 terytoriów. Nigdy nie zawężaj
        # dostępności planu przy ponownej konfiguracji jego metadanych.
        countries = _available_territories(api, upfront)
        if not countries:
            api.patch(upfront, availableTerritories=[TERRITORY])
        elif TERRITORY["id"] not in countries:
            raise StoreError("Istniejąca dostępność Pro nie zawiera Polski. Pozostawiono ją bez zmian.")


def trial(api, sub):
    offers = api.list(path(sub) + "/introductoryOffers", {"filter[territory]": TERRITORY["id"]})
    today = datetime.datetime.now(ZoneInfo("Europe/Warsaw")).date().isoformat()
    for offer in offers:
        attrs = offer["attributes"]
        if attrs.get("endDate") and attrs["endDate"] < today:
            continue
        if (all(attrs.get(k) == v for k, v in OFFER.items()) and not attrs.get("endDate")
                and (attrs.get("startDate") or "") <= today):
            return
        raise StoreError("Istnieje inna aktywna lub zaplanowana oferta. Pozostawiono ją bez zmian.")
    api.create("subscriptionIntroductoryOffers", {**OFFER, "startDate": today}, subscription=sub, territory=TERRITORY)


def _available_territories(api, plan):
    rows = api.list(path(plan) + "/availableTerritories", {"limit": 200})
    return {row["id"] for row in rows}


def _upfront(api, sub):
    plans = api.list(path(sub) + "/planAvailabilities")
    upfront = [p for p in plans if p["attributes"]["planType"] == "UPFRONT"]
    if len(upfront) != 1 or upfront[0]["type"] != "subscriptionPlanAvailabilities":
        raise StoreError(f"{sub['attributes']['productId']} wymaga jednego planu UPFRONT.")
    return upfront[0]


def _trials(api, sub):
    offers = api.list(path(sub) + "/introductoryOffers", {"include": "territory", "limit": 200})
    # Apple stosuje datę lokalną sklepu. O północy nie zamieniaj kończącej się
    # oferty w innym kraju na nową, jeśli tam może jeszcze obowiązywać.
    now = datetime.datetime.now(datetime.timezone.utc)
    earliest = (now - datetime.timedelta(hours=12)).date().isoformat()
    latest = (now + datetime.timedelta(hours=14)).date().isoformat()
    active = set()
    for offer in offers:
        attrs = offer["attributes"]
        if attrs.get("targetSubscriptionPlanType") not in {None, "UPFRONT"}:
            continue
        if attrs.get("endDate") and attrs["endDate"] < earliest:
            continue
        code = offer["relationships"]["territory"]["data"]["id"]
        if (code in active or attrs.get("endDate") or (attrs.get("startDate") or "") > latest
                or not all(attrs.get(k) == v for k, v in OFFER.items())):
            raise StoreError(f"{sub['attributes']['productId']} {code} ma inną ofertę. Pozostawiono ją bez zmian.")
        active.add(code)
    return active


def _add_trial(api, sub, code):
    # Pozostaw wybór daty rozpoczęcia Apple. Wspólna
    # data z Warszawy może być już wczoraj lub dopiero jutro w innym kraju.
    attrs = {**OFFER, "targetSubscriptionPlanType": "UPFRONT"}
    for attempt in range(3):
        try:
            api.create("subscriptionIntroductoryOffers", attrs, subscription=sub,
                       territory={"type": "territories", "id": code})
            return
        except StoreError as exc:
            # Po utracie odpowiedzi najpierw sprawdź, czy oferta już powstała.
            transient = exc.status in {0, 429} or (exc.status or 0) >= 500
            if transient or exc.status == 409:
                time.sleep(2 ** (attempt + 1))
                if code in _trials(api, sub):
                    return
            if (exc.status in {400, 409, 422} and attempt == 0
                    and "startdate" in str(exc).lower().replace(" ", "")):
                attrs = {**attrs, "startDate": datetime.datetime.now(datetime.timezone.utc).date().isoformat()}
                continue
            if not transient or attempt == 2:
                raise StoreError(f"{sub['attributes']['productId']} {code} – {exc}", exc.status) from exc


def _expand_plan(api, sub, plan, countries):
    refs = [{"type": "territories", "id": code} for code in sorted(countries)]
    for attempt in range(3):
        try:
            api.patch(plan, {"availableInNewTerritories": True}, availableTerritories=refs)
            return
        except StoreError as exc:
            if exc.status not in {0, 429} and (exc.status or 0) < 500:
                raise
            time.sleep(2 ** (attempt + 1))
            fresh = _upfront(api, sub)
            available = _available_territories(api, fresh)
            if fresh["id"] != plan["id"] or available - countries:
                raise StoreError("Plan Pro lub lista terytoriów zmieniły się podczas aktualizacji.") from exc
            if available == countries and fresh["attributes"].get("availableInNewTerritories") is True:
                return
            if attempt == 2:
                raise


def worldwide(api, app, territories, *, apply=False):
    """Rozszerz sprzedaż bez zmiany cen ani warunków odnowień. Zwróć rynki z okresem próbnym."""
    countries = {row if isinstance(row, str) else row["id"] for row in territories}
    if TERRITORY["id"] not in countries:
        raise StoreError("Brak Polski w wykazie terytoriów Apple.")
    _, subs = resolve(api, app, catalog(), create=False)
    pending = []
    result = {}
    # Najpierw oba cenniki wraz z zachowaniem polskiej promocji przy odnowieniu.
    # Apple ma już osobną cenę dla każdego sklepu. Nie nadpisuj żadnej z nich.
    for sub in subs:
        product = sub["attributes"]["productId"]
        verify_configured_prices(api, sub)
        plan = _upfront(api, sub)
        available = _available_territories(api, plan)
        future = plan["attributes"].get("availableInNewTerritories") is True
        trials = _trials(api, sub)
        if available - countries:
            raise StoreError(f"{product} ma dodatkowe terytoria {sorted(available - countries)}. Zachowano je.")
        print(f"{product} – potwierdzono ceny. Dostępność {len(available)}/{len(countries)}, "
              f"nowe rynki {future}, próba 14 dni {len(trials & countries)}/{len(countries)}.", flush=True)
        pending.append((sub, plan, available != countries or not future, sorted(countries - trials)))
        result[product] = available & trials
    if not apply:
        return result

    for sub, plan, expand, missing in pending:
        product = sub["attributes"]["productId"]
        if expand:
            _expand_plan(api, sub, plan, countries)
        for count, code in enumerate(missing, 1):
            _add_trial(api, sub, code)
            if count % 25 == 0 or count == len(missing):
                print(f"{product} – dodano 14-dniowe okresy próbne w {count}/{len(missing)} sklepach.", flush=True)
        for attempt in range(6):
            if attempt:
                time.sleep(4)
            saved = _upfront(api, sub)
            available = _available_territories(api, saved)
            trials = _trials(api, sub)
            if (saved["id"] == plan["id"] and saved["attributes"].get("availableInNewTerritories") is True
                    and available == countries and countries <= trials):
                break
        else:
            raise StoreError(f"{product} – Apple nie potwierdziło pełnej dostępności z nowymi krajami. "
                             f"Brak sprzedaży {sorted(countries - available)}, brak próby {sorted(countries - trials)}.")
        verify_configured_prices(api, sub)
        result[product] = available & trials
        print(f"{product} – potwierdzono {len(available)} sklepów, przyszłe terytoria, "
              "14-dniową próbę, ceny i zachowanie promocji w Polsce.", flush=True)
    return result


def review_image(api, sub, content):
    result = api.request("GET", path(sub) + "/appStoreReviewScreenshot", optional=True)
    image = (result or {}).get("data")
    checksum = hashlib.md5(content).hexdigest()
    if image and (image["attributes"].get("assetDeliveryState") or {}).get("state") == "COMPLETE":
        previous = (image["attributes"].get("sourceFileChecksum") or "").lower()
        if previous == checksum:
            return
        if previous != PREVIOUS_PAYWALL_MD5:
            raise StoreError("Istnieje inny zrzut dla recenzenta. Zachowano go bez zmian.")
        api.request("DELETE", path(image))
        image = None
    if not image:
        image = api.create("subscriptionAppStoreReviewScreenshots",
                           {"fileName": "MultiParcelsPro.png", "fileSize": len(content)}, subscription=sub)
        image = api.upload(image, content)
    elif (image["attributes"].get("assetDeliveryState") or {}).get("state") == "AWAITING_UPLOAD":
        image = api.request("GET", path(image))["data"]
        image = api.upload(image, content)
    for _ in range(30):
        state = (image["attributes"].get("assetDeliveryState") or {}).get("state")
        if state == "COMPLETE":
            return
        if state == "FAILED":
            raise StoreError("Apple odrzuciło zrzut dla recenzenta.")
        time.sleep(2)
        image = api.request("GET", path(image))["data"]
    raise StoreError("Apple nie potwierdziło jeszcze przetworzenia zrzutu dla recenzenta.")


@contextmanager
def edit_draft_item(api, app, target):
    """Odłącz wyłącznie powiązanie ze szkicem, następnie przywróć je nawet po błędzie edycji."""
    kind = "subscriptionVersion"
    if target["type"] != "subscriptionVersions" or target["attributes"].get("state") != "READY_FOR_REVIEW":
        raise StoreError("Element nie jest w szkicu.")
    drafts = api.list(path(app) + "/reviewSubmissions",
                      {"filter[platform]": "IOS", "filter[state]": "READY_FOR_REVIEW"})
    if len(drafts) != 1:
        raise StoreError("Nie znaleziono jednego szkicu iOS.")
    submission = drafts[0]
    attrs = submission["attributes"]
    if attrs.get("state") != "READY_FOR_REVIEW" or attrs.get("platform") != "IOS" or attrs.get("submittedDate"):
        raise StoreError("Edycja wymaga niewysłanego szkicu iOS.")

    def attached():
        items = api.list(path(submission) + "/items", {"include": kind})
        return [i for i in items if i["type"] == "reviewSubmissionItems"
                and i["attributes"]["state"] == "READY_FOR_REVIEW"
                and i["relationships"].get(kind, {}).get("data") == ref(target)]

    selected = attached()
    if len(selected) != 1:
        raise StoreError("Nie znaleziono elementu z tej wersji w szkicu.")
    # DELETE usuwa wyłącznie reviewSubmissionItem. Apple blokuje tę operację po wysłaniu.
    api.request("DELETE", path(selected[0]))
    try:
        for attempt in range(10):
            if api.request("GET", path(target))["data"]["attributes"]["state"] == "PREPARE_FOR_SUBMISSION":
                break
            time.sleep(2)
        else:
            raise StoreError("Apple nie odblokowało edycji w szkicu.")
        yield
    finally:
        if not attached():
            api.create("reviewSubmissionItems", reviewSubmission=submission, **{kind: target})
        if len(attached()) != 1:
            raise StoreError("Apple nie potwierdziło ponownego przypisania elementu do szkicu.")
        print(f"Potwierdzono ponowne przypisanie {kind} do niewysłanego szkicu.", flush=True)


def plan_metadata(api, app, sub, plan, screenshot):
    try:
        localize(api, sub, plan)
        review_image(api, sub, screenshot)
    except StoreError as exc:
        # W niewysłanym szkicu Apple może zablokować opis lub wymianę zrzutu dla recenzenta.
        if exc.status != 409 or not any(key in str(exc).lower() for key in
                                        ("description", "subscriptionappstorereviewscreenshots")):
            raise
        version = review_version(api, sub)
        if not version or version["attributes"]["state"] != "READY_FOR_REVIEW":
            raise
        with edit_draft_item(api, app, version):
            localize(api, sub, plan)
            review_image(api, sub, screenshot)


def apply(api, app, group, screenshot, *, verify_pricing=False):
    owner, subs = resolve(api, app, group, create=True)
    localize(api, owner, group["subscriptions"][0], group_name=group["name"])
    errors = []
    for plan, sub in zip(group["subscriptions"], subs):
        print(f"Konfiguruję {plan['productID']} ({plan['displayPrice']} PLN).", flush=True)
        try:
            # Apple odrzuca cennik z HTTP 409, gdy plan nie jest jeszcze dostępny w Polsce.
            availability(api, sub)
            if verify_pricing:
                verify_configured_prices(api, sub)
                print("Potwierdzono polską cenę na start i harmonogram cen regularnych.", flush=True)
            else:
                pricing(api, sub, plan["displayPrice"])
            trial(api, sub)
            plan_metadata(api, app, sub, plan, screenshot)
            availability(api, sub)
            state = api.request("GET", path(sub))["data"]["attributes"]["state"]
            print(f"{plan['productID']} - {state}.", flush=True)
            if state == "MISSING_METADATA":
                raise StoreError("Apple nadal sygnalizuje niepełne dane produktu.")
        except StoreError as error:
            errors.append(f"{plan['productID']} – {error}")
    if errors:
        raise StoreError(" ".join(errors))


def review_version(api, item):
    versions = api.list(path(item) + "/versions")
    editable = [v for v in versions if v["attributes"]["state"] in {"PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW"}]
    if len(editable) == 1:
        return editable[0]
    if not editable and any(v["attributes"]["state"] == "APPROVED" for v in versions):
        return None
    raise StoreError(f"Nie udało się wskazać wersji do oceny dla {item['type']} {item['id']}.")


def draft(api, app, group, version, build):
    """Przygotuj tylko koszyk z wersją, grupą i planami. Wysłanie należy do wydawcy."""
    versions = api.list(path(app) + "/appStoreVersions", {"filter[platform]": "IOS", "filter[versionString]": version})
    if len(versions) != 1 or versions[0]["attributes"]["versionString"] != version:
        raise StoreError(f"Nie znaleziono wersji iOS {version}.")
    current = versions[0]
    selected = api.request("GET", path(current) + "/build")["data"]
    if not selected or selected["attributes"]["version"] != build or selected["attributes"]["processingState"] != "VALID":
        raise StoreError(f"Do wersji {version} nie przypisano zaakceptowanego buildu {build}.")
    owner, subs = resolve(api, app, group, create=False)
    targets = [current] + [review_version(api, item) for item in [owner] + subs]
    targets = [target for target in targets if target]
    return draft_items(api, app, targets)


def draft_items(api, app, targets):
    """Add only the requested items. Never submit the review."""
    drafts = api.list(path(app) + "/reviewSubmissions", {"filter[platform]": "IOS", "filter[state]": "READY_FOR_REVIEW"})
    if len(drafts) > 1:
        raise StoreError("Znaleziono kilka szkiców zgłoszenia iOS.")
    submission = drafts[0] if drafts else api.create("reviewSubmissions", {"platform": "IOS"}, app=app)
    links = {"appStoreVersions": "appStoreVersion", "subscriptionVersions": "subscriptionVersion",
             "subscriptionGroupVersions": "subscriptionGroupVersion"}
    errors = []
    for target in targets:
        # Apple może powiązać zależności przy dodawaniu poprzedniego elementu.
        items = api.list(path(submission) + "/items", {"include": ",".join(links.values())})
        present = []
        for item in items:
            if item["attributes"]["state"] == "REMOVED":
                continue
            related = [rel.get("data") for rel in item.get("relationships", {}).values() if rel.get("data")]
            if len(related) != 1 or related[0] not in [ref(t) for t in targets]:
                raise StoreError("Szkic zawiera inne pozycje. Nie zmieniono ich.")
            present += related
        if ref(target) not in present:
            try:
                api.create("reviewSubmissionItems", reviewSubmission=submission, **{links[target["type"]]: target})
            except StoreError as exc:
                if exc.status != 409:
                    raise
                # Brak deklaracji dla aplikacji nie musi blokować przygotowania grupy i planów Pro.
                errors.append(f"{target['type']} - {exc}")
                continue
        print(f"W szkicu iOS - {target['type']}", flush=True)
    if errors:
        raise StoreError("Nie dodano do szkicu. " + " | ".join(errors))
    return submission


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--apply", action="store_true")
    mode.add_argument("--draft", metavar="VERSION")
    parser.add_argument("--verify-pricing", action="store_true", help="Sprawdź harmonogram bez zmiany cen.")
    parser.add_argument("--screenshot", type=Path)
    parser.add_argument("--build")
    args = parser.parse_args()
    if args.apply and not args.screenshot or args.draft and not args.build:
        parser.error("--apply wymaga --screenshot, a --draft wymaga --build.")
    report = asc.Report()
    try:
        group = catalog()
        api = StoreAPI.from_env()
        app = api.app(asc.identifiers(os.environ)[0])
        if args.apply:
            screenshot = args.screenshot.read_bytes()
            if not screenshot.startswith(b"\x89PNG\r\n\x1a\n"):
                raise StoreError("Brak zrzutu PNG dla recenzenta.")
            apply(api, app, group, screenshot, verify_pricing=args.verify_pricing)
            report.notice("Skonfigurowano dwa plany Pro w Polsce, z 14-dniowym okresem próbnym.")
        else:
            draft(api, app, group, args.draft, args.build)
            report.notice(f"Przygotowano szkic do oceny iOS {args.draft} ({args.build}). Nie wysłano go do Apple.")
    except (OSError, ValueError, StoreError) as error:
        report.error(str(error))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
