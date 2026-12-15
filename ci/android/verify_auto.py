"""Verify Android Auto registration in the packaging manifest and the resulting APK/AAB."""

import os
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
from zipfile import ZipFile


artifact, packaging_xml = map(Path, sys.argv[1:])
enabled = os.getenv("ANDROID_AUTO", "").strip().lower() != "false"
android = "{http://schemas.android.com/apk/res/android}"
permission = "androidx.car.app.MAP_TEMPLATES"
descriptor = "com.google.android.gms.car.application"
api_level = "androidx.car.app.minCarApiLevel"
service = "pl.homelabs.multiparcels.PickupCarService"
action = "androidx.car.app.CarAppService"
category = "androidx.car.app.category.POI"


def check(condition, message):
    if not condition:
        raise SystemExit(f"{artifact.name}: {message}")


def named(tag, name):
    return f"{tag}[@{android}name='{name}']"


# Validate structure after merging all library and build-type manifests.
manifest = ET.parse(packaging_xml)
if enabled:
    check(manifest.find(named("uses-permission", permission)) is not None, permission)
    app = manifest.find("application")
    meta = app.find(named("meta-data", descriptor))
    check(meta is not None and meta.get(android + "resource") == "@xml/automotive_app_desc", descriptor)
    level = app.find(named("meta-data", api_level))
    check(level is not None and level.get(android + "value") == "5", api_level)
    car = app.find(named("service", service))
    check(car is not None and car.get(android + "exported") == "true"
          and car.get(android + "enabled", "true") == "true", "PickupCarService unavailable")
    check(any(intent.find(named("action", action)) is not None
              and intent.find(named("category", category)) is not None
              for intent in car.findall("intent-filter")), "Missing CarAppService POI intent filter")


# APK binary XML stores strings as UTF-8 or UTF-16LE. Bundle protobuf uses UTF-8.
def contains(data, value):
    return value.encode() in data or value.encode("utf-16le") in data


with ZipFile(artifact) as package:
    bundle = artifact.suffix == ".aab"
    compiled = package.read("base/manifest/AndroidManifest.xml" if bundle else "AndroidManifest.xml")
    for token in (permission, descriptor, api_level, service, action, category):
        check(contains(compiled, token) == enabled, f"Unexpected registration for {token} (Auto={enabled})")
    if enabled:
        resource = package.read(("base/" if bundle else "") + "res/xml/automotive_app_desc.xml")
        for token in ("automotiveApp", "uses", "template"):
            check(contains(resource, token), f"Invalid automotive_app_desc.xml: missing {token}")

print(f"{artifact.name}: Android Auto {'enabled' if enabled else 'disabled'}")
