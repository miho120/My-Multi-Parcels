#!/usr/bin/env python3
"""Google Play Android Publisher v3. Test releases, storefront and explicit Data safety updates."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import struct
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen
import zipfile

from catalog import PACKAGE, configure

BASE = Path(__file__).resolve().parent
SITE = BASE.parent / "website" / "android"
URL = "https://multiparcels.home-labs.pl/android"
# Play uses both regional and language-only tags. See support.google.com/googleplay/android-developer/answer/9844778
DEFAULT_LANGUAGE = "pl-PL"
SCREENSHOT_LOCALES = (DEFAULT_LANGUAGE, "en-US")
LOCALES = SCREENSHOT_LOCALES + (
    "bg", "cs-CZ", "da-DK", "de-DE", "el-GR", "es-ES", "et", "fi-FI", "fr-FR", "hr", "hu-HU",
    "it-IT", "lt", "lv", "nl-NL", "pt-PT", "ro", "sk", "sl", "sv-SE", "uk",
)
GALLERIES = {"phone": "phoneScreenshots", "tablet7": "sevenInchScreenshots", "tablet10": "tenInchScreenshots"}
SCREENS = ("01-list", "02-detail", "03-accounts", "04-settings")
CONTACT = {"contactEmail": "hello@home-labs.pl", "contactWebsite": URL + "/support.html"}
LIMITS = {"title": 30, "shortDescription": 80, "fullDescription": 4000, "releaseNotes": 500}
LISTING_FIELDS = ("title", "shortDescription", "fullDescription")
PAGE_MODES = ("draft", "listing", "listing-text")
APPLE_ONLY = ("iOS", "Apple", "App Store", "iPhone", "iPad", "Face ID", "Touch ID", "iCloud",
              "StoreKit", "CarPlay", "TestFlight", "iTunes")


def listings():
    result = {}
    for locale in LOCALES:
        source = BASE / "listings" / locale
        text = json.loads(source.with_suffix(".json").read_text())
        text["fullDescription"] = source.with_suffix(".txt").read_text().strip()
        if any(s in json.dumps(text, ensure_ascii=False) for s in APPLE_ONLY):
            raise ValueError(f"{locale}: remove references to Apple platforms")
        for key, limit in LIMITS.items():
            value = text[key]
            if not value.strip() or len(value) > limit:
                raise ValueError(f"{locale}: invalid {key}")
        if locale in SCREENSHOT_LOCALES and (
            set(text.get("alt", {})) != set(SCREENS) or not all(text["alt"].values())
        ):
            raise ValueError(f"{locale}: missing screenshot description")
        sub = text["subscription"]
        if not (0 < len(sub["title"]) <= 55 and 0 < len(sub["description"]) <= 200
                and 0 < len(sub["benefits"]) <= 4 and all(0 < len(b) <= 40 for b in sub["benefits"])):
            raise ValueError(f"{locale}: invalid subscription")
        result[locale] = text
    return result


def validate_png(path, kind):
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR" or not data.endswith(b"IEND\xaeB`\x82"):
        raise ValueError(f"{path}: missing or incomplete PNG")
    width, height, depth, color = struct.unpack(">IIBB", data[16:26])
    if kind == "icon":
        ok = (width, height, depth, color) == (512, 512, 8, 6) and len(data) <= 1024**2
    elif kind == "featureGraphic":
        ok = (width, height, depth, color) == (1024, 500, 8, 2) and len(data) < 15 * 1024**2
    else:
        w, h = sorted((width, height))
        ok = depth == 8 and color == 2 and 1080 <= w <= h <= 3840 and h <= 2.3 * w and len(data) <= 8 * 1024**2
        if ok and 9 * h != 16 * w:
            print(f"{path}: Play recommends a 16:9 or 9:16 capture")
    if not ok:
        raise ValueError(f"{path}: invalid dimensions, format or size ({width}x{height}, {depth}/{color})")
    return hashlib.sha256(data).hexdigest()


def validate_assets(assets):
    for kind in ("icon", "featureGraphic"):
        validate_png(assets / f"{kind}.png", kind)
    for locale in SCREENSHOT_LOCALES:
        for device in GALLERIES:
            folder = assets / locale / device
            hashes = {validate_png(folder / f"{shot}.png", device) for shot in SCREENS}
            if len(hashes) != len(SCREENS):
                raise ValueError(f"{folder}: repeated screenshots")


def signed_bundle(root):
    paths = list(root.rglob("*.aab"))
    if len(paths) != 1:
        raise ValueError("Expected exactly one signed Android App Bundle")
    with zipfile.ZipFile(paths[0]) as bundle:
        names = bundle.namelist()
        if "base/manifest/AndroidManifest.xml" not in names or not any(
            x.startswith("META-INF/") and x.endswith((".RSA", ".DSA", ".EC")) for x in names
        ):
            raise ValueError("Missing AAB manifest or signature")
    return paths[0]


def api(method, path, body=None, *, optional=False, query=None, upload=None):
    query = dict(query or {})
    headers = {"Authorization": "Bearer " + os.environ["PLAY_TOKEN"]}
    if upload:
        query["uploadType"] = "media"
        headers["Content-Type"] = "image/png" if upload.suffix == ".png" else "application/octet-stream"
        payload = upload.read_bytes()
    elif body is not None:
        headers["Content-Type"] = "application/json"
        payload = json.dumps(body).encode()
    else:
        payload = None
    endpoint = "https://androidpublisher.googleapis.com" + ("/upload" if upload else "")
    endpoint += f"/androidpublisher/v3/applications/{PACKAGE}/{path}"
    if query:
        endpoint += "?" + urlencode(query)
    req = Request(endpoint, method=method, headers=headers, data=payload)
    try:
        with urlopen(req, timeout=300) as res:
            return json.loads(res.read() or b"{}")
    except HTTPError as error:
        if optional and error.code == 404:
            return None
        try:
            reason = json.loads(error.read()).get("error", {}).get("message", "")[:400]
        except ValueError:
            reason = ""
        raise RuntimeError(f"Google Play {method} {path}: {error.code} {reason}") from None


def image_set(call, path, files):
    hashes = [hashlib.sha256(f.read_bytes()).hexdigest() for f in files]

    def current():
        return [i["sha256"].lower() for i in call("GET", path).get("images", [])]

    old = current()
    if old == hashes:
        return
    # This operation is scoped to the edit. Failed uploads discard the entire edit.
    if old:
        call("DELETE", path)
    for file in files:
        call("POST", path, upload=file)
    if current() != hashes:
        raise ValueError(f"Unconfirmed gallery or image order at {path}")


def page_details(call, edit):
    details = call("GET", edit + "/details")
    if details.get("defaultLanguage") != DEFAULT_LANGUAGE:
        raise ValueError(f"Set the default Play language to {DEFAULT_LANGUAGE} before updating the listing")
    return details


def update_listing_text(call, edit, texts):
    """Patch existing PL/EN text only, independently of the managed galleries."""
    page_details(call, edit)
    changed = False
    for locale in ("pl-PL", "en-US"):
        path = f"{edit}/listings/{locale}"
        current = call("GET", path)
        if current.get("language") != locale:
            raise ValueError(f"Expected an existing {locale} listing")
        text = texts[locale]
        fields = {k: text[k] for k in LISTING_FIELDS if current.get(k) != text[k]}
        if not fields:
            continue
        updated = call("PATCH", path, fields)
        if (updated.get("language") != locale or updated.get("video") != current.get("video")
                or any(updated.get(k) != text[k] for k in LISTING_FIELDS)):
            raise ValueError(f"Unconfirmed listing text or changed video for {locale}")
        print(f"Updated {locale} in edit: {', '.join(fields)}")
        changed = True
    return changed


def update_page(call, edit, texts, assets):
    details = page_details(call, edit)
    if any(details.get(k) != v for k, v in CONTACT.items()):
        call("PATCH", edit + "/details", CONTACT)
    for locale, text in texts.items():
        path = f"{edit}/listings/{locale}"
        current = call("GET", path, optional=True)
        fields = {k: text[k] for k in LISTING_FIELDS}
        if not current or any(current.get(k) != v for k, v in fields.items()):
            # Preserve a promo video added in Play Console.
            if current and current.get("video"):
                fields["video"] = current["video"]
            call("PUT", path, dict(fields, language=locale))
        # Play inherits the default locale's graphics for text-only translations.
        # Preserve any custom galleries added separately in Play Console.
        if locale not in SCREENSHOT_LOCALES:
            continue
        for kind in ("icon", "featureGraphic"):
            image_set(call, f"{path}/{kind}", [assets / f"{kind}.png"])
        for device, kind in GALLERIES.items():
            image_set(call, f"{path}/{kind}", [assets / locale / device / f"{s}.png" for s in SCREENS])


def update_internal(call, edit, texts, bundle, status):
    if status not in {"completed", "draft"}:
        raise ValueError("Invalid internal test status")
    path = edit + "/tracks/internal"
    current = call("GET", path, optional=True) or {}
    releases = current.get("releases", [])
    remote = call("GET", edit + "/bundles").get("bundles", [])
    digest = hashlib.sha256(bundle.read_bytes()).hexdigest()
    result = next((b for b in remote if b.get("sha256") == digest), None)
    if not result:
        result = call("POST", edit + "/bundles", upload=bundle)
    if result["sha256"] != digest:
        raise ValueError("Unconfirmed AAB digest")
    code = int(result["versionCode"])
    active = max((int(v) for r in releases for v in r.get("versionCodes", [])), default=0)
    if code < active:
        raise ValueError("Refusing to roll back an internal build")
    if any(r["status"] == "completed" and str(code) in r["versionCodes"] for r in releases):
        print(f"Build {code} already active in internal testing")
        return
    notes = [{"language": lang, "text": t["releaseNotes"]} for lang, t in texts.items()]
    release = {"name": f"Multi Parcels {code}", "versionCodes": [str(code)], "status": status, "releaseNotes": notes}
    # Staging a newer draft must leave the existing release available to testers.
    retained = [r for r in releases if r["status"] != "draft"] if status == "draft" else []
    call("PUT", path, {"track": "internal", "releases": retained + [release]})
    print(f"Staged build {code} on internal track ({status})")


def publish(call, mode, texts, assets=None, bundle=None, *, allow_review=False):
    if mode not in PAGE_MODES and mode != "internal":
        raise ValueError("Unknown publish mode")
    if allow_review and mode not in PAGE_MODES:
        raise ValueError("Review consent only applies to draft, listing and listing-text")
    edit = "edits/" + call("POST", "edits", {})["id"]
    try:
        if mode == "listing-text":
            if not update_listing_text(call, edit, texts):
                call("DELETE", edit)
                print("Google Play listing text already matches pl-PL and en-US")
                return
        elif mode in {"draft", "listing"}:
            update_page(call, edit, texts, assets)
        if mode in {"draft", "internal"}:
            update_internal(call, edit, texts, bundle, "completed" if mode == "internal" else "draft")
        call("POST", edit + ":validate", {})
        options = {"changesInReviewBehavior": "ERROR_IF_IN_REVIEW"}
        # Google rejects this parameter (even when false) for apps with automatic review.
        # Never change review policy on retry or cancel an ongoing review.
        if mode != "internal" and not allow_review:
            options["changesNotSentForReview"] = "true"
        try:
            call("POST", edit + ":commit", {}, query=options)
        except RuntimeError as error:
            if "changesNotSentForReview" in options and "changesNotSentForReview must not be set" in str(error):
                raise RuntimeError(
                    "Google wymaga automatycznej weryfikacji. Nie zapisano zmian. "
                    "Jeśli się zgadzasz, uruchom ręcznie ten sam tryb z zaznaczoną opcją allow_review."
                ) from error
            raise
    except Exception:
        try:
            call("DELETE", edit)
        except Exception as cleanup:
            print(f"Edit cleanup failed: {cleanup}")
        raise
    print(f"Google Play confirmed {mode}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("check", *PAGE_MODES, "internal", "tracks", "promote-draft", "promote",
                                         "catalog", "prices", "status", "safety"))
    parser.add_argument("--target-track", help="Exact existing test track ID for promote-draft or promote")
    parser.add_argument("--source-version", help="Android versionName from the signed bundle's source revision")
    parser.add_argument("--safety-sha256", help="SHA-256 of the reviewed Data safety CSV")
    parser.add_argument("--assets", type=Path)
    parser.add_argument("--bundle-dir", type=Path)
    parser.add_argument("--allow-review", action="store_true", help="Allow Google to review this listing or draft automatically")
    args = parser.parse_args()
    if args.mode in {"promote", "promote-draft"}:
        if not args.target_track or not args.source_version:
            parser.error(f"{args.mode} requires --target-track and --source-version")
    elif args.target_track is not None or args.source_version is not None:
        parser.error("--target-track and --source-version apply only to promote-draft and promote")
    if (args.mode == "safety") != (args.safety_sha256 is not None):
        parser.error("Use --safety-sha256 with safety only")
    if args.allow_review and args.mode not in PAGE_MODES:
        parser.error("--allow-review only applies to draft, listing and listing-text")
    if args.mode == "listing-text" and (args.assets or args.bundle_dir):
        parser.error("listing-text does not accept --assets or --bundle-dir")
    texts = listings()
    for page in ("privacy", "terms", "support"):
        contents = (SITE / (page + ".html")).read_text()
        if not all(token in contents for token in ('id="pl"', 'id="en"', CONTACT["contactEmail"])):
            raise ValueError(f"Missing Android page content in {page}")
    if args.mode in {"draft", "listing", "status"} and not args.assets:
        parser.error("--assets required")
    if args.mode in {"draft", "internal", "status", "tracks", "promote-draft", "promote"} and not args.bundle_dir:
        parser.error("--bundle-dir required")
    if args.assets:
        validate_assets(args.assets)
    bundle = signed_bundle(args.bundle_dir) if args.bundle_dir else None
    if args.mode == "check":
        print("Google Play materials checked locally")
        return
    if not os.getenv("PLAY_TOKEN"):
        parser.error("Expected a short-lived access token in PLAY_TOKEN")
    if args.mode == "safety":
        from data_safety import submit

        submit(api, args.safety_sha256)
    elif args.mode in {"tracks", "promote-draft", "promote"}:
        from tracks import inspect_or_promote

        inspect_or_promote(api, bundle, args.target_track, args.source_version, draft=args.mode == "promote-draft")
    elif args.mode == "status":
        from catalog import inspect_catalog
        from status import inspect_store

        store_ok = inspect_store(api, texts, args.assets, bundle)
        catalog_ok = inspect_catalog(api, texts)
        if not (store_ok and catalog_ok):
            print("::warning::Stan Google Play różni się od wybranej kompilacji lub konfiguracji Pro.")
    elif args.mode in {"catalog", "prices"}:
        configure(api, texts, prices_only=args.mode == "prices")
    else:
        publish(api, args.mode, texts, args.assets, bundle, allow_review=args.allow_review)


if __name__ == "__main__":
    main()
