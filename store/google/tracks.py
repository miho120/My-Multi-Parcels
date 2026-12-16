"""Inspect Play tracks or promote an active internal AAB without uploading anything."""

import json
import re
from hashlib import sha256
from urllib.parse import quote

from play import BASE, LIMITS, LOCALES


def release_notes(version):
    if not version or not re.fullmatch(r"[0-9]+(?:\.[0-9]+)+", version):
        raise ValueError("Invalid Android versionName")
    directory = BASE.parents[1] / "shared" / "Releases"
    separate = directory / f"{version}-android.json"
    source = separate if separate.is_file() else directory / f"{version}.json"
    entry = json.loads(source.read_text(encoding="utf-8"))
    if entry["version"] != version or "android" not in entry["platforms"]:
        raise ValueError("The release notes do not cover the selected Android version")
    notes = []
    for locale in LOCALES:
        items = entry["notes"][locale.split("-")[0]]
        if not isinstance(items, list) or not items or not all(isinstance(s, str) and s.strip() for s in items):
            raise ValueError(f"{locale}: missing Android release notes")
        text = "\n".join("• " + s.strip() for s in items)
        if len(text.encode("utf-16-le")) // 2 > LIMITS["releaseNotes"]:
            raise ValueError(f"{locale}: release notes exceed the Play limit")
        notes.append({"language": locale, "text": text})
    return notes


def check_target(name):
    # Play uses a colon for form-factor tracks. No path separators, escapes or aliases.
    if (not name or name.strip() != name or not re.fullmatch(r"[\w][\w .-]{0,99}", name)
            or re.search(r"production|internal", name, re.I)
            or re.match(r"(?:wear|wearos|automotive|tv|android_tv|google_play_games_pc|android_xr)[_. -]", name, re.I)
            or name.casefold() in {"alpha", "beta"} and name not in {"alpha", "beta"}):
        raise ValueError("Only an exact existing phone test track is allowed")


def read_tracks(call, edit, digest):
    tracks = {}
    for row in call("GET", edit + "/tracks").get("tracks", []):
        name = row["track"]
        if name in tracks:
            raise ValueError("Duplicate track ID")
        tracks[name] = row.get("releases", [])
        # Do not log full API objects, release names, contact details or tester configuration.
        label = name if re.fullmatch(r"[\w .:-]{1,100}", name) else "(ukryty identyfikator)"
        summary = []
        for release in tracks[name]:
            status = release.get("status")
            if status not in {"completed", "draft", "inProgress", "halted"}:
                raise ValueError("Unknown Play release status")
            versions = ", ".join(str(int(v)) for v in release.get("versionCodes", []))
            summary.append(f"{status} {versions}".strip())
        print(f"Ścieżka {label} — {', '.join(summary) or 'brak wydań'}")

    bundles = call("GET", edit + "/bundles").get("bundles", [])
    matches = [str(int(b["versionCode"])) for b in bundles if b.get("sha256", "").lower() == digest]
    live = [r for r in tracks.get("internal", []) if r["status"] == "completed"]
    if len(matches) != 1 or len(live) != 1 or live[0].get("versionCodes") != matches:
        raise ValueError("Selected signed AAB is not the sole active internal build")
    print(f"Potwierdzono SHA-256 aktywnego pakietu {matches[0]} na internal.")
    return tracks, matches[0]


def release_states(releases):
    return sorted((r["status"], sorted(r.get("versionCodes", []))) for r in releases)


def inspect_or_promote(call, bundle, target=None, version=None, *, draft=False):
    if target is not None:
        check_target(target)
        notes = release_notes(version)
    digest = sha256(bundle.read_bytes()).hexdigest()
    edit = "edits/" + call("POST", "edits", {})["id"]
    committed = False
    try:
        tracks, code = read_tracks(call, edit, digest)
        if target is None:
            return
        if target not in tracks:
            raise ValueError("Target test track not found. Use tracks to see existing IDs.")
        pending = [(name, r) for name, releases in tracks.items() for r in releases if r["status"] != "completed"]
        if (draft and len(pending) == 1 and pending[0][0] == target and pending[0][1]["status"] == "draft"
                and pending[0][1].get("versionCodes") == [code]):
            print(f"Szkic wersji {code} już istnieje na ścieżce {target}.")
            return
        if pending:
            raise ValueError("Resolve pending drafts, halted or staged releases in Play Console first")
        current = tracks[target]
        if current:
            if not draft and (len(current) != 1 or len(current[0].get("versionCodes", [])) != 1
                              or current[0].get("countryTargeting")):
                raise ValueError("Cannot safely replace a targeted or multi-bundle test release")
            if any(not r.get("versionCodes") for r in current):
                raise ValueError("Cannot verify current test release")
            previous = max(int(v) for r in current for v in r["versionCodes"])
            if previous == int(code):
                print(f"Pakiet {code} jest już na ścieżce {target}.")
                return
            if previous > int(code):
                raise ValueError("Refusing to roll back a test release")
        release = {"name": f"Multi Parcels {version} ({code})", "status": "draft" if draft else "completed",
                   "versionCodes": [code], "releaseNotes": notes}
        # A draft leaves the current test release live. Never retry by changing review policy.
        planned = current + [release] if draft else [release]
        options = {"changesInReviewBehavior": "ERROR_IF_IN_REVIEW"}
        if draft:
            options["changesNotSentForReview"] = "true"
        call("PUT", edit + "/tracks/" + quote(target, safe=""), {"track": target, "releases": planned})
        call("POST", edit + ":validate", {})
        call("POST", edit + ":commit", {}, query=options)
        committed = True
    finally:
        if not committed:
            call("DELETE", edit)

    # A fresh edit reads committed state, independently of the staging response.
    check = "edits/" + call("POST", "edits", {})["id"]
    try:
        saved, internal = read_tracks(call, check, digest)
        result = saved.get(target, [])
        if internal != code or release_states(result) != release_states(planned):
            raise ValueError("Edit committed. Verify the test track in Play Console before retrying.")
        kind = "szkicu wersji" if draft else "wersji"
        print(f"Google Play potwierdziło zapis {kind} {code} na ścieżce {target}.")
    finally:
        call("DELETE", check)
