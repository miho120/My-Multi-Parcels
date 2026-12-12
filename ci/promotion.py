#!/usr/bin/env python3
"""Polska promocja Pro. Od 1 lutego 2027 ceny standardowe obejmują nowych klientów.
Domyślnie tylko odczyt. --apply zapisuje wyłącznie brakujące daty podwyżek na obu szkicach.
"""

import argparse
from datetime import date, datetime
from decimal import Decimal
import os
import sys
import time
from zoneinfo import ZoneInfo

import asc
from store_api import StoreAPI, StoreError, ref

STANDARD_FROM = "2027-02-01"
BUNDLE = "com.miho120.MyMultiParcels"
PLANS = {
    BUNDLE + ".pro.monthly": ("ONE_MONTH", "5.99", "9.99"),
    BUNDLE + ".pro.yearly": ("ONE_YEAR", "29.99", "59.99"),
}
POL = {"type": "territories", "id": "POL"}


def _today():
    return datetime.now(ZoneInfo("Europe/Warsaw")).date()


def _date(value):
    parsed = date.fromisoformat(str(value))
    if parsed.isoformat() != str(value):
        raise StoreError("Wymagana data YYYY-MM-DD.")
    return parsed


def _path(sub):
    return f"/v1/subscriptions/{sub['id']}"


def _points(api, sub):
    attrs = sub["attributes"]
    if attrs.get("productId") not in PLANS or sub["type"] != "subscriptions":
        raise StoreError("Nieznany produkt Pro.")
    period, promo, regular = PLANS[attrs["productId"]]
    if attrs.get("subscriptionPeriod") != period or attrs.get("groupLevel") != 1:
        raise StoreError("Niezgodny okres lub poziom Pro.")
    points = api.list(_path(sub) + "/pricePoints",
                      {"filter[territory]": "POL", "filter[planType]": "UPFRONT", "limit": 8000})
    result = []
    for amount in (promo, regular):
        exact = [ref(p) for p in points if Decimal(p["attributes"]["customerPrice"]) == Decimal(amount)]
        if len(exact) != 1 or exact[0]["type"] != "subscriptionPricePoints" or exact[0] in result:
            raise StoreError(f"Brak jednoznacznego progu {amount} PLN dla {period}.")
        result.append(exact[0])
    return result


def _prices(api, sub, start, points, territories):
    """False wyłącznie dla oryginalnego cennika bez zaplanowanej podwyżki."""
    promo, regular = points
    rows = api.list(_path(sub) + "/prices", {"filter[planType]": "UPFRONT", "limit": 200,
                    "include": "territory,subscriptionPricePoint,additionalPriceTiers"})
    seen, polish = set(), {}
    for row in rows:
        rel, attrs = row["relationships"], row["attributes"]
        country = rel["territory"]["data"]["id"]
        point = rel["subscriptionPricePoint"]["data"]
        if (row["type"] != "subscriptionPrices" or rel["territory"]["data"]["type"] != "territories"
                or point["type"] != "subscriptionPricePoints" or attrs.get("planType") != "UPFRONT"
                or rel.get("additionalPriceTiers", {}).get("data")
                or (country != "POL" and (country in seen or attrs.get("preserved")))):
            raise StoreError("Nieobsługiwany cennik Pro.")
        seen.add(country)
        if country == "POL":
            if point not in points or point["id"] in polish:
                raise StoreError("Inna lub powtórzona polska cena Pro.")
            polish[point["id"]] = attrs
    if seen != territories or "POL" not in seen:
        raise StoreError("Apple nie zwróciło pełnego cennika.")
    old, new = polish.get(promo["id"]), polish.get(regular["id"])
    today = _today()
    if old is not None and old.get("startDate") and _date(old["startDate"]) > min(today, start):
        raise StoreError("Niewłaściwa data ceny promocyjnej.")
    if new is None:
        if old is None or old.get("preserved") or today >= start:
            raise StoreError("Brak bieżącej ceny promocyjnej.")
        return False
    if new.get("startDate") != start.isoformat() or new.get("preserved"):
        raise StoreError("Inna data lub status ceny standardowej. Pozostawiono bez zmian.")
    if today < start and old is None:
        raise StoreError("Brak ceny promocyjnej przed planowaną podwyżką.")
    if old is not None and old.get("preserved") is not True:
        raise StoreError("Apple nie potwierdziło zachowania ceny promocyjnej przy odnowieniu.")
    return True


def verify_configured_prices(api, sub, start_date=STANDARD_FROM):
    """Odczyt dla CI zastępujący pricing() po zaplanowaniu promocji. Nic nie zapisuje."""
    territories = {t["id"] for t in api.list("/v1/territories", {"limit": 200})}
    if not _prices(api, sub, _date(start_date), _points(api, sub), territories):
        raise StoreError("Apple nie potwierdziło zaplanowanej podwyżki.")


