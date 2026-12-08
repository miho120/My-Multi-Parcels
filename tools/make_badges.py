"""Składa plakietki przewoźników (logo na tle) w stałej wysokości. Użycie: badges.py <katalog png> <katalog xcassets>"""
import json
import os
import sys
from PIL import Image

src_dir, assets_dir = sys.argv[1], sys.argv[2]
H3 = 132  # 44 pt @3x

# nazwa zasobu: (plik, tło, wysokość logo jako ułamek H, margines poziomy jako ułamek H, maks. szerokość płótna w H lub None)
BADGES = {
    "logo-inpost": ("inpost", "#FFFFFF", 0.84, 0.16, None),
    "logo-dpd": ("dpd", "#FFFFFF", 0.60, 0.18, None),
    "logo-dhl": ("dhl", None, 0.0, 0.0, 2.7),
    "logo-ups": ("ups", "#FFFFFF", 0.84, 0.17, None),
    "logo-fedex": ("fedex", "#FFFFFF", 0.74, 0.18, None),
    "logo-gls": ("gls", "#FFFFFF", 0.48, 0.20, None),
    "logo-pocztex": ("poczta", None, 0.0, 0.0, 2.9),
    "logo-orlen": ("orlen", "#FFFFFF", 0.70, 0.18, None),
    "logo-allegro": ("allegro", "#FFFFFF", 0.56, 0.20, None),
}


def compose(name, spec, height):
    file, background, logo_fraction, margin, max_width = spec
    logo = Image.open(os.path.join(src_dir, file + ".png")).convert("RGBA")
    if background is None:
        # Logo ma własne pełne tło: dopasuj do szerokości płótna i dopełnij kolorem z narożnika.
        corner = logo.getpixel((3, 3))
        width = round(height * max_width)
        scaled_height = round(width * logo.size[1] / logo.size[0])
        scaled = logo.resize((width, scaled_height), Image.LANCZOS)
        canvas = Image.new("RGBA", (width, height), corner)
        canvas.alpha_composite(scaled, (0, (height - scaled_height) // 2))
    else:
        logo_height = round(height * logo_fraction)
        logo_width = round(logo_height * logo.size[0] / logo.size[1])
        scaled = logo.resize((logo_width, logo_height), Image.LANCZOS)
        pad = round(height * margin)
        canvas = Image.new("RGBA", (logo_width + 2 * pad, height), background)
        canvas.alpha_composite(scaled, (pad, (height - logo_height) // 2))
    return canvas.convert("RGB")


made = []
for name, spec in BADGES.items():
    if not os.path.exists(os.path.join(src_dir, spec[0] + ".png")):
        print("pomijam (brak pliku):", name)
        continue
    folder = os.path.join(assets_dir, name + ".imageset")
    os.makedirs(folder, exist_ok=True)
    big = compose(name, spec, H3)
    big.save(os.path.join(folder, name + "@3x.png"), optimize=True)
    small = big.resize((round(big.size[0] * 2 / 3), round(H3 * 2 / 3)), Image.LANCZOS)
    small.save(os.path.join(folder, name + "@2x.png"), optimize=True)
    contents = {
        "images": [
            {"idiom": "universal", "scale": "1x"},
            {"filename": name + "@2x.png", "idiom": "universal", "scale": "2x"},
            {"filename": name + "@3x.png", "idiom": "universal", "scale": "3x"},
        ],
        "info": {"author": "xcode", "version": 1},
    }
    json.dump(contents, open(os.path.join(folder, "Contents.json"), "w"), indent=2)
    made.append((name, big))
    print(name, big.size, round(big.size[0] / big.size[1], 2))

sheet = Image.new("RGB", (460, 150 * len(made)), "#E9E9EE")
for i, (name, im) in enumerate(made):
    sheet.paste(im, (20, 150 * i + 9))
sheet.save(os.path.join(src_dir, "badges.png"))
