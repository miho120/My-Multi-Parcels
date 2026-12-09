"""Składa kwadratowe znaki przewoźników (ikony wierszy w zakładce „Numery”).

Użycie: make_carrier_icons.py <katalog png> <katalog xcassets> [arkusz podglądu .png]

Źródła to te same logotypy co dla plakietek (`tools/make_badges.py`): przezroczyste PNG przycięte do znaku,
wyrenderowane z oficjalnych plików SVG przez `tools/render_svg.js`. Tam, gdzie marka ma osobny znak graficzny
(InPost, DPD, UPS, Poczta Polska), ikona pokazuje sam znak; w pozostałych — logotyp na tle marki.
Zasób `icon-<przewoźnik>` ma 40 pt (@2x i @3x); zaokrąglenie rogów nakłada widok `CarrierIcon`.
"""
import json
import os
import sys
from PIL import Image, ImageChops, ImageDraw

src_dir, assets_dir = sys.argv[1], sys.argv[2]
sheet_path = sys.argv[3] if len(sys.argv) > 3 else None

POINTS = 40
MASTER = POINTS * 12  # skład w dużej rozdzielczości, potem pomniejszenie


def load(name):
    return Image.open(os.path.join(src_dir, name + ".png")).convert("RGBA")


def trim(image):
    box = image.getchannel("A").getbbox()
    return image.crop(box) if box else image


def threshold(channel, test):
    return channel.point(lambda value: 255 if test(value) else 0)


def both(*masks):
    result = masks[0]
    for mask in masks[1:]:
        result = ImageChops.darker(result, mask)
    return result


def keep(image, mask):
    """Zostawia tylko piksele wskazane maską (reszta przezroczysta) i przycina do nich."""
    result = image.copy()
    result.putalpha(ImageChops.darker(image.getchannel("A"), mask))
    return trim(result)


def solid(image, color):
    """Ten sam kształt (kanał alfa) w jednym kolorze."""
    result = Image.new("RGBA", image.size, color)
    result.putalpha(image.getchannel("A"))
    return result


