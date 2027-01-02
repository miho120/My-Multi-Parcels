#!/usr/bin/env python3
"""Strona aplikacji w App Store i strona WWW: kontrola tekstów, eksport i budowanie.

    python3 tools/store.py check     limity App Store, myślniki, komplet plików w każdym języku
    python3 tools/store.py export    układ katalogów fastlane (store/apple/fastlane) do wysyłki `fastlane deliver`
    python3 tools/store.py site      statyczna strona WWW z opisem, polityką prywatności i pomocą (store/website)

Źródłem są pliki store/apple/listing/<język>/ (wzorzec: pl) i store/apple/config.json. Grafiki powstają osobno:
node store/apple/screenshots/compose.js.
"""
import hashlib
import html
import json
import os
import re
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STORE = os.path.join(ROOT, "store")
APPLE = os.path.join(STORE, "apple")
LISTING = os.path.join(APPLE, "listing")
CONFIG = os.path.join(APPLE, "config.json")
SHOTS = os.path.join(APPLE, "screenshots", "out")
SITE = os.path.join(STORE, "website")
SITE_SOURCE = os.path.join(STORE, "website-src")
FASTLANE = os.path.join(APPLE, "fastlane")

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
EULA = "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
# Nazwa w sklepie: marka i - po dwukropku - krótka fraza, po której ludzie szukają (razem najwyżej 30 znaków).
NAME_SEPARATOR = ": "
# Teksty strony WWW dla wyszukiwarek: tytuł karty, opis pod wynikiem, nagłówek strony.
SEO_LIMITS = {"title": 60, "description": 155, "heading": 70}
KEYWORDS_MINIMUM = 80
# Nazw przewoźników nie wolno używać w nazwie, podtytule, słowach kluczowych ani tekście promocyjnym.
BRANDS = ["inpost", "dpd", "dhl", "gls", "orlen", "pocztex", "allegro", "ups", "fedex", "poczta polska"]
CARRIERS_IN_DESCRIPTION = ["InPost", "DPD", "DHL", "GLS", "ORLEN Paczka", "Pocztex", "Allegro", "UPS", "FedEx"]
LONG_DASHES = "—–‒―−"
SLIDES = 7
DOWNLOAD_SHOTS = (1, 2, 4, 5)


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


def words_of(text):
    """Słowa tekstu małymi literami — do porównania słów kluczowych z nazwą i podtytułem."""
    return [word for word in re.split(r"[^\w]+", text.lower()) if word]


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
    name = found.get("name.txt", APP_NAME)
    if name != APP_NAME and not (name.startswith(APP_NAME + NAME_SEPARATOR) and len(name) > len(APP_NAME + NAME_SEPARATOR)):
        problems.append(f"name.txt: ma być „{APP_NAME}” albo „{APP_NAME}{NAME_SEPARATOR}<fraza>”")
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
        if keywords != keywords.lower():
            problems.append("keywords.txt: małymi literami")
        # Sklep i tak szuka po nazwie i podtytule — powtórzenie ich słów marnuje miejsce.
        visible = set(words_of(found.get("name.txt", "")) + words_of(found.get("subtitle.txt", "")))
        for word in words_of(keywords):
            if word in visible:
                problems.append(f"keywords.txt: „{word}” jest już w nazwie albo podtytule")
        if len(keywords) < KEYWORDS_MINIMUM:
            problems.append(f"keywords.txt: wykorzystane {len(keywords)} ze 100 znaków (co najmniej {KEYWORDS_MINIMUM})")
    description = found.get("description.txt", "")
    if EULA not in description or "14" not in description or "Pro" not in description:
        problems.append("description.txt: wymagany opis Pro, okres próbny i link do umowy Apple")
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
    seo = {}
    try:
        seo = json_file(lang, "site.json").get("seo", {})
    except (OSError, ValueError):
        pass
    for key, limit in SEO_LIMITS.items():
        if isinstance(seo.get(key), str) and len(seo[key]) > limit:
            problems.append(f"site.json: seo.{key} ma {len(seo[key])} znaków, limit {limit}")
    if isinstance(seo.get("title"), str) and APP_NAME not in seo["title"]:
        problems.append(f"site.json: seo.title ma zawierać nazwę „{APP_NAME}”")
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
    if not settings.get("contact_email") or not settings.get("site_url"):
        print("store/apple/config.json — potrzebny kontakt oraz adres strony")
        failed += 1
    if not isinstance(settings.get("google_play_public"), bool):
        print("store/apple/config.json — google_play_public ma być true albo false")
        failed += 1
    if not settings.get("google_play_package"):
        print("store/apple/config.json — potrzebny google_play_package")
        failed += 1
    if missing and not arguments:
        print("uwaga: brak tekstów w językach: " + ", ".join(missing))
    print(f"store check: języki {len(wanted)}, problemy {failed}")
    return 1 if failed else 0


# ---------- eksport dla fastlane ----------

def slide_files(folder):
    """Plansze jednego formatu (NN-nazwa.png) w kolejności; podkatalogi innych formatów są pomijane."""
    if not os.path.isdir(folder):
        return []
    return sorted(name for name in os.listdir(folder) if re.fullmatch(r"\d\d-.+\.png", name))


