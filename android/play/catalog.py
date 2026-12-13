"""The two PL base plans share trial eligibility. Never migrate legacy price cohorts."""

from copy import deepcopy
from datetime import datetime
from zoneinfo import ZoneInfo

PACKAGE = "pl.homelabs.multiparcels"
PRODUCT = "multiparcels_pro"
PLANS = {"monthly": ("P1M", 5, 9), "annual": ("P1Y", 29, 59)}
WARSAW = ZoneInfo("Europe/Warsaw")
CUTOFF = datetime(2027, 2, 1, tzinfo=WARSAW)
SUB = f"subscriptions/{PRODUCT}"


def price(units):
    return {"currencyCode": "PLN", "units": str(units), "nanos": 990_000_000}


def plan(key, standard):
    duration, intro, regular = PLANS[key]
    return {
        "basePlanId": key,
        "autoRenewingBasePlanType": {"billingPeriodDuration": duration},
        "regionalConfigs": [{
            "regionCode": "PL", "newSubscriberAvailability": True,
            "price": price(regular if standard else intro),
        }],
    }


def trial(key):
    return {
        "packageName": PACKAGE, "productId": PRODUCT, "basePlanId": key, "offerId": f"trial-{key}",
        "targeting": {"acquisitionRule": {"scope": {"thisSubscription": {}}}},
        "regionalConfigs": [{"regionCode": "PL", "newSubscriberAvailability": True}],
        "phases": [{
            "duration": "P14D", "recurrenceCount": 1,
            "regionalConfigs": [{"regionCode": "PL", "free": {}}],
        }],
    }


def check_or_update(current, standard):
    """Keep Play defaults and unmanaged fields. Only allow the one planned PL increase."""
    updated = deepcopy(current)
    by_id = {p["basePlanId"]: p for p in updated}
    if set(by_id) != set(PLANS):
        raise ValueError(f"{PRODUCT} has unexpected plans. Check Play Console.")
    for key, (duration, intro, regular) in PLANS.items():
        p = by_id[key]
        if p.get("autoRenewingBasePlanType", {}).get("billingPeriodDuration") != duration:
            raise ValueError(f"Unexpected billing period for {key}")
        if p.get("state") not in {"DRAFT", "ACTIVE"}:
            raise ValueError(f"Refusing to reactivate {key}")
        available = [r for r in p["regionalConfigs"] if r.get("newSubscriberAvailability")]
        if len(available) != 1 or available[0]["regionCode"] != "PL":
            raise ValueError(f"Unexpected regions for {key}")
        if available[0]["price"] not in (price(intro), price(regular)):
            raise ValueError(f"Unexpected price for {key}")
        if standard:
            available[0]["price"] = price(regular)
        elif available[0]["price"] != price(intro):
            raise ValueError(f"Refusing to lower the current price of {key}")
    return updated


def verify_trial(offer, expected):
    # Play may return a 14-day free period as two weeks. Keep every other rule exact.
    offer = deepcopy(offer)
    for phase in offer.get("phases", []):
        if phase.get("duration") == "P2W":
            phase["duration"] = "P14D"
    for field in ("offerId", "basePlanId", "targeting", "phases", "regionalConfigs"):
        if offer.get(field) != expected[field]:
            raise ValueError(f"Unexpected {field} for {expected['offerId']}")
    if offer.get("startTime") or offer.get("endTime") or offer.get("state") not in {"DRAFT", "ACTIVE"}:
        raise ValueError(f"Unexpected validity of {expected['offerId']}")


def configure(api, texts, prices_only=False, now=None):
    standard = (now or datetime.now(WARSAW)) >= CUTOFF
    if prices_only and not standard:
        print("Launch prices still apply")
        return
    sub = api("GET", SUB, optional=True)
    if sub is None and prices_only:
        raise ValueError(f"Missing subscription {PRODUCT}. Run catalog first.")

    # Query the current regions version. PL base prices below are explicit end-user prices.
    regions = api("POST", "pricing:convertRegionPrices", {"price": price(5)})["regionVersion"]["version"]
    query = {"regionsVersion.version": regions}
    localizations = [dict(t["subscription"], languageCode=lang) for lang, t in texts.items()]
    if sub is None:
        sub = api("POST", "subscriptions", {
            "packageName": PACKAGE, "productId": PRODUCT,
            "basePlans": [plan(k, standard) for k in PLANS],
            "listings": localizations,
        }, query={**query, "productId": PRODUCT})
        print("Created subscription multiparcels_pro")

    old = sub["basePlans"]
    updated = check_or_update(old, standard)
    if updated != old:
        # basePlans is a repeated field. PATCH must include both plans and preserve settings.
        for p in updated:
            p.pop("state", None)
        sub = api("PATCH", SUB, {
            "packageName": PACKAGE, "productId": PRODUCT, "basePlans": updated,
        }, query={**query, "updateMask": "basePlans"})
        if check_or_update(sub["basePlans"], standard) != sub["basePlans"]:
            raise ValueError("Google Play did not confirm both PL prices")
        print("New subscriber prices updated. Existing price cohorts retained.")
    if prices_only:
        return

    # Add missing translations without replacing text edited by the owner in Play Console.
    existing = sub["listings"]
    languages = {row["languageCode"] for row in existing}
    missing = [row for row in localizations if row["languageCode"] not in languages]
    if missing:
        sub = api("PATCH", SUB, {
            "packageName": PACKAGE, "productId": PRODUCT, "listings": existing + missing,
        }, query={**query, "updateMask": "listings"})
        if set(texts) - {row["languageCode"] for row in sub["listings"]}:
            raise ValueError("Google Play did not confirm the requested Pro translations")

    for p in sub["basePlans"]:
        key = p["basePlanId"]
        path = f"{SUB}/basePlans/{key}"
        if p["state"] == "DRAFT":
            api("POST", path + ":activate", {})
        expected = trial(key)
        offer_id = expected["offerId"]
        url = f"{path}/offers/{offer_id}"
        offer = api("GET", url, optional=True)
        if offer is None:
            offer = api("POST", path + "/offers", expected, query={**query, "offerId": offer_id})
        verify_trial(offer, expected)
        if offer["state"] == "DRAFT":
            offer = api("POST", url + ":activate", {})
        if offer["state"] != "ACTIVE":
            raise ValueError(f"Play did not confirm {offer_id}")
        print(f"Configured {key} with {offer_id}")
