#!/usr/bin/env python3
"""Strona aplikacji w App Store i strona WWW: kontrola tekstów, eksport i budowanie.

    python3 tools/store.py check     limity App Store, myślniki, komplet plików w każdym języku
    python3 tools/store.py export    układ katalogów fastlane (AppStore/fastlane) do wysyłki `fastlane deliver`
    python3 tools/store.py site      statyczna strona WWW z opisem, polityką prywatności i pomocą (AppStore/site)

Źródłem są pliki AppStore/listing/<język>/ (wzorzec: pl) i AppStore/config.json. Grafiki powstają osobno:
node AppStore/screenshots/compose.js.
"""
import html
import json
import os
import re
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISTING = os.path.join(ROOT, "AppStore", "listing")
CONFIG = os.path.join(ROOT, "AppStore", "config.json")
SHOTS = os.path.join(ROOT, "AppStore", "screenshots", "out")
SITE = os.path.join(ROOT, "AppStore", "site")
SITE_SOURCE = os.path.join(ROOT, "AppStore", "site-src")
FASTLANE = os.path.join(ROOT, "AppStore", "fastlane")

# Kolejność jak w aplikacji; nazwy własne języków do wyboru języka na stronie.
LANGUAGES = {
    "pl": "Polski", "en": "English", "uk": "Українська", "cs": "Čeština", "sk": "Slovenčina", "de": "Deutsch",
    "fr": "Français", "es": "Español", "it": "Italiano", "pt": "Português", "nl": "Nederlands", "sv": "Svenska",
    "da": "Dansk", "fi": "Suomi", "el": "Ελληνικά", "hu": "Magyar", "ro": "Română", "bg": "Български",
    "hr": "Hrvatski", "sl": "Slovenščina", "lt": "Lietuvių", "lv": "Latviešu", "et": "Eesti",
}

# Języki strony produktu w App Store Connect. Bułgarskiego, litewskiego, łotewskiego i estońskiego tam nie ma —
# te teksty trafiają tylko na stronę WWW, a sklep pokazuje w tych krajach wersję angielską.
STORE_LOCALES = {
    "pl": ["pl"], "en": ["en-GB", "en-US"], "uk": ["uk"], "cs": ["cs"], "sk": ["sk"], "de": ["de-DE"],
    "fr": ["fr-FR"], "es": ["es-ES"], "it": ["it"], "pt": ["pt-PT"], "nl": ["nl-NL"], "sv": ["sv"], "da": ["da"],
    "fi": ["fi"], "el": ["el"], "hu": ["hu"], "ro": ["ro"], "hr": ["hr"], "sl": ["sl-SI"],
}
AMERICAN = {"colour": "color", "Colour": "Color"}

LIMITS = {"name.txt": 30, "subtitle.txt": 30, "promo.txt": 170, "keywords.txt": 100, "description.txt": 4000,
          "whats_new.txt": 4000}
FASTLANE_NAMES = {"name.txt": "name.txt", "subtitle.txt": "subtitle.txt", "promo.txt": "promotional_text.txt",
                  "keywords.txt": "keywords.txt", "description.txt": "description.txt",
                  "whats_new.txt": "release_notes.txt"}
APP_NAME = "Multi Parcels"
# Nazw przewoźników nie wolno używać w nazwie, podtytule, słowach kluczowych ani tekście promocyjnym.
BRANDS = ["inpost", "dpd", "dhl", "gls", "orlen", "pocztex", "allegro", "ups", "fedex", "poczta polska"]
CARRIERS_IN_DESCRIPTION = ["InPost", "DPD", "DHL", "GLS", "ORLEN Paczka", "Pocztex", "Allegro", "UPS", "FedEx"]
LONG_DASHES = "—–‒―−"
SLIDES = 6