def hex_rgb(value):
    value = value.lstrip("#")
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def tile(background, mark, width, height, dy=0.0):
    """Znak wpisany w prostokąt `width` × `height` (ułamki boku) na środku kwadratu w kolorze tła."""
    canvas = Image.new("RGBA", (MASTER, MASTER), hex_rgb(background) + (255,))
    scale = min(MASTER * width / mark.size[0], MASTER * height / mark.size[1])
    size = (max(1, round(mark.size[0] * scale)), max(1, round(mark.size[1] * scale)))
    scaled = mark.resize(size, Image.LANCZOS)
    canvas.alpha_composite(scaled, ((MASTER - size[0]) // 2, (MASTER - size[1]) // 2 + round(MASTER * dy)))
    return canvas.convert("RGB")


def first_part(image, axis, gap):
    """Pierwsza część znaku wzdłuż osi (0 = kolumny, 1 = wiersze) — do pierwszej przerwy szerszej niż `gap` px."""
    alpha = image.getchannel("A")
    width, height = image.size
    length = width if axis == 0 else height
    # Rzut kanału alfa na oś: maksimum w każdej kolumnie albo wierszu.
    squeezed = alpha.resize((width, 1) if axis == 0 else (1, height), Image.BOX)
    profile = list(squeezed.tobytes())
    start = next(i for i in range(length) if profile[i] > 0)
    empty = 0
    end = length
    for i in range(start, length):
        if profile[i] == 0:
            empty += 1
            if empty > gap:
                end = i - empty + 1
                break
        else:
            empty = 0
    box = (start, 0, end, height) if axis == 0 else (0, start, width, end)
    return trim(image.crop(box))


def inpost():
    logo = load("inpost")
    r, g, b, _ = logo.split()
    sun = keep(logo, both(threshold(r, lambda v: v > 200), threshold(g, lambda v: v > 150), threshold(b, lambda v: v < 120)))
    return tile("#FFCB04", solid(sun, hex_rgb("#1D1D1B")), 0.66, 0.70)


def dpd():
    logo = load("dpd")
    r, g, _, _ = logo.split()
    cube = keep(logo, both(threshold(r, lambda v: v > 110), threshold(g, lambda v: v < 90)))
    return tile("#FFFFFF", cube, 0.68, 0.68)


def dhl():
    logo = load("dhl")
    background = "#%02X%02X%02X" % logo.getpixel((3, 3))[:3]
    return tile(background, logo, 1.0, 1.0)


def ups():
    return tile("#FFFFFF", trim(load("ups")), 0.74, 0.74)


def fedex():
    wordmark = first_part(trim(load("fedex")), 1, 6)
    return tile("#FFFFFF", wordmark, 0.80, 0.60)


def gls():
    logo = trim(load("gls"))
    r, _, b, _ = logo.split()
    dot_mask = both(threshold(r, lambda v: v > 180), threshold(b, lambda v: v < 120))
    white = solid(logo, (255, 255, 255))
    white.paste(logo, (0, 0), ImageChops.darker(logo.getchannel("A"), dot_mask))
    return tile("#061AB1", white, 0.78, 0.60)


def pocztex():
    logo = load("poczta")
    red = logo.getpixel((3, 3))[:3]
    # Biały znak na czerwonym tle: kanał zielony odróżnia biel (255) od czerwieni tła.
    green = logo.getchannel("G")
    low = red[1]
    alpha = green.point(lambda v: max(0, min(255, round((v - low) * 255 / (255 - low)))))
    white = Image.new("RGBA", logo.size, (255, 255, 255, 0))
    white.putalpha(alpha.point(lambda v: v if v > 12 else 0))
    horn = first_part(trim(white), 0, round(logo.size[1] * 0.08))
    return tile("#%02X%02X%02X" % red, horn, 0.72, 0.62)


def orlen():
    return tile("#FFFFFF", trim(load("orlen")), 0.86, 0.86)


def allegro():
    return tile("#FF5A00", solid(trim(load("allegro")), (255, 255, 255)), 0.80, 0.60, dy=0.02)


ICONS = {
    "inpost": inpost, "dpd": dpd, "dhl": dhl, "ups": ups, "fedex": fedex,
    "gls": gls, "pocztex": pocztex, "orlen": orlen, "allegro": allegro,
}

made = []
for carrier, compose in ICONS.items():
    name = "icon-" + carrier
    master = compose()
    folder = os.path.join(assets_dir, name + ".imageset")
    os.makedirs(folder, exist_ok=True)
    for scale in (2, 3):
        master.resize((POINTS * scale, POINTS * scale), Image.LANCZOS).save(
            os.path.join(folder, "%s@%dx.png" % (name, scale)), optimize=True)
    contents = {
        "images": [
            {"idiom": "universal", "scale": "1x"},
            {"filename": name + "@2x.png", "idiom": "universal", "scale": "2x"},
            {"filename": name + "@3x.png", "idiom": "universal", "scale": "3x"},
        ],
        "info": {"author": "xcode", "version": 1},
    }
    with open(os.path.join(folder, "Contents.json"), "w") as handle:
        json.dump(contents, handle, indent=2)
        handle.write("\n")
    made.append((name, master))
    print(name)

if sheet_path:
    # Arkusz podglądowy: każdy znak z zaokrąglonym rogiem w 120, 64 i 48 px, na jasnym i ciemnym tle.
    sizes = (120, 64, 48)
    column = 160
    sheet = Image.new("RGB", (column * len(made), 2 * 290), "#FFFFFF")
    ImageDraw.Draw(sheet).rectangle((0, 290, sheet.size[0], 580), fill="#141415")
    for index, (name, master) in enumerate(made):
        for row in range(2):
            y = row * 290 + 16
            for size in sizes:
                icon = master.resize((size, size), Image.LANCZOS)
                mask = Image.new("L", (size * 4, size * 4), 0)
                ImageDraw.Draw(mask).rounded_rectangle((0, 0, size * 4 - 1, size * 4 - 1), radius=round(size * 4 * 0.28), fill=255)
                mask = mask.resize((size, size), Image.LANCZOS)
                x = index * column + (column - size) // 2
                sheet.paste(icon, (x, y), mask)
                edge = Image.new("L", (size * 4, size * 4), 0)
                ImageDraw.Draw(edge).rounded_rectangle((0, 0, size * 4 - 1, size * 4 - 1), radius=round(size * 4 * 0.28),
                                                       outline=255, width=4)
                edge = edge.resize((size, size), Image.LANCZOS).point(lambda v: v * 30 // 255)
                shade = (0, 0, 0) if row == 0 else (255, 255, 255)
                sheet.paste(Image.new("RGB", (size, size), shade), (x, y), edge)
                y += size + 14
    sheet.save(sheet_path)
