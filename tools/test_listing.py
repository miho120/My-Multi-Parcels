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
                        self.assertEqual(url, f"{config['site_url']}/{lang}/{page}.html")
                        self.assertEqual((metadata / "marketing_url.txt").read_text().strip(),
                                         f"{config['site_url']}/{lang}/")
                        self.assertIn(f'href="{url}"', file.with_suffix(".html").read_text())
                        self.assertIn(store.EULA, (metadata / "description.txt").read_text())

    def test_names_only_requires_existing_locales_and_preserves_other_fields(self):
        info = {"id": "i", "type": "appInfos"}
        version = {"id": "v", "type": "appStoreVersions"}
        item = {"attributes": {"locale": "pl", "subtitle": "Podtytuł", "description": "Opis"}}
        api = Mock()
        api.list.side_effect = [[item], [], [item], [{"attributes": {"locale": "pl", "keywords": "test"}}]]
        api.patch.return_value = {"attributes": {"name": "Multi Parcels: śledź paczki"}}
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work) / "pl"
            folder.mkdir()
            for field, value in (("name", "Multi Parcels: śledź paczki"), ("subtitle", "Podtytuł"), ("keywords", "test")):
                (folder / f"{field}.txt").write_text(value)
            with self.assertRaises(listing.StoreError):
                listing.update_names(api, info, version, [folder])
            api.patch.assert_not_called()
            listing.update_names(api, info, version, [folder])
            api.patch.assert_called_once_with(item, {"name": "Multi Parcels: śledź paczki"})
            api.create.assert_not_called()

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

    def test_replace_only_old_third_slide_after_new_one_is_confirmed(self):
        def shot(file, number):
            return {"type": "appScreenshots", "id": str(number), "attributes": {
                "assetDeliveryState": {"state": "COMPLETE"}, "sourceFileChecksum": listing.checksum(file)}}

        with tempfile.TemporaryDirectory() as work, patch.object(listing, "PREVIOUS", Path(work) / "previous"):
            folder = Path(work) / "pl"
            folder.mkdir()
            files = [folder / f"{i:02}-reminders.png" for i in range(1, 8)]
            for file in files:
                file.write_bytes(file.name.encode())
            old = listing.PREVIOUS / "pl" / files[2].name
            old.parent.mkdir(parents=True)
            old.write_bytes(b"old")
            items = [shot(f, n) for n, f in enumerate(files)]
            items[2] = shot(old, 2)
            fresh = shot(files[2], 7)
            api = Mock()
            api.upload.return_value = fresh
            group = {"id": "set"}
            desired = items[:2] + [fresh] + items[3:]
            api.list.side_effect = [items, desired + [items[2]], desired]
            listing.upload_set(api, group, files)
            self.assertEqual(api.request.call_args_list[-1].args, ("DELETE", "/v1/appScreenshots/2"))
            self.assertEqual(api.request.call_args_list[0].args[0], "PATCH")

            api.reset_mock()
            api.list.side_effect = [items, items + [fresh]]
            with self.assertRaises(listing.StoreError):
                listing.upload_set(api, group, files)
            self.assertTrue(all(call.args[0] != "DELETE" for call in api.request.call_args_list))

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
