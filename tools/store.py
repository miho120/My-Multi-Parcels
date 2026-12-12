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
    if not settings.get("contact_email") or not (settings.get("site_url") or settings.get("github_site_url")):
        print("AppStore/config.json — potrzebny kontakt oraz adres strony lub repozytorium")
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
            site = base_url(settings)
            root = site or settings["github_site_url"].rstrip("/")
            ext = "html" if site else "md"
            pages = {"privacy": f"privacy.{ext}", "support": f"support.{ext}"}
            if site:
                pages["marketing"] = ""
            for kind, page in pages.items():
                if page and not os.path.isfile(os.path.join(SITE, lang, page)):
                    raise ValueError(f"Brak {lang}/{page} - uruchom python3 tools/store.py site")
                with open(os.path.join(target, kind + "_url.txt"), "w", encoding="utf-8") as handle:
                    handle.write(f"{root}/{lang}/{page}\n")
            # fastlane rozpoznaje urządzenie po wymiarach obrazu: iPhone i iPad leżą w jednym katalogu.
            # Plansze iPhone'a Duo idą osobno (screenshots-duo) — fastlane może jeszcze nie znać tych wymiarów,
            # a nieznany rozmiar zatrzymuje całą wysyłkę; do App Store Connect wgrywa się je wtedy ręcznie.
            for source, section, prefix in (("", "screenshots", ""), ("ipad", "screenshots", "ipad-"),
                                            ("duo", "screenshots-duo", "")):
                names = slide_files(os.path.join(SHOTS, lang, source))
                if not names:
                    continue
                folder = os.path.join(FASTLANE, section, locale)
                os.makedirs(folder, exist_ok=True)
                for name in names:
                    shutil.copy(os.path.join(SHOTS, lang, source, name), os.path.join(folder, prefix + name))
            count += 1
    print(f"store export: {count} wersji językowych w AppStore/fastlane")
    return 0


# ---------- strona WWW ----------

PAGES = ("index.html", "privacy.html", "support.html")
OG_SIZE = (1200, 630)


def esc(text):
    return html.escape(text, quote=True)


def description_html(text):
    """Opis ze sklepu jako HTML: akapity, nagłówki WERSALIKAMI i listy z łącznikiem."""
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


def base_url(settings):
    return settings.get("site_url", "").rstrip("/")


def page_url(settings, lang, page):
    """Pełny adres strony albo None, gdy adres witryny nie jest jeszcze znany."""
    base = base_url(settings)
    return f"{base}/{lang}/{'' if page == 'index.html' else page}" if base else None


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
    lines = [f'<link rel="canonical" href="{esc(page_url(settings, lang, page))}">']
    for code in built:
        lines.append(f'<link rel="alternate" hreflang="{code}" href="{esc(page_url(settings, code, page))}">')
    lines.append(f'<link rel="alternate" hreflang="x-default" href="{esc(page_url(settings, default_language(built), page))}">')
    lines.append(f'<meta property="og:url" content="{esc(page_url(settings, lang, page))}">')
    lines.append(f'<meta property="og:image" content="{base}/assets/og/{shots_from}.jpg">')
    lines.append(f'<meta property="og:image:width" content="{OG_SIZE[0]}">')
    lines.append(f'<meta property="og:image:height" content="{OG_SIZE[1]}">')
    lines.append(f'<meta name="twitter:image" content="{base}/assets/og/{shots_from}.jpg">')
    return "\n".join(lines) + "\n"