def export_gallery(lang, locale, source, section, prefix=""):
    names = slide_files(os.path.join(SHOTS, lang, source))
    if not names:
        return
    folder = os.path.join(FASTLANE, section, locale)
    os.makedirs(folder, exist_ok=True)
    for name in names:
        shutil.copy(os.path.join(SHOTS, lang, source, name), os.path.join(folder, prefix + name))


def command_export(arguments):
    if arguments not in ([], ["--duo-only"]):
        raise ValueError("Użycie: python3 tools/store.py export [--duo-only]")
    duo_only = "--duo-only" in arguments
    settings = config()
    if os.path.isdir(FASTLANE):
        shutil.rmtree(FASTLANE)
    count = 0
    for lang, locales in STORE_LOCALES.items():
        if lang not in languages():
            continue
        for locale in locales:
            # Nazwy plansz Duo i zwykłego iPhone'a są takie same, katalogi muszą być rozłączne.
            export_gallery(lang, locale, "duo", "screenshots-duo")
            count += 1
            if duo_only:
                continue
            target = os.path.join(FASTLANE, "metadata", locale)
            os.makedirs(target, exist_ok=True)
            for source, name in FASTLANE_NAMES.items():
                text = text_file(lang, source)
                if locale == "en-US":
                    for british, american in AMERICAN.items():
                        text = text.replace(british, american)
                with open(os.path.join(target, name), "w", encoding="utf-8") as handle:
                    handle.write(text + "\n")
            root = base_url(settings)
            pages = {"privacy": "privacy.html", "support": "support.html", "marketing": ""}
            for kind, page in pages.items():
                if page and not os.path.isfile(os.path.join(SITE, lang, page)):
                    raise ValueError(f"Brak {lang}/{page} - uruchom python3 tools/store.py site")
                with open(os.path.join(target, kind + "_url.txt"), "w", encoding="utf-8") as handle:
                    handle.write(f"{root}/{lang}/{page}\n")
            export_gallery(lang, locale, "", "screenshots")
            export_gallery(lang, locale, "ipad", "screenshots", "ipad-")
    print(f"store export: {count} wersji językowych w store/apple/fastlane")
    return 0


# ---------- strona WWW ----------

PAGES = ("index.html", "privacy.html", "support.html")
OG_SIZE = (1200, 630)


def esc(text):
    return html.escape(text, quote=True)


# Store listings still say the app has no ads. The website must not repeat that claim.
WEBSITE_ADS_CLAIMS = {
    "pl": [("Bez reklam i bez śledzenia.", "Bez śledzenia."), ("i bez reklam", "")],
    "en": [("No ads, no tracking.", "No tracking."), (", no ads", "")],
    "uk": [("Без реклами й без стеження.", "Без стеження."), (" й реклами", "")],
    "cs": [("Bez reklam a bez sledování.", "Bez sledování."), (" a bez reklam", "")],
    "sk": [("Bez reklám a bez sledovania.", "Bez sledovania."), (" a reklám", "")],
    "de": [("Keine Werbung, kein Tracking.", "Kein Tracking."), (", keine Werbung", "")],
    "fr": [("Sans publicité ni pistage.", "Sans pistage."), (" et sans pub", "")],
    "es": [("Sin anuncios y sin rastreo.", "Sin rastreo."), (" y sin anuncios", "")],
    "it": [("Niente pubblicità e nessun tracciamento di quello che fai.", "Nessun tracciamento di quello che fai."), (", niente pubblicità", "")],
    "pt": [("Sem publicidade e sem rastreio do que faz.", "Sem rastreio do que faz."), (" e sem publicidade", "")],
    "nl": [("Geen reclame en geen trackers.", "Geen trackers."), (", geen reclame", "")],
    "sv": [("Ingen reklam och ingen som spårar dig.", "Ingen som spårar dig."), (", ingen reklam", "")],
    "da": [("Ingen reklamer og ingen sporing af dig.", "Ingen sporing af dig."), (", ingen reklamer", "")],
    "fi": [("Ei mainoksia, eikä sinua seurata.", "Sinua ei seurata."), (", ei mainoksia", "")],
    "el": [("Χωρίς διαφημίσεις και χωρίς ιχνηλάτηση.", "Χωρίς ιχνηλάτηση."), (", χωρίς διαφημίσεις", "")],
    "hu": [("Nincs benne reklám, és nem követi Önt.", "Nem követi Önt."), (" és reklámok nélkül", " nélkül")],
    "ro": [("Fără reclame și fără urmărirea activității dvs.", "Fără urmărirea activității dvs."), (", fără reclame", "")],
    "bg": [("Без реклами и без проследяване на действията ви.", "Без проследяване на действията ви."), (" и без реклами", "")],
    "hr": [("Bez oglasa i bez praćenja korisnika.", "Bez praćenja korisnika."), (" i bez oglasa", "")],
    "sl": [("Brez oglasov in brez sledenja uporabnikom.", "Brez sledenja uporabnikom."), (" in brez oglasov", "")],
    "lt": [("Be reklamų ir be naudotojų sekimo.", "Be naudotojų sekimo."), (" ir be reklamų", "")],
    "lv": [("Bez reklāmām un bez lietotāju izsekošanas.", "Bez lietotāju izsekošanas."), (" un bez reklāmām", "")],
    "et": [("Reklaame ei ole ja sind ei jälgita.", "Sind ei jälgita."), (" ja reklaamideta", "")],
}