def read(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def text_file(lang, name):
    return read(os.path.join(LISTING, lang, name)).strip("\n")


def json_file(lang, name):
    return json.loads(read(os.path.join(LISTING, lang, name)))


def config():
    return json.loads(read(CONFIG))


def languages():
    return [lang for lang in LANGUAGES if os.path.isdir(os.path.join(LISTING, lang))]


def strings_in(value):
    """Wszystkie teksty z zagnieżdżonej struktury JSON."""
    if isinstance(value, str):
        yield value
    elif isinstance(value, list):
        for item in value:
            yield from strings_in(item)
    elif isinstance(value, dict):
        for item in value.values():
            yield from strings_in(item)


def shape(value):
    """Kształt struktury JSON bez tekstów — do porównania tłumaczenia ze wzorcem."""
    if isinstance(value, dict):
        return {key: shape(item) for key, item in sorted(value.items())}
    if isinstance(value, list):
        return [shape(item) for item in value]
    return "text"


# ---------- kontrola ----------

def check_language(lang, master):
    problems = []
    folder = os.path.join(LISTING, lang)
    texts = []
    for name, limit in LIMITS.items():
        path = os.path.join(folder, name)
        if not os.path.exists(path):
            problems.append(f"brak pliku {name}")
            continue
        text = text_file(lang, name)
        texts.append((name, text))
        if not text.strip():
            problems.append(f"{name}: pusty")
        if len(text) > limit:
            problems.append(f"{name}: {len(text)} znaków, limit {limit}")
        if text != text.strip() or "\t" in text or "  " in text:
            problems.append(f"{name}: zbędne odstępy")
        if name in ("name.txt", "subtitle.txt", "promo.txt", "keywords.txt") and "\n" in text:
            problems.append(f"{name}: ma być w jednym wierszu")
    for name in ("captions.json", "site.json"):
        path = os.path.join(folder, name)
        if not os.path.exists(path):
            problems.append(f"brak pliku {name}")
            continue
        try:
            data = json_file(lang, name)
        except ValueError as error:
            problems.append(f"{name}: błąd JSON ({error})")
            continue
        if shape(data) != shape(master[name]):
            problems.append(f"{name}: inna struktura niż we wzorcu (pl)")
        for text in strings_in(data):
            texts.append((name, text))
            if not text.strip():
                problems.append(f"{name}: pusty tekst")
    for name, text in texts:
        for dash in LONG_DASHES:
            if dash in text:
                problems.append(f"{name}: długi myślnik (U+{ord(dash):04X}) — ma być zwykły łącznik „-”")
        if re.search(r"\b(TODO|FIXME|XXX)\b", text):
            problems.append(f"{name}: niedokończony tekst")
    found = dict(texts[: len(LIMITS)])
    if found.get("name.txt", APP_NAME) != APP_NAME:
        problems.append(f"name.txt: nazwa aplikacji to „{APP_NAME}”")
    for name in ("name.txt", "subtitle.txt", "promo.txt", "keywords.txt"):
        lowered = found.get(name, "").lower()
        for brand in BRANDS:
            if re.search(r"(?<![\w])" + re.escape(brand) + r"(?![\w])", lowered):
                problems.append(f"{name}: nazwa przewoźnika „{brand}” — dozwolona tylko w opisie")
    keywords = found.get("keywords.txt", "")
    if keywords:
        parts = keywords.split(",")
        if any(part != part.strip() or not part for part in parts):
            problems.append("keywords.txt: słowa rozdziela sam przecinek, bez spacji")
        if len(set(part.lower() for part in parts)) != len(parts):
            problems.append("keywords.txt: powtórzone słowo")
    description = found.get("description.txt", "")
    for carrier in CARRIERS_IN_DESCRIPTION:
        if description and carrier not in description:
            problems.append(f"description.txt: brak przewoźnika {carrier}")
    if description and len(description.split("\n\n")) != len(master["description.txt"].split("\n\n")):
        problems.append("description.txt: inna liczba akapitów niż we wzorcu (pl)")
    if description and description.count("\n- ") != master["description.txt"].count("\n- "):
        problems.append("description.txt: inna liczba punktów niż we wzorcu (pl)")
    notes = found.get("whats_new.txt", "")
    if notes and len(notes.split("\n")) != len(master["whats_new.txt"].split("\n")):
        problems.append("whats_new.txt: inna liczba punktów niż we wzorcu (pl)")
    if lang != "pl":
        for name in ("subtitle.txt", "promo.txt", "description.txt"):
            if found.get(name) and found[name] == master.get(name):
                problems.append(f"{name}: tekst identyczny z polskim")
    return problems


def master_texts():
    master = {name: text_file("pl", name) for name in LIMITS}
    master["captions.json"] = json_file("pl", "captions.json")
    master["site.json"] = json_file("pl", "site.json")
    return master


def command_check(arguments):
    master = master_texts()
    wanted = arguments or languages()
    failed = 0
    for lang in wanted:
        problems = check_language(lang, master)
        failed += len(problems)
        for problem in problems:
            print(f"{lang}: {problem}")
    missing = [lang for lang in LANGUAGES if lang not in languages()]
    settings = config()
    for key in ("contact_email", "site_url"):
        if not settings.get(key):
            print(f"uwaga: AppStore/config.json — puste pole {key} (potrzebne przed publikacją)")
    if missing and not arguments:
        print("uwaga: brak tekstów w językach: " + ", ".join(missing))
    print(f"store check: języki {len(wanted)}, problemy {failed}")
    return 1 if failed else 0


# ---------- eksport dla fastlane ----------

def command_export(_arguments):
    settings = config()
    if os.path.isdir(FASTLANE):
        shutil.rmtree(FASTLANE)
    count = 0
    for lang, locales in STORE_LOCALES.items():
        if lang not in languages():
            continue
        for locale in locales:
            target = os.path.join(FASTLANE, "metadata", locale)
            os.makedirs(target, exist_ok=True)
            for source, name in FASTLANE_NAMES.items():
                text = text_file(lang, source)
                if locale == "en-US":
                    for british, american in AMERICAN.items():
                        text = text.replace(british, american)
                with open(os.path.join(target, name), "w", encoding="utf-8") as handle:
                    handle.write(text + "\n")
            site = settings.get("site_url", "").rstrip("/")
            if site:
                for name, page in (("privacy_url.txt", "privacy.html"), ("support_url.txt", "support.html"),
                                   ("marketing_url.txt", "")):
                    with open(os.path.join(target, name), "w", encoding="utf-8") as handle:
                        handle.write(f"{site}/{lang}/{page}\n")
            shots = os.path.join(SHOTS, lang)
            if os.path.isdir(shots):
                folder = os.path.join(FASTLANE, "screenshots", locale)
                os.makedirs(folder, exist_ok=True)
                for name in sorted(os.listdir(shots)):
                    shutil.copy(os.path.join(shots, name), os.path.join(folder, name))
            count += 1
    print(f"store export: {count} wersji językowych w AppStore/fastlane")
    return 0


# ---------- strona WWW ----------

def esc(text):
    return html.escape(text, quote=True)


def description_html(text):
    """Opis ze sklepu jako HTML: akapity, nagłówki WERSALIKAMI i listy z łącznikiem."""
    parts = []
    for block in text.split("\n\n"):
        lines = block.split("\n")
        if len(lines[0]) < 40 and lines[0] == lines[0].upper() and any(ch.isalpha() for ch in lines[0]):
            parts.append(f"<h2>{esc(lines[0].capitalize())}</h2>")
            lines = lines[1:]
        items = [line[2:] for line in lines if line.startswith("- ")]
        plain = [line for line in lines if not line.startswith("- ")]
        for line in plain:
            parts.append(f"<p>{esc(line)}</p>")
        if items:
            parts.append("<ul>" + "".join(f"<li>{esc(item)}</li>" for item in items) + "</ul>")
    return "\n".join(parts)


def layout(lang, title, body, site, settings, depth="../"):
    labels = site["labels"]
    picker = "".join(
        f'<a href="{depth}{code}/"{" class=on" if code == lang else ""} lang="{code}">{esc(name)}</a>'
        for code, name in LANGUAGES.items() if code in languages())
    return f"""<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<meta name="description" content="{esc(site['tagline'])}">
<link rel="icon" href="{depth}assets/icon.png">
<link rel="stylesheet" href="{depth}assets/style.css">
</head>
<body>
<header class="top"><a class="brand" href="./"><img src="{depth}assets/icon.png" alt="" width="36" height="36">{APP_NAME}</a>
<nav><a href="privacy.html">{esc(labels['privacy'])}</a><a href="support.html">{esc(labels['support'])}</a></nav></header>
<main>
{body}
</main>
<footer>
<p>{esc(labels['independent'])}</p>
<details><summary>{esc(labels['languages'])}</summary><div class="langs">{picker}</div></details>
<p class="small">{APP_NAME} · <a href="./">{esc(labels['home'])}</a> · <a href="privacy.html">{esc(labels['privacy'])}</a> · <a href="support.html">{esc(labels['support'])}</a></p>
</footer>
</body>
</html>
"""


def contact(settings):
    return settings.get("contact_email") or "support@example.com"


def build_language(lang, settings, shots_from):
    site = json_file(lang, "site.json")
    captions = json_file(lang, "captions.json")["slides"]
    labels = site["labels"]
    store = settings.get("app_store_url")
    button = (f'<a class="store" href="{esc(store)}">{esc(labels["store"])}</a>' if store
              else f'<span class="store soon">{esc(labels["soon"])}</span>')
    shots = "".join(
        f'<figure><img src="../assets/shots/{shots_from}/{index + 1}.webp" alt="{esc(caption["title"])}" '
        f'width="330" height="717" loading="lazy"></figure>' for index, caption in enumerate(captions))
    home = f"""<section class="hero">
<img class="icon" src="../assets/icon.png" alt="" width="112" height="112">
<h1>{APP_NAME}</h1>
<p class="tagline">{esc(site['tagline'])}</p>
{button}
<p class="small">{esc(labels['requires'])}</p>
</section>
<section class="shots">{shots}</section>
<section class="text">
{description_html(text_file(lang, 'description.txt'))}
</section>"""
    privacy = f"<section class=\"text\"><h1>{esc(labels['privacy'])}</h1>\n<p class=\"small\">{esc(labels['updated'])}: {esc(settings.get('privacy_updated', ''))}</p>\n"
    for part in site["privacy"]:
        privacy += f"<h2>{esc(part['h'])}</h2>\n" + "".join(f"<p>{esc(paragraph)}</p>\n" for paragraph in part["p"])
    mail = contact(settings)
    privacy += f"<h2>{esc(labels['contact'])}</h2>\n<p><a href=\"mailto:{esc(mail)}\">{esc(mail)}</a></p>\n</section>"
    support = f"<section class=\"text\"><h1>{esc(labels['support'])}</h1>\n<p>{esc(site['support']['intro'])}</p>\n"
    for item in site["support"]["faq"]:
        support += f"<h2>{esc(item['q'])}</h2>\n<p>{esc(item['a'])}</p>\n"
    support += f"<h2>{esc(labels['contact'])}</h2>\n<p>{esc(site['support']['write'])}: <a href=\"mailto:{esc(mail)}\">{esc(mail)}</a></p>\n</section>"
    folder = os.path.join(SITE, lang)
    os.makedirs(folder, exist_ok=True)
    pages = {"index.html": (f"{APP_NAME} - {site['tagline']}", home),
             "privacy.html": (f"{labels['privacy']} - {APP_NAME}", privacy),
             "support.html": (f"{labels['support']} - {APP_NAME}", support)}
    for name, (title, body) in pages.items():
        with open(os.path.join(folder, name), "w", encoding="utf-8") as handle:
            handle.write(layout(lang, title, body, site, settings))


def build_shots(lang):
    """Pomniejszone grafiki dla strony WWW; zwraca False, gdy języka nie ma jeszcze w AppStore/screenshots/out."""
    source = os.path.join(SHOTS, lang)
    if not os.path.isdir(source):
        return False
    from PIL import Image
    target = os.path.join(SITE, "assets", "shots", lang)
    os.makedirs(target, exist_ok=True)
    for index, name in enumerate(sorted(os.listdir(source))[:SLIDES]):
        image = Image.open(os.path.join(source, name)).convert("RGB").resize((660, 1434), Image.LANCZOS)
        image.save(os.path.join(target, f"{index + 1}.webp"), "WEBP", quality=80, method=6)
    return True


def command_site(_arguments):
    settings = config()
    built = languages()
    for name in os.listdir(SITE) if os.path.isdir(SITE) else []:
        path = os.path.join(SITE, name)
        if os.path.isdir(path) and (name in LANGUAGES):
            shutil.rmtree(path)
    assets = os.path.join(SITE, "assets")
    os.makedirs(assets, exist_ok=True)
    shutil.copy(os.path.join(SITE_SOURCE, "style.css"), os.path.join(assets, "style.css"))
    from PIL import Image
    icon = Image.open(os.path.join(ROOT, "App", "Resources", "Assets.xcassets", "AppIcon.appiconset", "icon-1024.png"))
    icon.convert("RGB").resize((256, 256), Image.LANCZOS).save(os.path.join(assets, "icon.png"), optimize=True)
    with_shots = {lang for lang in built if build_shots(lang) or os.path.isdir(os.path.join(assets, "shots", lang))}
    for lang in built:
        fallback = lang if lang in with_shots else ("en" if "en" in with_shots else "pl")
        build_language(lang, settings, fallback)
    choices = json.dumps(built)
    links = "".join(f'<a href="{code}/" lang="{code}">{esc(LANGUAGES[code])}</a>' for code in built)
    with open(os.path.join(SITE, "index.html"), "w", encoding="utf-8") as handle:
        handle.write(f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{APP_NAME}</title>
<link rel="icon" href="assets/icon.png">
<link rel="stylesheet" href="assets/style.css">
<script>
(function () {{
  var have = {choices};
  var wanted = (navigator.languages || [navigator.language || "en"]).map(function (code) {{ return code.toLowerCase().split("-")[0]; }});
  for (var i = 0; i < wanted.length; i++) {{
    if (have.indexOf(wanted[i]) >= 0) {{ location.replace(wanted[i] + "/"); return; }}
  }}
  location.replace("en/");
}})();
</script>
</head>
<body>
<main><section class="hero"><img class="icon" src="assets/icon.png" alt="" width="112" height="112"><h1>{APP_NAME}</h1>
<div class="langs">{links}</div></section></main>
</body>
</html>
""")
    missing = [lang for lang in built if lang not in with_shots]
    if missing:
        print("uwaga: brak grafik (użyto zastępczych) dla: " + ", ".join(missing))
    if not settings.get("contact_email"):
        print("uwaga: brak contact_email w AppStore/config.json — na stronie jest adres zastępczy support@example.com")
    print(f"store site: {len(built)} języków w AppStore/site")
    return 0


def main():
    commands = {"check": command_check, "export": command_export, "site": command_site}
    if len(sys.argv) < 2 or sys.argv[1] not in commands:
        print(__doc__)
        return 2
    return commands[sys.argv[1]](sys.argv[2:])


if __name__ == "__main__":
    sys.exit(main())
