#!/usr/bin/env python3
"""Kontrole treści i aktualizacji App Store Connect bez połączenia z Apple."""

from pathlib import Path
import tempfile
import sys
import unittest
from unittest.mock import Mock, patch

import store

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))
import listing


class ListingTests(unittest.TestCase):
    def test_links_and_localized_pages(self):
        with tempfile.TemporaryDirectory() as work, patch.object(store, "FASTLANE", work + "/fastlane"), \
                patch.object(store, "SHOTS", work + "/empty"):
            store.command_export([])
            config = store.config()
            for lang in store.languages():
                store.write_markdown(work, store.json_file(lang, "site.json"), config)
                for page in ("privacy", "support"):
                    file = Path(store.SITE, lang, page + ".md")
                    self.assertEqual(file.read_text(), Path(work, file.name).read_text())
                    self.assertIn(config["contact_email"], file.read_text())
                    for locale in store.STORE_LOCALES.get(lang, []):
                        metadata = Path(store.FASTLANE, "metadata", locale)
                        url = (metadata / (page + "_url.txt")).read_text().strip()
                        self.assertTrue(url.startswith("https://"))
                        self.assertIn("/" + lang + "/" + page + ".", url)
                        self.assertIn(store.EULA, (metadata / "description.txt").read_text())

    def test_refuse_noneditable_versions(self):
        api = Mock()
        api.list.side_effect = [[{"attributes": {"versionString": "1.0", "appVersionState": "WAITING_FOR_REVIEW"}}],
                                [{"attributes": {"state": "PREPARE_FOR_SUBMISSION"}}]]
        with self.assertRaises(listing.StoreError):
            listing.editable(api, {"id": "app"}, "1.0")

    def test_localize_changes_only(self):
        api = Mock()
        info = {"id": "info", "type": "appInfos"}
        original = {"id": "pl", "attributes": {"locale": "pl", "name": "Multi Parcels"}}
        api.list.return_value = [original]
        listing.localize(api, info, "pl", {"name": "Multi Parcels", "subtitle": "Paczki"})
        api.patch.assert_called_once_with(original, {"subtitle": "Paczki"})
        listing.localize(api, info, "en-GB", {"name": "Multi Parcels"})
        api.create.assert_called_once_with("appInfoLocalizations", {"locale": "en-GB", "name": "Multi Parcels"},
                                           appInfo=info)

    def test_upload_and_retry_without_duplication(self):
        api = Mock()
        group = {"id": "group"}
        uploaded = {"attributes": {"assetDeliveryState": {"state": "COMPLETE"},
                                   "sourceFileChecksum": "900150983cd24fb0d6963f7d28e17f72"}}
        api.list.side_effect = [[], [uploaded], [uploaded], [uploaded], [uploaded]]
        with tempfile.TemporaryDirectory() as work:
            path = Path(work, "test.png")
            path.write_bytes(b"abc")
            listing.upload_set(api, group, [path])
            listing.upload_set(api, group, [path])
            path.write_bytes(b"changed")
            with self.assertRaises(listing.StoreError):
                listing.upload_set(api, group, [path])
        api.create.assert_called_once_with("appScreenshots", {"fileName": "test.png", "fileSize": 3},
                                           appScreenshotSet=group)
        api.upload.assert_called_once_with(api.create.return_value, b"abc")


if __name__ == "__main__":
    unittest.main()