def website_text(lang, text):
    """Tekst na stronę WWW bez obietnicy, że w aplikacji nigdy nie będzie reklam."""
    for old, new in WEBSITE_ADS_CLAIMS.get(lang, ()):
        text = text.replace(old, new)
    return text.replace("  ", " ").replace(" .", ".")


def description_html(text, lang=""):
    """Opis ze sklepu jako HTML: akapity, nagłówki WERSALIKAMI i listy z łącznikiem."""
    if lang:
        text = website_text(lang, text)
    parts = []
    for block in text.split("\n\n"):
        lines = block.split("\n")
        if len(lines[0]) < 40 and lines[0] == lines[0].upper() and any(ch.isalpha() for ch in lines[0]):
            parts.append(f'<h2 class="caps">{esc(lines[0])}</h2>')
            lines = lines[1:]
        items = [line[2:] for line in lines if line.startswith("- ")]
        plain = [line for line in lines if not line.startswith("- ")]
        for line in plain:
            value = f'<a href="{EULA}">Apple EULA</a>' if line == EULA else esc(line)
            parts.append(f"<p>{value}</p>")
        if items:
            parts.append("<ul>" + "".join(f"<li>{esc(item)}</li>" for item in items) + "</ul>")
    return "\n".join(parts)


def asset_href(depth, name):
    """Adres pliku z odciskiem treści, żeby CDN nie podawał starego CSS albo JS po wdrożeniu."""
    path = os.path.join(SITE, "assets", name)
    try:
        digest = hashlib.sha256(open(path, "rb").read()).hexdigest()[:12]
    except OSError:
        return f"{depth}assets/{name}"
    return f"{depth}assets/{name}?v={digest}"


def base_url(settings):
    return settings.get("site_url", "").rstrip("/")


def page_url(settings, lang, page):
    """Pełny adres strony albo None, gdy adres witryny nie jest jeszcze znany."""
    base = base_url(settings)
    if not base:
        return None
    if page == "download":
        return f"{base}/download/" if not lang else f"{base}/{lang}/download/"
    return f"{base}/{lang}/{'' if page == 'index.html' else page}"


def default_language(built):
    return "en" if "en" in built else built[0]


def json_ld(data):
    """Dane strukturalne dla wyszukiwarek. Znak „<” jest zamieniany, żeby tekst nie mógł zamknąć znacznika."""
    return '<script type="application/ld+json">' + json.dumps(data, ensure_ascii=False).replace("<", "\\u003c") + "</script>\n"


def head_links(lang, page, settings, built, shots_from):
    """Adres kanoniczny, wersje językowe i podgląd przy udostępnianiu — tylko gdy znany jest adres witryny."""
    base = base_url(settings)
    if not base:
        return ""
    canonical = page_url(settings, lang, page) if lang or page == "download" else page_url(settings, default_language(built), page)
    if page == "download" and not lang:
        canonical = page_url(settings, "", "download")
    lines = [f'<link rel="canonical" href="{esc(canonical)}">']
    for code in built:
        lines.append(f'<link rel="alternate" hreflang="{code}" href="{esc(page_url(settings, code, page))}">')
    default_href = page_url(settings, "" if page == "download" else default_language(built), page)
    lines.append(f'<link rel="alternate" hreflang="x-default" href="{esc(default_href)}">')
    lines.append(f'<meta property="og:url" content="{esc(canonical)}">')
    lines.append(f'<meta property="og:image" content="{base}/assets/og/{shots_from}.jpg">')
    lines.append(f'<meta property="og:image:width" content="{OG_SIZE[0]}">')
    lines.append(f'<meta property="og:image:height" content="{OG_SIZE[1]}">')
    lines.append(f'<meta name="twitter:image" content="{base}/assets/og/{shots_from}.jpg">')
    return "\n".join(lines) + "\n"


def play_url(settings, lang):
    package = settings.get("google_play_package") or "pl.homelabs.multiparcels"
    url = f"https://play.google.com/store/apps/details?id={package}"
    return f"{url}&hl={lang}" if lang else url


def apple_badge(href, label):
    return (
        f'<a class="badge apple" data-apple-link href="{esc(href)}">'
        '<svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path fill="currentColor" d="M16.7 12.6c0-2.3 1.9-3.4 2-3.5-1.1-1.6-2.8-1.8-3.4-1.8-1.4-.2-2.8.9-3.5.9s-1.8-.8-3-.8c-1.5 0-3 .9-3.8 2.3-1.6 2.8-.4 7 1.2 9.3.8 1.1 1.7 2.4 2.9 2.3 1.2 0 1.6-.7 3-.7s1.8.7 3 .7 2-.1 2.9-2.3c1.1-1.5 1.5-3 1.5-3.1-.1 0-2.8-1.1-2.8-4.3zM14.8 6.3c.6-.8 1.1-1.9.9-3-1 .1-2.1.7-2.8 1.5-.6.7-1.2 1.8-1 2.9 1.1.1 2.2-.5 2.9-1.4z"/></svg>'
        f'<span><span class="kicker">Download on the</span><span class="name">App Store</span></span>'
        f'<span class="visually-hidden">{esc(label)}</span></a>'
    )


