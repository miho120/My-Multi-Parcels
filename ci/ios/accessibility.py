#!/usr/bin/env python3
"""Etykiety dostępności Multi Parcels dla iPhone'a i iPada.
Domyślnie odczyt. Tryb draft tworzy brakujące szkice i uzupełnia puste. Osobny tryb publish
wymaga opublikowanej wersji iOS i dokładnej zgodności z zapisanymi szkicami.
"""

import argparse
import os
import sys
import time

import asc
from store_api import StoreAPI, StoreError

BUNDLE = "com.miho120.MyMultiParcels"
DEVICES = ("IPHONE", "IPAD")
MODES = ("inspect", "draft", "publish")
KIND = "accessibilityDeclarations"
FEATURES = {
    "dark": "supportsDarkInterface",
    "reduced-motion": "supportsReducedMotion",
    "without-color": "supportsDifferentiateWithoutColorAlone",
    "larger-text": "supportsLargerText",
    "contrast": "supportsSufficientContrast",
    "voiceover": "supportsVoiceover",
    "voice-control": "supportsVoiceControl",
}
# Wyświetlamy również zastane etykiety multimediów, ale nie deklarujemy ich dla aplikacji.
LABELS = {value: key for key, value in FEATURES.items()}
LABELS.update(supportsAudioDescriptions="audio-descriptions", supportsCaptions="captions")


def parse_features(value):
    keys = [key.strip() for key in value.split(",")]
    if len(set(keys)) != len(keys) or not set(keys).issubset(FEATURES):
        raise StoreError("Wybierz sprawdzone funkcje bez powtórzeń. Dostępne opcje to " + ", ".join(FEATURES))
    return {FEATURES[key] for key in keys}


def enabled(item):
    return {key for key, value in item["attributes"].items() if key.startswith("supports") and value is True}


def show(items):
    for device in [*DEVICES, *sorted({i["attributes"]["deviceFamily"] for i in items} - set(DEVICES))]:
        records = [i for i in items if i["attributes"]["deviceFamily"] == device]
        if not any(i["attributes"]["state"] != "REPLACED" for i in records):
            print(f"{device} – brak bieżącej deklaracji.")
        for item in records:
            names = ", ".join(sorted(LABELS.get(key, key) for key in enabled(item)))
            print(f"{device} {item['attributes']['state']} – {names or 'brak zaznaczonych funkcji'}.")


def plan(items, mode, requested):
    """Przed każdym zapisem sprawdź oba urządzenia. Zachowaj istniejące zaznaczenia."""
    pending = {}
    for device in DEVICES:
        records = [i for i in items if i["attributes"]["deviceFamily"] == device
                   and i["attributes"]["state"] != "REPLACED"]
        if not records:
            if mode == "publish":
                raise StoreError(f"{device} – przed publikacją wymagany jest osobny szkic.")
            pending[device] = None
            continue
        if len(records) != 1:
            raise StoreError(f"{device} – wiele deklaracji. Sprawdź je w App Store Connect.")
        item = records[0]
        attrs = item["attributes"]
        if (item["type"] != KIND or attrs["state"] not in {"DRAFT", "PUBLISHED"}
                or any(key.startswith("supports") and value is not None and type(value) is not bool
                       for key, value in attrs.items())):
            raise StoreError(f"{device} – nierozpoznana deklaracja. Pozostawiono ją bez zmian.")
        current = enabled(item)
        if mode == "draft" and attrs["state"] == "DRAFT" and not current:
            # App Store Connect może już mieć pusty szkic dla danego urządzenia.
            # PATCH ustawia tylko wskazane flagi. Nie usuwaj szkicu ani nie twórz drugiego.
            pending[device] = item
        elif current != requested:
            raise StoreError(f"{device} – istniejąca deklaracja jest inna. Pozostawiono ją bez zmian.")
        elif mode == "publish" and attrs["state"] == "DRAFT":
            pending[device] = item
    return pending


def check_release(api, path):
    # https://developer.apple.com/help/app-store-connect/manage-app-accessibility/manage-accessibility-nutrition-labels/
    # Apple sprawdza dodatkowo dostępność konkretnego urządzenia przy publikacji.
    versions = api.list(path + "/appStoreVersions", {"filter[platform]": "IOS"})
    if not any(v["attributes"].get("platform") == "IOS"
               and v["attributes"].get("appVersionState") == "READY_FOR_DISTRIBUTION"
               and v["attributes"].get("downloadable") is True for v in versions):
        raise StoreError("Publikacja etykiet wymaga dostępnej w App Store wersji iOS. Zachowano szkice.")


def run(api, mode="inspect", features=""):
    if mode not in MODES or asc.identifiers(os.environ)[0] != BUNDLE:
        raise StoreError("Nieznany tryb lub inna aplikacja.")
    requested = parse_features(features) if mode != "inspect" or features else set()
    app = api.app(BUNDLE)
    root = f"/v1/apps/{app['id']}"
    path = root + "/" + KIND
    items = api.list(path)
    show(items)
    if mode == "inspect":
        return
    pending = plan(items, mode, requested)
    if mode == "publish" and pending:
        check_release(api, root)
    for device, original in pending.items():
        fresh = plan(api.list(path), mode, requested)
        if device not in fresh:
            continue
        if fresh[device] != original:
            raise StoreError(f"{device} – deklaracja zmieniła się w czasie operacji.")
        if mode == "draft":
            flags = {key: True for key in sorted(requested)}
            if original is None:
                saved = api.create(KIND, {"deviceFamily": device, **flags}, app=app)
            else:
                saved = api.patch(original, flags)
        else:
            saved = api.patch(original, {"publish": True})
        expected = "DRAFT" if mode == "draft" else "PUBLISHED"
        # Ponawiaj tylko odczyt. Następne wywołanie dokończy ewentualny zapis częściowy.
        for attempt in range(5):
            if attempt:
                time.sleep(3)
            items = api.list(path)
            if device not in plan(items, mode, requested) and any(
                item["id"] == saved["id"] and item["attributes"]["deviceFamily"] == device
                and item["attributes"]["state"] == expected for item in items
            ):
                break
        else:
            raise StoreError(f"{device} – Apple nie potwierdziło stanu {expected}.")
    if pending:
        final = api.list(path)
        if plan(final, mode, requested):
            raise StoreError("Nie potwierdzono obu deklaracji w Apple.")
        show(final)


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--mode", choices=MODES, default="inspect")
    parser.add_argument("--features", default="", help="Funkcje na obu urządzeniach, po przecinku. " + ", ".join(FEATURES))
    args = parser.parse_args()
    try:
        run(StoreAPI.from_env(), args.mode, args.features)
    except (OSError, ValueError, StoreError) as error:
        print(str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