def layout(lang, page, title, description, body, site, settings, built, shots_from, extra_head="", root=False):
    """Szkielet strony. `root` — strona główna witryny: leży katalog wyżej i wskazuje jako kanoniczną wersję językową."""
    labels = site["labels"]
    depth = "" if root else "../"
    here = f"{lang}/" if root else ""
    picker = "".join(
        f'<a href="{depth}{code}/"{" class=on" if code == lang else ""} lang="{code}" hreflang="{code}">{esc(name)}</a>'
        for code, name in LANGUAGES.items() if code in built)
    banner = (f'<meta name="apple-itunes-app" content="app-id={esc(str(settings["app_store_id"]))}">\n'
              if settings.get("app_store_id") else "")
    return f"""<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<meta name="description" content="{esc(description)}">
<meta name="theme-color" content="#101011">
{head_links(lang, page, settings, built, shots_from)}<meta property="og:type" content="website">
<meta property="og:site_name" content="{APP_NAME}">
<meta property="og:title" content="{esc(title)}">
<meta property="og:description" content="{esc(description)}">
<meta name="twitter:card" content="summary_large_image">
{banner}<link rel="icon" href="{depth}assets/icon.png">
<link rel="apple-touch-icon" href="{depth}assets/icon.png">
<link rel="stylesheet" href="{depth}assets/style.css">
{extra_head}</head>
<body>
<header class="top"><a class="brand" href="{here or './'}"><img src="{depth}assets/icon.png" alt="" width="36" height="36">{APP_NAME}</a>
<nav><a href="{here}privacy.html">{esc(labels['privacy'])}</a><a href="{here}support.html">{esc(labels['support'])}</a></nav></header>
<main>
{body}
</main>
<footer>
<p>{esc(labels['independent'])}</p>
<details><summary>{esc(labels['languages'])}</summary><div class="langs">{picker}</div></details>
<p class="small">{APP_NAME} · <a href="{here or './'}">{esc(labels['home'])}</a> · <a href="{here}privacy.html">{esc(labels['privacy'])}</a> · <a href="{here}support.html">{esc(labels['support'])}</a></p>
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
    store = settings.get("app_store_url")
    button = (f'<a class="store" href="{esc(store)}">{esc(labels["store"])}</a>' if store
              else f'<span class="store soon">{esc(labels["soon"])}</span>')
    # Pierwsza grafika jest widoczna od razu, więc ładuje się bez zwłoki; reszta dopiero przy przewijaniu.
    shots = "".join(
        f'<figure>{"<figcaption>Pro</figcaption>" if index < 2 else ""}<img src="{depth}assets/shots/{shots_from}/{index + 1}.webp" '
        f'alt="{esc(caption["title"] + " - " + caption["text"])}" width="330" height="717" '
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
{description_html(text_file(lang, 'description.txt'))}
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
    if settings.get("app_store_url"):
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
    return site, captions


def build_shots(lang):
    """Pomniejszone grafiki dla strony WWW; zwraca False, gdy języka nie ma jeszcze w AppStore/screenshots/out."""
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
    return True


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
    from PIL import Image
    icon = Image.open(os.path.join(ROOT, "App", "Resources", "Assets.xcassets", "AppIcon.appiconset", "icon-1024.png"))
    icon.convert("RGB").resize((256, 256), Image.LANCZOS).save(os.path.join(assets, "icon.png"), optimize=True)
    with_shots = {lang for lang in built if build_shots(lang) or os.path.isdir(os.path.join(assets, "shots", lang))}
    for lang in with_shots:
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

    for name in ("sitemap.xml", "robots.txt"):
        if os.path.exists(os.path.join(SITE, name)):
            os.remove(os.path.join(SITE, name))
    if base_url(settings):
        with open(os.path.join(SITE, "sitemap.xml"), "w", encoding="utf-8") as handle:
            handle.write(sitemap(settings, built))
        with open(os.path.join(SITE, "robots.txt"), "w", encoding="utf-8") as handle:
            handle.write(f"User-agent: *\nAllow: /\n\nSitemap: {base_url(settings)}/sitemap.xml\n")
    else:
        print("uwaga: brak site_url w AppStore/config.json — bez adresu kanonicznego, wersji językowych (hreflang), "
              "podglądu linku i mapy witryny; uzupełnij adres i zbuduj stronę ponownie")
    missing = [lang for lang in built if lang not in with_shots]
    if missing:
        print("uwaga: brak grafik (użyto zastępczych) dla: " + ", ".join(missing))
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