def play_badge(href, label):
    return (
        f'<a class="badge play" data-play-link href="{esc(href)}">'
        '<svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path fill="#34A853" d="M3.6 20.5 13.2 12 3.6 3.5c-.4.3-.6.8-.6 1.4v14.2c0 .6.2 1.1.6 1.4z"/><path fill="#FBBC04" d="m16.3 15.1-3.1-3.1 3.1-3.1 3.6 2.1c.8.5.8 1.6 0 2.1l-3.6 2z"/><path fill="#EA4335" d="M13.2 12 3.6 3.5c.3-.2.7-.3 1.1-.1L16.3 8.9 13.2 12z"/><path fill="#4285F4" d="M13.2 12 16.3 15.1 4.7 20.6c-.4.2-.8.1-1.1-.1L13.2 12z"/></svg>'
        f'<span><span class="kicker">GET IT ON</span><span class="name">Google Play</span></span>'
        f'<span class="visually-hidden">{esc(label)}</span></a>'
    )


def official_apple_badge(href, label, lang, depth):
    """Oficjalna odznaka App Store. Apple zabrania własnych przeróbek i animowania odznaki."""
    src = f"{depth}assets/badges/{lang}/app-store-black.svg"
    return (
        f'<a class="store-badge apple" data-apple-link href="{esc(href)}">'
        f'<img src="{esc(src)}" alt="" width="120" height="40">'
        f'<span class="visually-hidden">{esc(label)}</span></a>'
    )


def official_play_badge(href, label, lang, depth):
    src = f"{depth}assets/badges/{lang}/google-play.png"
    return (
        f'<a class="store-badge play" data-play-link href="{esc(href)}">'
        f'<img src="{esc(src)}" alt="" width="155" height="60">'
        f'<span class="visually-hidden">{esc(label)}</span></a>'
    )


def store_buttons(lang, labels, settings):
    """Przyciski sklepów na stronie głównej. Google Play zależy od flagi google_play_public."""
    parts = []
    store = settings.get("app_store_url")
    parts.append(apple_badge(store, labels["store"]) if store
                 else f'<span class="store soon">{esc(labels["soon"])}</span>')
    if settings.get("google_play_public"):
        parts.append(play_badge(play_url(settings, lang), labels["play"]))
    else:
        parts.append(f'<span class="store soon">{esc(labels["play_soon"])}</span>')
    return '<div class="stores">' + "".join(parts) + "</div>"


def layout(lang, page, title, description, body, site, settings, built, shots_from, extra_head="", root=False,
           download=False, body_attrs=""):
    """Szkielet strony. `root` — strona główna witryny: leży katalog wyżej i wskazuje jako kanoniczną wersję językową."""
    labels = site["labels"]
    if download and root:
        depth, here, home = "../", f"../{lang}/", f"../{lang}/"
        picker_prefix = "../"
        picker_suffix = "/download/"
    elif download:
        depth, here, home = "../../", "../", "../"
        picker_prefix = "../../"
        picker_suffix = "/download/"
    elif root:
        depth, here, home = "", f"{lang}/", "./"
        picker_prefix, picker_suffix = "", "/"
    else:
        depth, here, home = "../", "", "./"
        picker_prefix, picker_suffix = "../", "/"
    picker = "".join(
        f'<a href="{picker_prefix}{code}{picker_suffix}"{" class=on" if code == lang else ""} lang="{code}" hreflang="{code}">{esc(name)}</a>'
        for code, name in LANGUAGES.items() if code in built)
    banner = (f'<meta name="apple-itunes-app" content="app-id={esc(str(settings["app_store_id"]))}">\n'
              if settings.get("app_store_id") else "")
    robots = '<meta name="robots" content="noindex,follow">\n' if download else ""
    canonical_page = "download" if download else page
    canonical_lang = "" if download and root else lang
    theme = (
        '<meta name="theme-color" content="#f6f6f7" media="(prefers-color-scheme: light)">\n'
        '<meta name="theme-color" content="#101011" media="(prefers-color-scheme: dark)">\n'
        if download else '<meta name="theme-color" content="#101011">\n'
    )
    return f"""<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<meta name="description" content="{esc(description)}">
{theme}{robots}{head_links(canonical_lang, canonical_page, settings, built, shots_from)}<meta property="og:type" content="website">
<meta property="og:site_name" content="{APP_NAME}">
<meta property="og:title" content="{esc(title)}">
<meta property="og:description" content="{esc(description)}">
<meta name="twitter:card" content="summary_large_image">
{banner}<link rel="icon" href="{depth}assets/icon.png">
<link rel="apple-touch-icon" href="{depth}assets/icon.png">
<link rel="stylesheet" href="{asset_href(depth, 'style.css')}">
{extra_head}</head>
<body{body_attrs}>
<header class="top"><a class="brand" href="{home}"><img src="{depth}assets/icon.png" alt="" width="36" height="36">{APP_NAME}</a>
<nav><a href="{here}privacy.html">{esc(labels['privacy'])}</a><a href="{here}support.html">{esc(labels['support'])}</a></nav></header>
<main>
{body}
</main>
<footer>
<p>{esc(labels['independent'])}</p>
<details class="lang-picker"><summary>{esc(labels['languages'])}</summary><div class="langs">{picker}</div></details>
<p class="small">{APP_NAME} · <a href="{home}">{esc(labels['home'])}</a> · <a href="{here}privacy.html">{esc(labels['privacy'])}</a> · <a href="{here}support.html">{esc(labels['support'])}</a></p>
</footer>
</body>
</html>
"""


def contact(settings):
    return settings["contact_email"]