def _draft(api, sub):
    versions = api.list(_path(sub) + "/versions")
    if (sub["attributes"].get("state") != "READY_TO_SUBMIT" or len(versions) != 1
            or versions[0]["attributes"]["state"] not in {"PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW"}):
        raise StoreError("Zmiana jest dozwolona tylko w niewysłanym szkicu Pro.")
    plans = api.list(_path(sub) + "/planAvailabilities", {"include": "availableTerritories"})
    types = [p["attributes"]["planType"] for p in plans]
    if types.count("UPFRONT") != 1 or len(set(types)) != len(types):
        raise StoreError("Oczekiwano jednego planu płatności z góry.")
    for plan in plans:
        mode = plan["attributes"]["planType"]
        if (mode not in {"UPFRONT", "MONTHLY"} or plan["attributes"].get("availableInNewTerritories") is not False
                or plan["relationships"]["availableTerritories"]["data"] != ([POL] if mode == "UPFRONT" else [])):
            raise StoreError("Oczekiwano sprzedaży Pro tylko w Polsce.")
    offers = api.list(_path(sub) + "/introductoryOffers", {"filter[territory]": "POL"})
    if len(offers) != 1:
        raise StoreError("Oczekiwano jednej polskiej oferty próbnej.")
    trial = offers[0]["attributes"]
    if (trial.get("offerMode") != "FREE_TRIAL" or trial.get("duration") != "TWO_WEEKS"
            or trial.get("targetSubscriptionPlanType") not in {None, "UPFRONT"}
            or trial.get("numberOfPeriods") != 1 or trial.get("endDate")
            or (trial.get("startDate") and _date(trial["startDate"]) > _today())):
        raise StoreError("Brak aktywnego 14-dniowego okresu próbnego.")


def schedule(api, *, apply=False):
    """Sprawdź oba plany przed pierwszym zapisem. Powtórzenie dokończy częściowy zapis."""
    start = _date(STANDARD_FROM)
    if start <= _today() or asc.identifiers(os.environ)[0] != BUNDLE:
        raise StoreError("Wymagana przyszła data oraz aplikacja Multi Parcels.")
    app = api.app(BUNDLE)
    groups = [g for g in api.list(f"/v1/apps/{app['id']}/subscriptionGroups")
              if g["attributes"]["referenceName"] == "Multi Parcels Pro"]
    if len(groups) != 1:
        raise StoreError("Oczekiwano jednej grupy Multi Parcels Pro.")
    subs = api.list(f"/v1/subscriptionGroups/{groups[0]['id']}/subscriptions")
    if (len(subs) != 2 or {s["attributes"]["productId"] for s in subs} != set(PLANS)
            or len({s["id"] for s in subs}) != 2):
        raise StoreError("Oczekiwano dokładnie dwóch produktów Pro.")
    territories = {t["id"] for t in api.list("/v1/territories", {"limit": 200})}
    pending = []
    for sub in subs:
        _draft(api, sub)
        points = _points(api, sub)
        ready = _prices(api, sub, start, points, territories)
        if not ready:
            pending.append((sub, points))
        period, promo, regular = PLANS[sub["attributes"]["productId"]]
        status = "potwierdzono termin" if ready else "brak terminu"
        print(f"{period} POL {promo} → {regular} PLN od {start}, {status}.", flush=True)
    if not apply:
        return
    for sub, points in pending:
        fresh = api.request("GET", _path(sub))["data"]
        if (ref(fresh) != ref(sub) or fresh["attributes"]["productId"] != sub["attributes"]["productId"]
                or start <= _today()):
            raise StoreError("Zmienił się produkt lub minął termin planowania cen.")
        _draft(api, fresh)
        if _prices(api, sub, start, points, territories):
            continue
        api.create("subscriptionPrices", {"planType": "UPFRONT", "startDate": start.isoformat(),
                   "preserveCurrentPrice": True}, subscription=sub, territory=POL, subscriptionPricePoint=points[1])
        # Ponawiamy wyłącznie odczyt. Apple zwraca preserved dla ceny, nie echo preserveCurrentPrice.
        for attempt in range(6):
            if attempt:
                time.sleep(4)
            if _prices(api, sub, start, points, territories):
                print(f"{sub['attributes']['productId']} – potwierdzono ceny i termin w Apple.", flush=True)
                break
        else:
            raise StoreError("Apple nie potwierdziło zmiany. Sprawdź oba plany przed ponowieniem.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    try:
        schedule(StoreAPI.from_env(), apply=args.apply)
    except (OSError, ValueError, StoreError) as error:
        print(str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
