#!/usr/bin/env python3
"""Dostępność aplikacji i Pro. Domyślnie odczyt, bez zmian wersji, zgłoszeń i cen."""

import argparse
import os

import asc
import promotion
import release
import subscriptions
from store_api import StoreAPI, StoreError


def existing_prices(api, app):
    """Identyfikatory progów, daty i zachowanie stawek przy odnowieniu dla wszystkich sklepów."""
    _, products = subscriptions.resolve(api, app, subscriptions.catalog(), create=False)
    if (len({product["id"] for product in products}) != 2 or
            {product["attributes"]["productId"] for product in products} != set(promotion.PLANS)):
        raise StoreError("Oczekiwano dwóch różnych produktów Multi Parcels Pro.")
    prices = {}
    for product in products:
        rows = api.list(subscriptions.path(product) + "/prices", {
            "filter[planType]": "UPFRONT", "include": "territory,subscriptionPricePoint", "limit": 200})
        prices[product["id"]] = sorted(
            (row["relationships"]["territory"]["data"]["id"],
             row["relationships"]["subscriptionPricePoint"]["data"]["id"],
             row["attributes"].get("startDate") or "", bool(row["attributes"].get("preserved")))
            for row in rows
        )
    return prices


def run(api, report, *, apply=False):
    bundle = asc.identifiers(os.environ)[0]
    if bundle != promotion.BUNDLE:
        raise StoreError("Nieoczekiwany identyfikator aplikacji.")
    app = api.app(bundle)
    rows = api.list("/v1/territories", {"limit": 200})
    territories = {row["id"]: row for row in rows if row["type"] == "territories"}
    if "POL" not in territories or len(territories) != len(rows):
        raise StoreError("Niejednoznaczna lista krajów w App Store Connect.")
    report.info(f"Apple zwróciło {len(territories)} terytoriów.")
    release.verify_free_download(api, app, territories)
    before = existing_prices(api, app)
    # Najpierw udostępniamy oba plany z okresem próbnym. Dopiero wtedy rozszerzamy pobieranie.
    plans = subscriptions.worldwide(api, app, territories, apply=apply)
    if apply:
        if set(plans) != set(promotion.PLANS) or any(set(territories) != markets for markets in plans.values()):
            raise StoreError("Brak potwierdzenia obu planów Pro z próbą 14 dni dla wszystkich sklepów.")
        if before != existing_prices(api, app):
            raise StoreError("Zmienił się harmonogram cen Pro. Sprawdź cenniki w App Store Connect.")
        report.info("Potwierdzono niezmienione progi cenowe, daty i warunki odnowień Pro.")
    downloads = release.availability(api, app, apply=apply)
    ready = set(territories).intersection(downloads, *plans.values())
    report.notice(f"Sklepy z włączonym pobieraniem, oboma planami Pro i 14-dniową próbą: "
                  f"{len(ready)}/{len(territories)}. Dostępność publiczna zależy od statusu Apple.")
    if apply and ready != set(territories):
        raise StoreError("Nie potwierdzono konfiguracji dla: " + ", ".join(sorted(set(territories) - ready)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="Włącz dystrybucję na wszystkich rynkach Apple.")
    args = parser.parse_args()
    report = asc.Report()
    try:
        run(StoreAPI.from_env(), report, apply=args.apply)
    except (OSError, ValueError, StoreError) as error:
        report.error(str(error))
        raise SystemExit(1)