def shorten(text, limit):
    """Opis pod wynikiem wyszukiwania: całe zdania, najwyżej `limit` znaków."""
    if len(text) <= limit:
        return text
    cut = text[:limit]
    stop = max(cut.rfind(". "), cut.rfind("? "))
    return cut[: stop + 1] if stop > 40 else cut[: cut.rfind(" ")].rstrip(",;:-") + "…"


def home_body(lang, site, captions, settings, shots_from, depth, here):
    labels = site["labels"]
    button = store_buttons(lang, labels, settings)
    # Pierwsza grafika jest widoczna od razu, więc ładuje się bez zwłoki; reszta dopiero przy przewijaniu.
    shots = "".join(
        f'<figure>{"<figcaption>Pro</figcaption>" if index < 2 else ""}<img src="{depth}assets/shots/{shots_from}/{index + 1}.webp" '
        f'alt="{esc(website_text(lang, caption["title"] + " - " + caption["text"]))}" width="330" height="717" '
        f'{"fetchpriority=high" if index == 0 else "loading=lazy"}></figure>' for index, caption in enumerate(captions))
    questions = "".join(f"<h3>{esc(item['q'])}</h3>\n<p>{esc(item['a'])}</p>\n" for item in site["support"]["faq"])
    return f"""<section class="hero">
<img class="icon" src="{depth}assets/icon.png" alt="{APP_NAME}" width="112" height="112">
<p class="app">{APP_NAME}</p>
<h1>{esc(site['seo']['heading'])}</h1>
<p class="tagline">{esc(site['tagline'])}</p>
{button}
<p class="small">{esc(labels['requires'])}</p>
</section>
<section class="shots">{shots}</section>
<section class="text">
{description_html(text_file(lang, 'description.txt'), lang)}
<h2>{esc(labels['support'])}</h2>
{questions}<p><a href="{here}support.html">{esc(labels['support'])}</a> · <a href="{here}privacy.html">{esc(labels['privacy'])}</a></p>
</section>"""


def app_data(lang, site, settings, built, shots_from):
    """Opis aplikacji w formacie schema.org — wyszukiwarka wie, że strona dotyczy aplikacji na iPhone'a i iPada."""
    base = base_url(settings)
    data = {"@context": "https://schema.org", "@type": "SoftwareApplication", "name": APP_NAME,
            "description": site["seo"]["description"], "operatingSystem": "iOS, iPadOS",
            "availableOnDevice": "iPhone, iPad",
            "applicationCategory": "UtilitiesApplication", "inLanguage": lang}
    if settings.get("free", True):
        data["offers"] = {"@type": "Offer", "price": "0", "priceCurrency": settings.get("currency", "PLN")}
    if settings.get("google_play_public"):
        data["operatingSystem"] = "iOS, iPadOS, Android"
        data["availableOnDevice"] = "iPhone, iPad, Android"
        data["downloadUrl"] = [url for url in (settings.get("app_store_url"), play_url(settings, lang)) if url]
    elif settings.get("app_store_url"):
        data["downloadUrl"] = settings["app_store_url"]
    if base:
        data["url"] = page_url(settings, lang, "index.html")
        data["image"] = f"{base}/assets/icon.png"
        data["screenshot"] = [f"{base}/assets/shots/{shots_from}/{index + 1}.webp" for index in range(SLIDES)]
    return data


def write_markdown(folder, site, settings):
    """GitHub wyświetla te same informacje bez hostingu HTML, także w linkach z aplikacji."""
    labels = site["labels"]
    privacy = [f"# {APP_NAME} - {labels['privacy']}", f"{labels['updated']} {settings['privacy_updated']}"]
    support = [f"# {APP_NAME} - {labels['support']}", site["support"]["intro"]]
    for section in site["privacy"]:
        privacy.extend(["## " + section["h"], *section["p"]])
    for item in site["support"]["faq"]:
        support.extend(["## " + item["q"], item["a"]])
    mail = contact(settings)
    for name, lines in (("privacy", privacy), ("support", support)):
        lines.extend(["## " + labels["contact"], f"[{mail}](mailto:{mail})",
                      f"[{labels['privacy']}](privacy.md) · [{labels['support']}](support.md) · [Apple EULA]({EULA})"])
        with open(os.path.join(folder, name + ".md"), "w", encoding="utf-8") as handle:
            handle.write("\n\n".join(lines) + "\n")


DOWNLOAD_CRITICAL_CSS = """<style>
body[data-download-page]{margin:0;background:#f6f6f7;color:#1a1b1e;font:17px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
@media (prefers-color-scheme:dark){body[data-download-page]{background:#101011;color:#f4f4f5}}
.handoff,.soon-only{display:none}
html.redirecting .top,html.redirecting footer,html.redirecting .choose,html.redirecting .soon-only{display:none}
html.redirecting .handoff{display:flex;min-height:100dvh;flex-direction:column;align-items:center;justify-content:center;text-align:center}
html.redirecting-android .opening-ios,html.redirecting-ios .opening-android,html.redirecting-android .continue-ios,html.redirecting-ios .continue-android{display:none}
html.android-soon .choose,html.android-soon .handoff{display:none}
html.android-soon .soon-only{display:block}
.handoff .icon,.soon-panel .icon,.choose-copy .icon{border-radius:22px}
</style>
"""

