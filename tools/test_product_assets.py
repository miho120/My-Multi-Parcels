#!/usr/bin/env python3
"""Testy nagłówka i wyników wyszukiwania bez konta Apple, sieci i Pillow."""

from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci" / "ios"))
import product_assets as assets  # noqa: E402
from store_api import StoreAPI, StoreError, ref  # noqa: E402

APP = {"type": "apps", "id": "app"}
LIBRARY = {"type": "appAssetLibraries", "id": "library"}
PL = {"type": "appStoreVersionLocalizations", "id": "pl", "attributes": {"locale": "pl"}}
EN = {"type": "appStoreVersionLocalizations", "id": "en", "attributes": {"locale": "en-GB"}}


def png(width, height, colour=2, fill=0):
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))

    header = struct.pack(">IIBBBBB", width, height, 8, colour, 0, 0, 0)
    line = b"\x00" + bytes([fill]) * width * (4 if colour == 6 else 3)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(line * height, 1)) + chunk(b"IEND", b""))


class Library:
    def __init__(self):
        self.images = {}
        self.slots = {"pl": [], "en": []}
        self.writes = []
        self.after_upload = "PREPARE_FOR_SUBMISSION"
        self.conflict = False
        self.atomic = True
        self.fail_assignment = False
        self.version_state = "READY_FOR_REVIEW"

    def request(self, method, path, params=None, body=None):
        if method == "GET":
            if path == "/v1/apps/app/assetLibrary":
                return 200, {"data": LIBRARY}
            if path == "/v1/appAssetLibraries/library/images":
                return 200, {"data": list(self.images.values())}
            if path.startswith("/v1/appStoreVersionLocalizations/") and path.endswith("/placements"):
                return 200, {"data": self.slots[path.split("/")[3]]}
            if path.startswith("/v1/appStoreVersionLocalizations/"):
                loc = {"pl": PL, "en": EN}[path.split("/")[3]]
                return 200, {"data": loc, "included": [{"type": "appStoreVersions", "id": "v",
                             "attributes": {"appVersionState": self.version_state, "platform": "IOS"}}]}
            if path.startswith("/v1/appAssetLibraryImages/"):
                image = self.images[path.split("/")[-1]]
                if image["attributes"]["state"] == "UPLOAD_COMPLETE":
                    image["attributes"]["state"] = "PREPARE_FOR_SUBMISSION"
                return 200, {"data": image}

        self.writes.append((method, path))
        if method == "DELETE" and path.startswith("/v1/appAssetLibraryPlacements/"):
            for entries in self.slots.values():
                for entry in entries:
                    if path == "/v1/appAssetLibraryPlacements/" + entry["id"]:
                        entries.remove(entry)
                        return 204, None
            raise AssertionError("Nieznane przypisanie.")
        data = body["data"]
        if method == "POST" and path == "/v1/appAssetLibraryImages":
            assert data["relationships"]["assetLibrary"]["data"] == LIBRARY
            assert data["attributes"]["category"] == "CREATIVE_ASSETS"
            ident = str(len(self.images) + 1)
            attrs = data["attributes"].copy()
            attrs.update(state="AWAITING_UPLOAD", uploadOperations=[
                {"method": "PUT", "url": "https://example.test/temporary", "offset": 0, "length": attrs["fileSize"]}
            ])
            self.images[ident] = {"id": ident, "type": data["type"], "attributes": attrs}
            return 201, {"data": self.images[ident]}
        if method == "PATCH" and path.startswith("/v1/appAssetLibraryImages/"):
            assert data["attributes"] == {"uploaded": True}
            image = self.images[data["id"]]
            image["attributes"]["state"] = self.after_upload
            return 200, {"data": image}
        if method == "POST" and path == "/v1/appAssetLibraryPlacements":
            assert data["attributes"]["placementGroup"] == "DEFAULT_PROFILE"
            locale = data["relationships"]["appStoreVersionLocalization"]["data"]["id"]
            original = data["relationships"].pop("placementToSwapOut", {}).get("data")
            if original:
                if not self.atomic:
                    return 400, {"errors": [{"detail": "Unknown relationship 'placementToSwapOut'"}]}
                previous = next(p for p in self.slots[locale] if ref(p) == original)
                assert previous["attributes"]["placementType"] == data["attributes"]["placementType"]
                self.slots[locale].remove(previous)
            elif self.fail_assignment:
                self.fail_assignment = False
                return 422, {"errors": [{"detail": "Cannot assign image"}]}
            placement = {"id": str(len(self.writes)), **data}
            placement["attributes"].update(mediaType="IMAGE", state="PARENT_READY_FOR_REVIEW")
            self.slots[locale].append(placement)
            if self.conflict:
                return 409, {}
            return 201, {"data": placement}
        raise AssertionError((method, path))


class ProductAssetsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.folder = Path(temp.name)
        cls.header = cls.folder / "header.png"
        cls.header.write_bytes(png(3840, 1646))
        cls.search = cls.folder / "search.png"
        cls.search.write_bytes(png(1920, 1280))
        cls.other = cls.folder / "search-en.png"
        cls.other.write_bytes(png(1920, 1280, fill=1))

    def setUp(self):
        self.apple = Library()
        self.api = StoreAPI(self.apple)
        self.rows = [(PL, assets.HEADER, assets.PROFILE, self.header), (PL, assets.SEARCH, None, self.search),
                     (EN, assets.HEADER, assets.PROFILE, self.header), (EN, assets.SEARCH, None, self.other)]
        self.put = self.enterContext(patch("store_api.urllib.request.urlopen"))
        self.put.return_value.__enter__.return_value.status = 200
        self.enterContext(patch("product_assets.time.sleep"))

    def test_production_set_for_existing_draft_only(self):
        api = Mock()
        api.app.return_value = APP
        version = {"id": "v", "attributes": {"versionString": "1.0", "appVersionState": "READY_FOR_REVIEW"}}
        rows = [dict(PL, id=locale, attributes={"locale": locale})
                for group in assets.STORE_LOCALES.values() for locale in group]
        api.list.side_effect = [[version], rows[:-1], [version], rows]
        with patch.object(assets, "apply", return_value=40) as apply:
            with self.assertRaises(StoreError):
                assets.prepare(api, "1.0")
            apply.assert_not_called()
            self.assertEqual(assets.prepare(api, "1.0"), 40)
        placements = apply.call_args.args[2]
        self.assertEqual(len(placements), 40)
        self.assertEqual(len({file for _, _, _, file in placements}), 20)
        for _, kind, _, file in placements:
            assets._check_size(kind, assets._artwork(file)[2])

    def test_share_one_header_across_locales_and_resume(self):
        self.apple.after_upload = "UPLOAD_COMPLETE"
        self.assertEqual(assets.apply(self.api, APP, self.rows), 4)
        self.assertEqual(self.put.call_count, 3)
        self.assertEqual(len(self.apple.images), 3)
        self.assertEqual(self.apple.slots["pl"][0]["relationships"]["image"]["data"], ref(self.apple.images["1"]))
        self.assertEqual(self.apple.slots["en"][0]["relationships"]["image"]["data"], ref(self.apple.images["1"]))
        self.apple.writes.clear()
        self.assertEqual(assets.apply(self.api, APP, self.rows), 4)
        self.assertEqual(self.apple.writes, [])

    def test_preserve_manual_artwork_before_any_write(self):
        assets.apply(self.api, APP, self.rows[-1:])
        self.apple.writes.clear()
        self.rows[-1] = (EN, assets.SEARCH, None, self.search)
        with self.assertRaisesRegex(StoreError, "inny materiał"):
            assets.apply(self.api, APP, self.rows)
        self.assertEqual(self.apple.writes, [])

    def previous(self, loc=PL, kind=assets.SEARCH, key="pl"):
        attrs = assets._metadata(*assets.PREVIOUS[key])
        image = {"id": "old-" + key, "type": assets.IMAGES, "attributes": dict(attrs, state="READY_FOR_REVIEW")}
        self.apple.images[image["id"]] = image
        row = {"type": assets.PLACEMENTS, "id": f"old-{loc['id']}-{kind}",
               "attributes": {"placementType": kind, "placementGroup": assets.PROFILE,
                              "mediaType": "IMAGE", "state": "PARENT_READY_FOR_REVIEW"},
               "relationships": {"image": {"data": ref(image)}}}
        self.apple.slots[loc["id"]].append(row)
        return row

    def test_atomic_swap_verified_per_locale_and_shared_header(self):
        for loc, lang in [(PL, "pl"), (EN, "en")]:
            self.previous(loc, assets.HEADER, "header")
            self.previous(loc, assets.SEARCH, lang)
        self.assertEqual(assets.apply(self.api, APP, self.rows), 4)
        self.assertEqual(len(self.apple.images), 6)
        self.assertFalse(any(m == "DELETE" for m, _ in self.apple.writes))
        self.assertEqual(self.apple.writes[-4:], [("POST", "/v1/appAssetLibraryPlacements")] * 4)
        self.apple.writes.clear()
        self.assertEqual(assets.apply(self.api, APP, self.rows), 4)
        self.assertEqual(self.apple.writes, [])

    def test_refuse_previous_artwork_for_another_locale(self):
        self.previous(key="en")
        with self.assertRaises(StoreError):
            assets.apply(self.api, APP, self.rows)
        self.assertEqual(self.apple.writes, [])

    def test_no_swap_if_draft_no_longer_editable(self):
        original = self.previous()
        self.apple.version_state = "IN_REVIEW"
        with self.assertRaisesRegex(StoreError, "szkicu"):
            assets.apply(self.api, APP, self.rows[1:2])
        self.assertEqual(self.apple.slots["pl"], [original])
        self.assertFalse(any("Placements" in path for _, path in self.apple.writes))

    def test_unsupported_swap_restores_previous_placement_if_assignment_fails(self):
        original = self.previous()
        self.apple.atomic = False
        self.apple.fail_assignment = True
        with self.assertRaisesRegex(StoreError, "Przywrócono"):
            assets.apply(self.api, APP, self.rows[1:2])
        self.assertEqual([path for method, path in self.apple.writes if method == "DELETE"],
                         ["/v1/appAssetLibraryPlacements/" + original["id"]])
        self.assertEqual(self.apple.slots["pl"][0]["relationships"]["image"], original["relationships"]["image"])
        self.assertEqual(assets.apply(self.api, APP, self.rows[1:2]), 1)
        self.assertEqual(len(self.apple.images), 2)

    def test_file_validation_before_upload(self):
        invalid = self.folder / "invalid.png"
        for content in [png(3840, 1646, 6), png(100, 100), self.header.read_bytes()[:-2]]:
            invalid.write_bytes(content)
            with self.assertRaises(StoreError):
                assets.apply(self.api, APP, self.rows + [({"type": PL["type"], "id": "fr"}, assets.HEADER, None, invalid)])
        self.assertEqual(self.apple.writes, [])

    def test_refuse_processing_failure(self):
        self.apple.after_upload = "FAILED"
        with self.assertRaisesRegex(StoreError, "FAILED"):
            assets.apply(self.api, APP, self.rows)
        self.assertFalse(any(self.apple.slots.values()))

    def test_read_back_conflict_and_reject_failed_placement(self):
        self.apple.conflict = True
        self.assertEqual(assets.apply(self.api, APP, self.rows[:1]), 1)
        self.apple.slots["pl"][0]["attributes"]["state"] = "FAILED"
        with self.assertRaisesRegex(StoreError, "FAILED"):
            assets.apply(self.api, APP, self.rows)


if __name__ == "__main__":
    unittest.main()
