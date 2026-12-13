#!/usr/bin/env python3
"""Renderuje ikonę aplikacji i znak AppMark z jednego źródła: tools/assets/icon.svg.

  python3 tools/make_app_icon.py

Powstają (wszystkie RGB, bez kanału alfa):
  shared/Assets/Assets.xcassets/AppIcon.appiconset/icon-1024.png          ikona podstawowa
  shared/Assets/Assets.xcassets/AppIcon.appiconset/icon-1024-dark.png     wariant ciemny: grafit, kropka bursztynowa
  shared/Assets/Assets.xcassets/AppIcon.appiconset/icon-1024-tinted.png   wariant tonowany: skala szarości, kolor
                                                                          nadaje system
  shared/Assets/Assets.xcassets/AppMark.imageset/AppMark@{1,2,3}x.png     znak na ekranach aplikacji (podstawowy)

Warianty różnią się od źródła tylko kolorami (tabela VARIANTS), rysunek jest jeden.

Wymaga node z Playwrightem (tools/render_svg.js) i Pillow. Grafiki do App Store i strona biorą ikonę z tych samych
plików, więc po zmianie: node store/apple/screenshots/compose.js && python3 tools/store.py site.
"""
import json
import os
import subprocess
import sys
import tempfile

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "tools", "assets", "icon.svg")
CATALOG = os.path.join(ROOT, "shared", "Assets", "Assets.xcassets")
MARK_POINTS = 96  # największe użycie w aplikacji to 84 pt

# plik -> zamiany kolorów względem źródła (tło góra, tło dół, kropka); pinezka zostaje biała
VARIANTS = {
    "icon-1024.png": {},
    "icon-1024-dark.png": {"#727CF6": "#232326", "#4B55CB": "#121213", "#FFC53D": "#F5B52E"},
    "icon-1024-tinted.png": {"#727CF6": "#2B2B2E", "#4B55CB": "#0E0E0F", "#FFC53D": "#A9A9AE"},
}


def render(svg_text, work, name):
    source = os.path.join(work, name + ".svg")
    raw = os.path.join(work, name + ".png")
    with open(source, "w", encoding="utf-8") as handle:
        handle.write(svg_text)
    subprocess.run(["node", os.path.join(ROOT, "tools", "render_svg.js"), source, raw, "1024", "1024", "#000"],
                   check=True)
    image = Image.open(raw).convert("RGB")
    if image.size != (1024, 1024):
        sys.exit(f"zły rozmiar renderu {name}: {image.size}")
    return image


def main():
    with open(SOURCE, encoding="utf-8") as handle:
        base = handle.read()
    icon = None
    with tempfile.TemporaryDirectory() as work:
        for name, colors in VARIANTS.items():
            text = base
            for old, new in colors.items():
                if old not in text:
                    sys.exit(f"{name}: w źródle nie ma koloru {old}")
                text = text.replace(old, new)
            image = render(text, work, name)
            if name.endswith("-tinted.png"):
                image = image.convert("L").convert("RGB")
            image.save(os.path.join(CATALOG, "AppIcon.appiconset", name), optimize=True)
            if not colors:
                icon = image

    mark = os.path.join(CATALOG, "AppMark.imageset")
    os.makedirs(mark, exist_ok=True)
    images = []
    for scale in (1, 2, 3):
        name = f"AppMark@{scale}x.png"
        side = MARK_POINTS * scale
        icon.resize((side, side), Image.LANCZOS).save(os.path.join(mark, name), optimize=True)
        images.append({"filename": name, "idiom": "universal", "scale": f"{scale}x"})
    with open(os.path.join(mark, "Contents.json"), "w", encoding="utf-8") as handle:
        json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, handle, indent=2)
        handle.write("\n")
    print(f"ikona w {len(VARIANTS)} wariantach i znak AppMark gotowe")


if __name__ == "__main__":
    main()