DOWNLOAD_BOOT = """<script>
(function () {
  var config = window.MULTIPARCELS_SITE || {};
  var ua = navigator.userAgent || "";
  var ios = /iPhone|iPad|iPod/i.test(ua) || (navigator.platform === "MacIntel" && (navigator.maxTouchPoints || 0) > 1);
  var android = /Android/i.test(ua);
  var html = document.documentElement;
  if (ios) html.classList.add("redirecting", "redirecting-ios");
  else if (android && config.googlePlayPublic) html.classList.add("redirecting", "redirecting-android");
  else if (android) html.classList.add("android-soon");
  else html.classList.add("choose-store");
})();
</script>
"""


def site_config_script(settings, built, depth):
    payload = {
        "googlePlayPublic": bool(settings.get("google_play_public")),
        "appStoreUrl": settings.get("app_store_url") or "https://apps.apple.com/app/id6844902234",
        "playPackage": settings.get("google_play_package") or "pl.homelabs.multiparcels",
        "siteUrl": base_url(settings),
        "languages": built,
        "defaultLanguage": default_language(built),
    }
    return (f"<script>window.MULTIPARCELS_SITE = {json.dumps(payload, ensure_ascii=False)};</script>\n"
            f"{DOWNLOAD_BOOT}"
            f'<script src="{asset_href(depth, "qrcode-generator.js")}"></script>\n'
            f'<script src="{asset_href(depth, "qr.js")}"></script>\n'
            f'<script src="{asset_href(depth, "download.js")}"></script>\n')


def download_body(lang, site, settings, depth, shots_from):
    labels = site["labels"]
    apple = settings.get("app_store_url") or "https://apps.apple.com/app/id6844902234"
    play_public = bool(settings.get("google_play_public"))
    play = official_play_badge(play_url(settings, lang), labels["play"], lang, depth) if play_public else ""
    noscript_play = play if play_public else f'<p>{esc(labels["android_soon"])}</p>'
    badge_lang = lang if lang in LANGUAGES else "en"
    apple_badge_html = official_apple_badge(apple, labels["store"], badge_lang, depth)
    soon = "" if play_public else f'<p class="play-soon">{esc(labels["play_soon"])}</p>'
    captions = json_file(shots_from, "captions.json")["slides"]
    gallery = []
    for index in DOWNLOAD_SHOTS:
        caption = captions[index - 1]
        loading = "fetchpriority=high" if index == DOWNLOAD_SHOTS[0] else 'loading="lazy"'
        gallery.append(
            f'<figure role="listitem"><img src="{depth}assets/shots/{shots_from}/phone-{index}.webp" '
            f'alt="{esc(caption["title"])}" width="263" height="558" {loading}></figure>'
        )
    gallery_html = '<div class="gallery" role="list">' + "".join(gallery) + "</div>"
    return f"""<section class="download">
<div class="handoff">
<img class="icon" src="{depth}assets/icon.png" alt="" width="88" height="88">
<p class="app">{APP_NAME}</p>
<p class="status opening-ios">{esc(labels['download_opening_store'])}</p>
<p class="status opening-android">{esc(labels['download_opening_play'])}</p>
<a class="handoff-fallback continue-ios" data-apple-link href="{esc(apple)}">{esc(labels['download_continue_store'])}</a>
<a class="handoff-fallback continue-android" data-play-link href="{esc(play_url(settings, lang))}">{esc(labels['download_continue_play'])}</a>
</div>
<div class="soon-only">
<div class="soon-panel">
<h1>{esc(labels['android_soon_lead'])}</h1>
<p class="price">{esc(labels['download_price'])}</p>
<p class="trust">{esc(labels['download_privacy'])}</p>
<p class="iphone-alt"><a data-apple-link href="{esc(apple)}">{esc(labels['download_iphone'])}</a></p>
</div>
</div>
<div class="choose">
<div class="choose-copy">
<h1>{esc(labels['download_heading'])}</h1>
<p class="lead">{esc(labels['download_lead'])}</p>
<div class="store-row">{apple_badge_html}{play}</div>
<p class="price">{esc(labels['download_price'])}</p>
{soon}
<p class="trust">{esc(labels['download_privacy'])}</p>
<div class="qr-card">
<div class="qr" id="download-qr"></div>
<p>{esc(labels['download_scan'])}</p>
</div>
</div>
<div class="choose-visual">
{gallery_html}
</div>
</div>
<noscript>
<p>{esc(labels['download_lead'])}</p>
<p><a href="{esc(apple)}">{esc(labels['store'])}</a></p>
{noscript_play}
</noscript>
</section>"""


def write_download_page(lang, site, settings, built, shots_from, root=False):
    labels = site["labels"]
    depth = "../" if root else "../../"
    body = download_body(lang, site, settings, depth, shots_from)
    extra = DOWNLOAD_CRITICAL_CSS + site_config_script(settings, built, depth)
    html = layout(lang, "download", labels["download_title"], site["tagline"], body, site, settings, built,
                  shots_from, extra, root=root, download=True,
                  body_attrs=' data-download-page="root"' if root else ' data-download-page="locale"')
    folder = os.path.join(SITE, "download") if root else os.path.join(SITE, lang, "download")
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "index.html"), "w", encoding="utf-8") as handle:
        handle.write(html)


