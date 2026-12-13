"""Kontrast rzeczywistej palety SwiftUI według WCAG 2.2 (sRGB)."""

import re
import unittest
from pathlib import Path


def luminance(rgb):
    def linear(channel):
        v = channel / 255
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    return sum(weight * linear(c) for weight, c in zip((0.2126, 0.7152, 0.0722), rgb))


def ratio(a, b):
    dark, light = sorted([luminance(a), luminance(b)])
    return (light + 0.05) / (dark + 0.05)


def palette():
    path = Path(__file__).resolve().parents[1] / "ios/Shared/Design/Tokens.swift"
    colors = {}
    for name, variants in re.findall(r"static let (\w+): Color = dynamic\((.+?)\)", path.read_text()):
        colors[name] = {key: bytes.fromhex(value) for key, value in
                        re.findall(r"(\w+): 0x([0-9A-Fa-f]{6})\b", variants)}
    return colors


class ContrastTests(unittest.TestCase):
    def test_ui(self):
        colors = palette()
        for theme in ("light", "dark", "highLight", "highDark"):
            c = {name: values[theme] for name, values in colors.items()}
            for bg in ("bg", "surface", "fill", "fillStrong"):
                for ink in ("text", "text2", "text3", "text4", "accent", "amberText", "green", "red"):
                    with self.subTest(theme=theme, fg=ink, bg=bg):
                        self.assertGreaterEqual(ratio(c[ink], c[bg]), 4.5)
                if theme.startswith("high"):
                    with self.subTest(theme=theme, bg=bg):
                        self.assertGreaterEqual(ratio(c["lineStrong"], c[bg]), 3)
            with self.subTest(theme=theme):
                self.assertGreaterEqual(ratio(c["onAmber"], c["amber"]), 4.5)
                self.assertGreaterEqual(ratio((255, 255, 255), c["accentFill"]), 4.5)
                # Procent zniżki na zwykłej i zaznaczonej karcie planu Pro.
                for base, alpha in [("surface", 0.10), ("bg", 1 - 0.9 * 0.92)]:
                    tinted = [a * alpha + b * (1 - alpha) for a, b in zip(c["accent"], c[base])]
                    self.assertGreaterEqual(ratio(c["accent"], tinted), 4.5)


if __name__ == "__main__":
    unittest.main()
