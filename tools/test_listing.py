#!/usr/bin/env python3
"""Kontrole treści i aktualizacji App Store Connect bez połączenia z Apple."""

from pathlib import Path
import struct
import tempfile
import sys
import unittest
from unittest.mock import Mock, patch

import store

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci" / "ios"))
import listing


class ListingTests(unittest.TestCase):
    def test_duo_only_export_and_existing_localizations(self):
        locales = {locale for group in store.STORE_LOCALES.values() for locale in group}
        api = Mock()
        api.app.return_value = {"id": "app"}
        version = {"id": "v", "attributes": {"versionString": "1.0", "appVersionState": "READY_FOR_REVIEW"}}
        existing = [{"id": name, "attributes": {"locale": name}} for name in sorted(locales)]
        api.list.side_effect = [[version], existing[:-1], [version], existing, [version], existing]
        with tempfile.TemporaryDirectory() as work, patch.object(store, "FASTLANE", work + "/fastlane"), \
                patch.object(store, "SHOTS", work + "/shots"), patch.object(listing, "EXPORT", Path(store.FASTLANE)), \
                patch.object(listing, "upload_jobs", return_value=0) as submit:
            for lang in store.STORE_LOCALES:
                for sub, width, height in [("", 1320, 2868), ("ipad", 2064, 2752), ("duo", 2853, 2007)]:
                    folder = Path(store.SHOTS, lang, sub)
                    folder.mkdir(parents=True)
                    header = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR" + struct.pack(">II", width, height) + b"\x08\x02"
                    for index in range(1, 8):
                        (folder / f"{index:02}-slide.png").write_bytes(header)
            store.command_export([])
            for name in locales:
                _, _, screens = listing.read_files(listing.EXPORT / "metadata" / name, False)
                self.assertEqual(set(screens), {"APP_IPHONE_67", "APP_IPAD_PRO_3GEN_129", "APP_IPHONE_DUO"})
            store.command_export(["--duo-only"])
            self.assertEqual([p.name for p in listing.EXPORT.iterdir()], ["screenshots-duo"])
            self.assertEqual(len(list(listing.EXPORT.rglob("*.png"))), 140)
            with self.assertRaises(listing.StoreError):
                listing.prepare(api, "1.0", duo_only=True)
            submit.assert_not_called()
            self.assertEqual(listing.prepare(api, "1.0", duo_only=True), 0)
            jobs = submit.call_args.args[0]
            self.assertEqual({name for name, _, _ in jobs}, locales)
            for name, item, screens in jobs:
                self.assertEqual(item["id"], name)
                self.assertEqual(list(screens), ["APP_IPHONE_DUO"])
                self.assertEqual(len(screens[listing.DUO]), 7)
            screens[listing.DUO][0].write_bytes(b"bad")
            with self.assertRaises(listing.StoreError):
                listing.prepare(api, "1.0", duo_only=True)
            submit.assert_called_once()
            api.patch.assert_not_called()
            api.create.assert_not_called()

    def test_duo_leaves_phone_tablet_and_legacy_migration_alone(self):
        api = Mock()
        group = {"id": "duo", "attributes": {"screenshotDisplayType": listing.DUO}}
        api.list.side_effect = [[{"attributes": {"screenshotDisplayType": "APP_IPHONE_67"}},
                                 {"attributes": {"screenshotDisplayType": "APP_IPAD_PRO_3GEN_129"}}],
                                [], [{"attributes": {"assetDeliveryState": {"state": "COMPLETE"}}}]]
        api.create.return_value = group
        localized = {"id": "pl"}
        with tempfile.TemporaryDirectory() as work, patch.object(listing.StoreAPI, "from_env", return_value=api), \
                patch.object(listing, "replace_reminders") as legacy:
            file = Path(work) / "03-reminders.png"
            file.write_bytes(b"duo")
            self.assertEqual(listing.upload_locale(("pl", localized, {listing.DUO: [file]})), [])
            legacy.assert_not_called()
            self.assertEqual(api.create.call_args_list[0].args, ("appScreenshotSets", {"screenshotDisplayType": listing.DUO}))
            self.assertEqual(api.create.call_args.kwargs["appScreenshotSet"], group)
            api.upload.assert_called_once_with(group, b"duo")
            api.request.assert_not_called()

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

    def test_texts_only_verifies_draft_without_touching_screens_and_links(self):
        api = Mock()
        api.app.return_value = {"id": "app", "attributes": {"primaryLocale": "pl"}}
        version = {"id": "v", "type": "appStoreVersions",
                   "attributes": {"versionString": "1.0", "appVersionState": "READY_FOR_REVIEW"}}
        info = {"id": "info", "type": "appInfos", "attributes": {"state": "READY_FOR_REVIEW"}}
        with tempfile.TemporaryDirectory() as work, patch.object(store, "FASTLANE", work + "/fastlane"), \
                patch.object(store, "SHOTS", work + "/empty"), patch.object(listing, "EXPORT", Path(store.FASTLANE)):
            store.command_export([])
            locales = [name for group in store.STORE_LOCALES.values() for name in group]
            current = [{"id": name, "attributes": {"locale": name}} for name in locales]
            api.list.side_effect = [[version], [info], current, current]
            api.patch.side_effect = lambda item, changes: {"attributes": changes}
            self.assertEqual(listing.prepare(api, "1.0", texts_only=True), 0)
            fields = [set(call.args[1]) for call in api.patch.call_args_list]
            self.assertEqual(fields.count({"name", "subtitle"}), len(locales))
            self.assertEqual(fields.count({"keywords", "description", "promotionalText"}), len(locales))
            self.assertEqual(len(fields), 2 * len(locales))
            api.create.assert_not_called()
            api.upload.assert_not_called()

    def test_promo_only_changes_one_field_and_reads_back(self):
        api = Mock()
        api.app.return_value = {"id": "app", "attributes": {"primaryLocale": "pl"}}
        version = {"id": "v", "attributes": {"versionString": "1.0", "appVersionState": "READY_FOR_REVIEW"}}
        info = {"attributes": {"state": "READY_FOR_REVIEW"}}
        current = [{"id": name, "attributes": {"locale": name, "description": "Ręczny opis",
                    "keywords": "ręczne", "promotionalText": name}} for name in ("pl", "en-GB", "en-US", "fr-FR")]
        updated = [{"id": "pl", "attributes": {**current[0]["attributes"], "promotionalText": "Nowy tekst"}}] + current[1:]
        with tempfile.TemporaryDirectory() as work, patch.object(listing, "EXPORT", Path(work)):
            for name in ("pl", "en-GB", "en-US"):
                folder = Path(work, "metadata", name)
                folder.mkdir(parents=True)
                (folder / "promotional_text.txt").write_text("Nowy tekst" if name == "pl" else name)
            api.list.side_effect = [[version], [info], current, updated, [version], [info], updated]
            self.assertEqual(listing.prepare(api, "1.0", promo_only=True), 0)
            self.assertEqual(listing.prepare(api, "1.0", promo_only=True), 0)
            api.patch.assert_called_once_with(current[0], {"promotionalText": "Nowy tekst"})
            self.assertEqual(api.list.call_args_list[3].args[0], "/v1/appStoreVersions/v/appStoreVersionLocalizations")
            api.create.assert_not_called()
            api.upload.assert_not_called()

    def test_promo_only_rejects_missing_or_ambiguous_locales_and_stale_readback(self):
        api = Mock()
        current = [{"attributes": {"locale": name}} for name in ("pl", "en-US")]
        with tempfile.TemporaryDirectory() as work:
            folders = [Path(work, name) for name in ("pl", "en-US")]
            for folder in folders:
                folder.mkdir()
                (folder / "promotional_text.txt").write_text("Nowy tekst")
            for incomplete in (current[:1], current + current[:1]):
                api.list.return_value = incomplete
                with self.assertRaises(listing.StoreError):
                    listing.update_promo(api, {"id": "v"}, folders)
            api.patch.assert_not_called()
            api.list.return_value = current
            with self.assertRaisesRegex(listing.StoreError, "nie potwierdziło"):
                listing.update_promo(api, {"id": "v"}, folders)
            self.assertEqual(api.patch.call_count, 2)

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