def build_language(lang, settings, shots_from, built):
    site = json_file(lang, "site.json")
    captions = json_file(lang, "captions.json")["slides"]
    labels = site["labels"]
    seo = site["seo"]
    home = home_body(lang, site, captions, settings, shots_from, "../", "")
    privacy = f"<section class=\"text\"><h1>{esc(labels['privacy'])}</h1>\n<p class=\"small\">{esc(labels['updated'])}: {esc(settings.get('privacy_updated', ''))}</p>\n"
    for part in site["privacy"]:
        privacy += f"<h2>{esc(part['h'])}</h2>\n" + "".join(f"<p>{esc(paragraph)}</p>\n" for paragraph in part["p"])
    mail = contact(settings)
    privacy += f"<h2>{esc(labels['contact'])}</h2>\n<p><a href=\"mailto:{esc(mail)}\">{esc(mail)}</a></p>\n</section>"
    support = f"<section class=\"text\"><h1>{esc(labels['support'])}</h1>\n<p>{esc(site['support']['intro'])}</p>\n"
    for item in site["support"]["faq"]:
        support += f"<h2>{esc(item['q'])}</h2>\n<p>{esc(item['a'])}</p>\n"
    support += f"<h2>{esc(labels['contact'])}</h2>\n<p>{esc(site['support']['write'])}: <a href=\"mailto:{esc(mail)}\">{esc(mail)}</a></p>\n</section>"
    faq = {"@context": "https://schema.org", "@type": "FAQPage", "inLanguage": lang, "mainEntity": [
        {"@type": "Question", "name": item["q"], "acceptedAnswer": {"@type": "Answer", "text": item["a"]}}
        for item in site["support"]["faq"]]}
    application = json_ld(app_data(lang, site, settings, built, shots_from))
    pages = {"index.html": (seo["title"], seo["description"], home, application),
             "privacy.html": (f"{labels['privacy']} - {APP_NAME}", shorten(site["privacy"][0]["p"][0], 155), privacy, ""),
             "support.html": (f"{labels['support']} - {APP_NAME}",
                              shorten(" ".join(item["q"] for item in site["support"]["faq"][:3]), 155), support,
                              json_ld(faq))}
    folder = os.path.join(SITE, lang)
    os.makedirs(folder, exist_ok=True)
    write_markdown(folder, site, settings)
    for name, (title, description, body, extra) in pages.items():
        with open(os.path.join(folder, name), "w", encoding="utf-8") as handle:
            handle.write(layout(lang, name, title, description, body, site, settings, built, shots_from, extra))
    write_download_page(lang, site, settings, built, shots_from)
    return site, captions


def build_shots(lang):
    """Pomniejszone grafiki dla strony WWW; zwraca False, gdy języka nie ma jeszcze w store/apple/screenshots/out."""
    source = os.path.join(SHOTS, lang)
    names = slide_files(source)
    if not names:
        return False
    from PIL import Image
    target = os.path.join(SITE, "assets", "shots", lang)
    os.makedirs(target, exist_ok=True)
    for index, name in enumerate(names[:SLIDES]):
        image = Image.open(os.path.join(source, name)).convert("RGB").resize((660, 1434), Image.LANCZOS)
        image.save(os.path.join(target, f"{index + 1}.webp"), "WEBP", quality=80, method=6)
    build_download_phones(lang)
    return True


def build_download_phones(lang):
    """Wycina sam telefon z planszy App Store: nagłówek marketingowy nie dubluje strony pobierania."""
    from PIL import Image
    folder = os.path.join(SITE, "assets", "shots", lang)
    # Plansza iPhone ma 1320x2868, strona skaluje ją do 660x1434. Telefon: left 133.5, top 640, 1053x2233.
    box = (67, 320, 593, 1434)
    for index in DOWNLOAD_SHOTS:
        source = os.path.join(folder, f"{index}.webp")
        if not os.path.exists(source):
            continue
        image = Image.open(source).convert("RGB")
        if image.size != (660, 1434):
            image = image.resize((660, 1434), Image.LANCZOS)
        image.crop(box).save(os.path.join(folder, f"phone-{index}.webp"), "WEBP", quality=80, method=6)


def build_preview(lang):
    """Obraz podglądu przy udostępnianiu linku (1200x630): trzy pierwsze plansze obok siebie."""
    from PIL import Image, ImageDraw
    shots = os.path.join(SITE, "assets", "shots", lang)
    canvas = Image.new("RGB", OG_SIZE, (16, 16, 17))
    width, height, gap = 340, 739, 30
    left = (OG_SIZE[0] - 3 * width - 2 * gap) // 2
    for index in range(3):
        shot = Image.open(os.path.join(shots, f"{index + 1}.webp")).convert("RGB").resize((width, height), Image.LANCZOS)
        mask = Image.new("L", (width, height), 0)
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, width, height), radius=30, fill=255)
        canvas.paste(shot, (left + index * (width + gap), 44), mask)
    target = os.path.join(SITE, "assets", "og")
    os.makedirs(target, exist_ok=True)
    canvas.save(os.path.join(target, f"{lang}.jpg"), "JPEG", quality=84, optimize=True, progressive=True)


