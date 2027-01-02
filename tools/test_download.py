#!/usr/bin/env python3
"""UA detection and store URL helpers for the static /download page."""

import json
from pathlib import Path
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "store" / "website-src" / "download.js"


def run_js(expression):
    program = (
        "const api = require(%s);\n"
        "const result = %s;\n"
        "process.stdout.write(JSON.stringify(result));\n"
    ) % (json.dumps(str(SCRIPT)), expression)
    completed = subprocess.run(["node", "-e", program], check=True, capture_output=True, text=True)
    return json.loads(completed.stdout)


class DownloadTests(unittest.TestCase):
    def test_iphone_and_ipad_user_agents(self):
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", "iPhone", 5)'), "ios")
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X)", "iPad", 5)'), "ios")
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", "MacIntel", 5)'), "ios")

    def test_desktop_mac_is_not_treated_as_ipad(self):
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", "MacIntel", 0)'), "other")

    def test_android_and_desktop(self):
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (Linux; Android 14; Pixel 8)", "Linux armv8l", 5)'), "android")
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (Windows NT 10.0; Win64; x64)", "Win32", 0)'), "other")

    def test_android_waits_when_play_is_not_public(self):
        result = run_js(
            'api.downloadTarget({ua:"Mozilla/5.0 (Linux; Android 14)", platform:"Linux", maxTouchPoints:5,'
            ' search:"?utm_source=ads", googlePlayPublic:false, lang:"pl"})'
        )
        self.assertEqual(result["action"], "android-soon")

    def test_store_urls_keep_campaign_parameters(self):
        apple = run_js('api.appStoreUrl("?utm_source=newsletter&utm_campaign=spring")')
        self.assertIn("utm_source=newsletter", apple)
        self.assertIn("ct=spring", apple)
        play = run_js('api.playStoreUrl("?utm_source=newsletter&utm_medium=cpc&utm_campaign=spring", "pl")')
        self.assertIn("hl=pl", play)
        self.assertIn("referrer=utm_campaign%3Dspring%26utm_medium%3Dcpc%26utm_source%3Dnewsletter", play)

    def test_qr_svg_is_generated(self):
        svg = subprocess.run(
            ["node", "-e", "const qr=require(%s); process.stdout.write(qr.svg('https://multiparcels.home-labs.pl/download/'));" % json.dumps(str(ROOT / "store" / "website-src" / "qr.js"))],
            check=True, capture_output=True, text=True,
        ).stdout
        self.assertIn("<svg", svg)
        self.assertIn("<path", svg)


if __name__ == "__main__":
    unittest.main()
