"""Offline tests for the disposable Play audit."""

from contextlib import redirect_stdout
from hashlib import sha256
from io import StringIO
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import play
from status import inspect_store


class StoreStatusTests(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.assets = Path(work.name)
        self.texts = play.listings()
        self.bundle = self.assets / "release.aab"
        self.bundle.write_bytes(b"fixture")
        self.track = {"status": "draft", "versionCodes": ["17"]}
        self.responses = {
            "details": dict(play.CONTACT, defaultLanguage="pl-PL"),
            "listings": {"listings": [dict(row, language=lang) for lang, row in self.texts.items()]},
            "tracks/internal": {"releases": [self.track, {"status": "completed", "versionCodes": ["16"]}]},
            "bundles": {"bundles": [{"versionCode": 17, "sha256": sha256(b"fixture").hexdigest()}]},
        }

        def image(name):
            path = self.assets / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(name.encode())
            return {"sha256": sha256(name.encode()).hexdigest().upper()}

        for lang in play.SCREENSHOT_LOCALES:
            for kind in ("icon", "featureGraphic"):
                self.responses[f"listings/{lang}/{kind}"] = {"images": [image(f"{kind}.png")]}
            for device, kind in play.GALLERIES.items():
                images = [image(f"{lang}/{device}/{shot}.png") for shot in play.SCREENS]
                self.responses[f"listings/{lang}/{kind}"] = {"images": images}
        self.calls = []
        self.log = StringIO()

    def call(self, method, path, body=None, *, optional=False):
        self.calls.append((method, path))
        if method == "POST":
            self.assertEqual((path, body), ("edits", {}))
            return {"id": "test"}
        if method == "DELETE":
            self.assertEqual(path, "edits/test")
            return {}
        self.assertEqual(method, "GET")
        self.assertTrue(path.startswith("edits/test/"))
        key = path.removeprefix("edits/test/")
        if isinstance(self.responses.get(key), Exception):
            raise self.responses[key]
        return self.responses.get(key) if optional else self.responses[key]

    def audit(self):
        with redirect_stdout(self.log):
            return inspect_store(self.call, self.texts, self.assets, self.bundle)

    def test_before_launch_handles_missing_resources(self):
        self.responses.clear()
        self.assertFalse(self.audit())
        for summary in ("0/23", "0/4", "0/6", "Szkice brak"):
            self.assertIn(summary, self.log.getvalue())
        self.assertEqual(self.calls[-1], ("DELETE", "edits/test"))

    def test_draft_then_active_and_no_sensitive_output(self):
        self.assertTrue(self.audit())
        self.assertIn("Wersje aktywne 16. Szkice 17.", self.log.getvalue())
        self.track["status"] = "completed"
        self.assertTrue(self.audit())
        self.assertIn("Wersje aktywne 16, 17. Szkice brak.", self.log.getvalue())
        self.assertNotIn(play.CONTACT["contactEmail"], self.log.getvalue())
        self.assertNotIn(self.texts["pl-PL"]["title"], self.log.getvalue())
        self.assertEqual(self.calls.count(("DELETE", "edits/test")), 2)

    def test_differences_in_order_graphics_text_or_contact(self):
        gallery = self.responses["listings/en-US/sevenInchScreenshots"]["images"]
        gallery.reverse()
        self.assertFalse(self.audit())
        self.assertIn("5/6", self.log.getvalue())
        gallery.reverse()
        for key in ("details", "listings/pl-PL/icon", "listings/en-US/featureGraphic"):
            with self.subTest(key=key):
                old = self.responses.pop(key)
                self.assertFalse(self.audit())
                self.responses[key] = old
        self.responses["listings"]["listings"][0]["shortDescription"] = "changed"
        self.assertFalse(self.audit())

    def test_matching_hash_must_be_on_internal_track(self):
        self.track["status"] = "halted"
        self.assertFalse(self.audit())
        self.track["status"] = "completed"
        self.bundle.write_bytes(b"different")
        self.assertFalse(self.audit())

    def test_cleanup_on_failed_read(self):
        self.responses["tracks/internal"] = RuntimeError("API unavailable")
        with self.assertRaisesRegex(RuntimeError, "API unavailable"):
            self.audit()
        self.assertEqual(self.calls[-1], ("DELETE", "edits/test"))