def sitemap(settings, built):
    """Mapa witryny z wersjami językowymi każdej strony."""
    lines = ['<?xml version="1.0" encoding="UTF-8"?>',
             '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">']
    for page in PAGES:
        for lang in built:
            lines.append(f"<url><loc>{esc(page_url(settings, lang, page))}</loc>")
            for code in built:
                lines.append(f'<xhtml:link rel="alternate" hreflang="{code}" href="{esc(page_url(settings, code, page))}"/>')
            lines.append(f'<xhtml:link rel="alternate" hreflang="x-default" href="{esc(page_url(settings, default_language(built), page))}"/>')
            if settings.get("privacy_updated"):
                lines.append(f"<lastmod>{esc(settings['privacy_updated'])}</lastmod>")
            lines.append("</url>")
    lines.append("</urlset>")
    return "\n".join(lines) + "\n"


def command_site(_arguments):
    settings = config()
    master = json_file("pl", "site.json")
    built, unfinished = [], []
    for lang in languages():
        try:
            complete = shape(json_file(lang, "site.json")) == shape(master)
        except (OSError, ValueError):
            complete = False
        (built if complete else unfinished).append(lang)
    if unfinished:
        print("uwaga: pominięto języki z niepełnym site.json: " + ", ".join(unfinished))
    for name in os.listdir(SITE) if os.path.isdir(SITE) else []:
        path = os.path.join(SITE, name)
        if os.path.isdir(path) and (name in LANGUAGES):
            shutil.rmtree(path)
    assets = os.path.join(SITE, "assets")
    os.makedirs(assets, exist_ok=True)
    shutil.copy(os.path.join(SITE_SOURCE, "style.css"), os.path.join(assets, "style.css"))
    shutil.copy(os.path.join(SITE_SOURCE, "download.js"), os.path.join(assets, "download.js"))
    shutil.copy(os.path.join(SITE_SOURCE, "qr.js"), os.path.join(assets, "qr.js"))
    shutil.copy(os.path.join(SITE_SOURCE, "qrcode-generator.js"), os.path.join(assets, "qrcode-generator.js"))
    badges_src = os.path.join(SITE_SOURCE, "badges")
    badges_dst = os.path.join(assets, "badges")
    if os.path.isdir(badges_dst):
        shutil.rmtree(badges_dst)
    shutil.copytree(badges_src, badges_dst)
    from PIL import Image
    icon = Image.open(os.path.join(ROOT, "shared", "Assets", "Assets.xcassets", "AppIcon.appiconset", "icon-1024.png"))
    icon.convert("RGB").resize((256, 256), Image.LANCZOS).save(os.path.join(assets, "icon.png"), optimize=True)
    with_shots = {lang for lang in built if build_shots(lang) or os.path.isdir(os.path.join(assets, "shots", lang))}
    for lang in with_shots:
        build_download_phones(lang)
        build_preview(lang)

    def shots_for(lang):
        return lang if lang in with_shots else ("en" if "en" in with_shots else "pl")

    for lang in built:
        build_language(lang, settings, shots_for(lang), built)

    # Strona główna witryny: pełna treść w języku domyślnym (wyszukiwarka i ludzie bez JavaScriptu widzą normalną
    # stronę), a przeglądarka w innym obsługiwanym języku jest przenoszona do swojej wersji.
    first = default_language(built)
    site = json_file(first, "site.json")
    captions = json_file(first, "captions.json")["slides"]
    redirect = f"""<script>
(function () {{
  var have = {json.dumps(built)};
  var wanted = (navigator.languages || [navigator.language || "{first}"]).map(function (code) {{ return code.toLowerCase().split("-")[0]; }});
  for (var i = 0; i < wanted.length; i++) {{
    if (wanted[i] === "{first}") return;
    if (have.indexOf(wanted[i]) >= 0) {{ location.replace(wanted[i] + "/"); return; }}
  }}
}})();
</script>
"""
    body = home_body(first, site, captions, settings, shots_for(first), "", f"{first}/")
    extra = redirect + json_ld(app_data(first, site, settings, built, shots_for(first)))
    with open(os.path.join(SITE, "index.html"), "w", encoding="utf-8") as handle:
        handle.write(layout(first, "index.html", site["seo"]["title"], site["seo"]["description"], body, site, settings,
                            built, shots_for(first), extra, root=True))
    write_download_page(first, site, settings, built, shots_for(first), root=True)

    for name in ("sitemap.xml", "robots.txt"):
        if os.path.exists(os.path.join(SITE, name)):
            os.remove(os.path.join(SITE, name))
    if base_url(settings):
        with open(os.path.join(SITE, "sitemap.xml"), "w", encoding="utf-8") as handle:
            handle.write(sitemap(settings, built))
        with open(os.path.join(SITE, "robots.txt"), "w", encoding="utf-8") as handle:
            handle.write(f"User-agent: *\nAllow: /\n\nSitemap: {base_url(settings)}/sitemap.xml\n")
    else:
        print("uwaga: brak site_url w store/apple/config.json — bez adresu kanonicznego, wersji językowych (hreflang), "
              "podglądu linku i mapy witryny; uzupełnij adres i zbuduj stronę ponownie")
    missing = [lang for lang in built if lang not in with_shots]
    if missing:
        print("uwaga: brak grafik (użyto zastępczych) dla: " + ", ".join(missing))
    print(f"store site: {len(built)} języków w store/website")
    return 0


def main():
    commands = {"check": command_check, "export": command_export, "site": command_site}
    if len(sys.argv) < 2 or sys.argv[1] not in commands:
        print(__doc__)
        return 2
    return commands[sys.argv[1]](sys.argv[2:])


if __name__ == "__main__":
    sys.exit(main())
