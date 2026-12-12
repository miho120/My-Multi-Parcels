#!/usr/bin/env python3
"""Odczytaj stan wersji, dystrybucji w Polsce i wymagania dla strony produktu."""

import os
import sys
import json

import asc
from store_api import StoreAPI, StoreError

HEADER = "PRODUCT_PAGE_HEADER_ASSET"
SEARCH = "APP_STORE_SEARCH_RESULTS_ASSET"


def check_app(api, app):
    root = f"/v1/apps/{app['id']}"
    for version in api.list(root + "/appStoreVersions", {"filter[platform]": "IOS"}):
        attrs = version["attributes"]
        print("iOS", attrs["versionString"], attrs["appVersionState"])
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
    for group in api.list(root + "/subscriptionGroups"):
        for sub in api.list(f"/v1/subscriptionGroups/{group['id']}/subscriptions"):
            print("Subskrypcja", sub["attributes"]["productId"], sub["attributes"]["state"])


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
