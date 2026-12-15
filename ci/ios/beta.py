#!/usr/bin/env python3
"""Sprawdź dostępność builda w TestFlight i uzupełnij puste instrukcje dla testerów."""

import argparse
import os
from pathlib import Path
import sys
import time

import asc
from store_api import StoreAPI, StoreError

INSTRUCTIONS = Path(asc.ROOT) / "store" / "apple" / "testing"


def find_build(api, app, version, number, report, wait):
    filters = {"filter[app]": app["id"], "filter[version]": number,
               "filter[preReleaseVersion.version]": version, "filter[preReleaseVersion.platform]": "IOS"}
    # Po udanym eksporcie przez Xcode build może jeszcze nie być widoczny w API Apple.
    for attempt in range(60 if wait else 1):
        builds = api.list("/v1/builds", filters)
        if len(builds) > 1:
            raise StoreError("Niejednoznaczny numer kompilacji iOS.")
        if builds:
            attrs = builds[0]["attributes"]
            if attrs["version"] != number or attrs["expired"] or attrs["processingState"] not in ("PROCESSING", "VALID"):
                raise StoreError("Nieprawidłowa lub wygasła kompilacja iOS.")
            if attrs["processingState"] == "VALID":
                return builds[0]
        if wait and attempt < 59:
            if attempt % 4 == 0:
                report.info(f"Czekam na przetworzenie kompilacji {number} w TestFlight.")
            time.sleep(30)
    raise StoreError(f"Apple nie potwierdziło jeszcze gotowości kompilacji {number}. Ponów tylko weryfikację TestFlight.")


def prepare(api, version, number, report, wait=False):
    app = api.app(os.environ.get("APP_BUNDLE_ID") or asc.DEFAULT_BUNDLE_ID)
    if not app["attributes"].get("contentRightsDeclaration"):
        report.warning("Apple nie ma jeszcze deklaracji praw do treści. Sprawdź ją w informacjach o aplikacji.")
    build = find_build(api, app, version, number, report, wait)
    path = "/v1/builds/" + build["id"]
    details = api.request("GET", path + "/buildBetaDetail", params={"fields[buildBetaDetails]": "internalBuildState"})
    state = details["data"]["attributes"]["internalBuildState"]
    report.notice(f"TestFlight iOS {version} ({number}) - {state}")
    if state != "IN_BETA_TESTING":
        report.warning("Apple nie potwierdziło jeszcze aktywnych testów wewnętrznych tej kompilacji.")
    groups = api.list(f"/v1/apps/{app['id']}/betaGroups", {"fields[betaGroups]": "isInternalGroup,hasAccessToAllBuilds"})
    internal = [g for g in groups if g["attributes"]["isInternalGroup"]]
    if not internal:
        report.warning("W TestFlight nie ma grupy wewnętrznej.")
    elif any(g["attributes"]["hasAccessToAllBuilds"] for g in internal):
        report.notice("Grupa wewnętrzna ma automatyczny dostęp do kompilacji.")
    else:
        report.info("Grupy wewnętrzne korzystają z ręcznej dystrybucji.")

    localized = {item["attributes"]["locale"]: item for item in api.list(path + "/betaBuildLocalizations")}
    if not version or any(c not in "0123456789." for c in version) or not version[0].isdigit():
        raise StoreError("Nieprawidłowy numer wersji.")
    for file in sorted((INSTRUCTIONS / version).glob("*.txt")):
        locale = file.stem
        notes = file.read_text(encoding="utf-8").strip()
        if not notes or len(notes) > 4000:
            raise StoreError(f"Sprawdź instrukcje TestFlight {locale}.")
        item = localized.get(locale)
        if not item:
            api.create("betaBuildLocalizations", {"locale": locale, "whatsNew": notes}, build=build)
        elif not (item["attributes"].get("whatsNew") or "").strip():
            api.patch(item, {"whatsNew": notes})
        else:
            report.info(f"Zachowano istniejące instrukcje TestFlight {locale}.")
            continue
        report.info(f"Zapisano instrukcje TestFlight {locale}.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--wait", action="store_true")
    args = parser.parse_args()
    try:
        prepare(StoreAPI.from_env(), args.version, args.build, asc.Report(), wait=args.wait)
    except (OSError, ValueError, StoreError) as error:
        asc.Report().error(str(error))
        sys.exit(1)
