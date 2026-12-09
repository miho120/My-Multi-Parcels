#!/usr/bin/env python3
"""Renderuje ikonę aplikacji i znak AppMark z jednego źródła: tools/assets/icon.svg.

  python3 tools/make_app_icon.py

Powstają:
  App/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png   ikona aplikacji (RGB, bez kanału alfa)
  App/Resources/Assets.xcassets/AppMark.imageset/AppMark@{1,2,3}x.png   ten sam znak na ekranach aplikacji

Wymaga node z Playwrightem (tools/render_svg.js) i Pillow. Grafiki do App Store i strona biorą ikonę z tych samych
plików, więc po zmianie: node AppStore/screenshots/compose.js && python3 tools/store.py site.
"""
import json
import os
import subprocess
import sys
import tempfile

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "tools", "assets", "icon.svg")
CATALOG = os.path.join(ROOT, "App", "Resources", "Assets.xcassets")
MARK_POINTS = 96  # największe użycie w aplikacji to 84 pt


def main():
    with tempfile.TemporaryDirectory() as work:
        raw = os.path.join(work, "icon.png")
        subprocess.run(["node", os.path.join(ROOT, "tools", "render_svg.js"), SOURCE, raw, "1024", "1024", "#000"],
                       check=True)
        icon = Image.open(raw).convert("RGB")
    if icon.size != (1024, 1024):
        sys.exit(f"zły rozmiar renderu: {icon.size}")
    icon.save(os.path.join(CATALOG, "AppIcon.appiconset", "icon-1024.png"), optimize=True)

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
    print("ikona 1024 x 1024 i znak AppMark gotowe")


if __name__ == "__main__":
    main()
