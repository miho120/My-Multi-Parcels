"""Compare Google Play with the supplied release in a disposable, uncommitted edit."""

from hashlib import sha256

from play import CONTACT, DEFAULT_LANGUAGE, GALLERIES, SCREENS, SCREENSHOT_LOCALES


def _codes(codes):
    return ", ".join(map(str, sorted(codes))) or "brak"


def inspect_store(call, texts, assets, bundle):
    digest = sha256(bundle.read_bytes()).hexdigest()
    edit = "edits/" + call("POST", "edits", {})["id"]

    def read(path):
        return call("GET", f"{edit}/{path}", optional=True) or {}

    def matches(path, files):
        images = read(path).get("images", [])
        return [i.get("sha256", "").lower() for i in images] == [sha256(f.read_bytes()).hexdigest() for f in files]

    try:
        details = read("details")
        contact = all(details.get(k) == v for k, v in CONTACT.items())
        language = details.get("defaultLanguage") == DEFAULT_LANGUAGE
        remote = {row["language"]: row for row in read("listings").get("listings", [])}
        fields = ("title", "shortDescription", "fullDescription")
        matching = sum(all(remote.get(lang, {}).get(k) == text[k] for k in fields)
                       for lang, text in texts.items())
        print(f"Kontakt {'zgodny' if contact else 'do sprawdzenia'}. "
              f"Język domyślny {'zgodny' if language else 'do sprawdzenia'}. "
              f"Zgodne opisy {matching}/{len(texts)}.")

        graphics = galleries = 0
        for lang in SCREENSHOT_LOCALES:
            for kind in ("icon", "featureGraphic"):
                graphics += matches(f"listings/{lang}/{kind}", [assets / f"{kind}.png"])
            for device, kind in GALLERIES.items():
                files = [assets / lang / device / f"{s}.png" for s in SCREENS]
                galleries += matches(f"listings/{lang}/{kind}", files)
        total_graphics = 2 * len(SCREENSHOT_LOCALES)
        total_galleries = len(GALLERIES) * len(SCREENSHOT_LOCALES)
        print(f"Zgodne ikony i grafiki {graphics}/{total_graphics}. "
              f"Zgodne galerie z zachowaniem kolejności {galleries}/{total_galleries} "
              f"(po {len(SCREENS)} zrzuty).")

        releases = read("tracks/internal").get("releases", [])
        active = {int(v) for r in releases if r.get("status") == "completed" for v in r.get("versionCodes", [])}
        drafts = {int(v) for r in releases if r.get("status") == "draft" for v in r.get("versionCodes", [])}
        bundles = read("bundles").get("bundles", [])
        found = {int(b["versionCode"]) for b in bundles if b.get("sha256", "").lower() == digest}
        tracked = found & (active | drafts)
        print(f"Testy wewnętrzne. Wersje aktywne {_codes(active)}. Szkice {_codes(drafts)}. "
              f"Wersje zgodne z SHA-256 pakietu AAB na tej ścieżce {_codes(tracked)}.")
        return (contact and language and matching == len(texts) and graphics == total_graphics
                and galleries == total_galleries and bool(tracked))
    finally:
        call("DELETE", edit)
