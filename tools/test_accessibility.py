#!/usr/bin/env python3
"""Deklaracje dostępności. Testy na lokalnym odpowiedniku API Apple."""

from contextlib import redirect_stdout
from copy import deepcopy
import io
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci" / "ios"))
import accessibility as labels
from store_api import StoreAPI, StoreError

APP = {"type": "apps", "id": "app", "attributes": {"bundleId": "com.miho120.MyMultiParcels"}}
ROOT = "/v1/apps/app/"
PATH = "/v1/accessibilityDeclarations"
FEATURES = "dark,reduced-motion"
FLAGS = {"supportsDarkInterface": True, "supportsReducedMotion": True}


def record(family, state="DRAFT", **attrs):
    return {"type": "accessibilityDeclarations", "id": family + state,
            "attributes": {"deviceFamily": family, "state": state, **FLAGS, **attrs}}


class Apple:
    def __init__(self):
        self.items = []
        self.writes = []
        self.versions = []
        self.ignore = False
        self.fail_ipad = False
        self.on_read = None

    def request(self, method, path, params=None, body=None):
        if method == "GET":
            if path == "/v1/apps" and params == {"filter[bundleId]": APP["attributes"]["bundleId"]}:
                return 200, {"data": [APP]}
            if path == ROOT + "accessibilityDeclarations":
                if self.on_read:
                    self.on_read()
                return 200, {"data": deepcopy(self.items)}
            if path == ROOT + "appStoreVersions" and params == {"filter[platform]": "IOS"}:
                return 200, {"data": self.versions}
        if method == "POST" and path == PATH:
            data = body["data"]
            device = data["attributes"]["deviceFamily"]
            if self.fail_ipad and device == "IPAD":
                return 409, {"errors": [{"detail": "Locked"}]}
            self.writes.append(data)
            item = record(device)
            if not self.ignore:
                self.items.append(item)
            return 201, {"data": deepcopy(item)}
        if method == "PATCH" and path.startswith(PATH + "/"):
            item = next(i for i in self.items if path == PATH + "/" + i["id"])
            self.writes.append(body["data"])
            if not self.ignore:
                attrs = body["data"]["attributes"]
                if attrs.get("publish"):
                    item["attributes"]["state"] = "PUBLISHED"
                else:
                    item["attributes"].update(attrs)
            return 200, {"data": deepcopy(item)}
        raise AssertionError((method, path))


class AccessibilityTests(unittest.TestCase):
    def setUp(self):
        self.apple = Apple()
        self.api = StoreAPI(self.apple)
        self.output = io.StringIO()
        for context in (patch.dict(os.environ, APP_BUNDLE_ID=""), patch.object(labels.time, "sleep"),
                        redirect_stdout(self.output)):
            context.__enter__()
            self.addCleanup(context.__exit__, None, None, None)

    def test_default_reports_all_devices_without_writes(self):
        self.apple.items = [record("MAC", "PUBLISHED", supportsCaptions=True), record("IPHONE", "REPLACED")]
        labels.run(self.api)
        for text in ("MAC PUBLISHED", "captions", "IPHONE REPLACED", "IPAD", "IPHONE – brak"):
            self.assertIn(text, self.output.getvalue())
        self.assertEqual(self.apple.writes, [])

    def test_reject_unknown_flags_duplicates_empty_and_other_apps(self):
        for text in ("", "dark,", "dark, dark", "captions", "publish", "--mode=publish", "supportsVoiceover"):
            with self.subTest(text=text), self.assertRaises(StoreError):
                labels.run(self.api, "draft", text)
        with patch.dict(os.environ, APP_BUNDLE_ID="other"), self.assertRaises(StoreError):
            labels.run(self.api, "draft", FEATURES)
        with self.assertRaises(StoreError):
            labels.run(self.api, "other", FEATURES)
        self.assertEqual(self.apple.writes, [])

    def test_create_missing_drafts_only_and_repeat(self):
        self.apple.items = [record("MAC", "PUBLISHED"), record("IPAD", "REPLACED")]
        labels.run(self.api, "draft", "dark, reduced-motion")
        labels.run(self.api, "draft", FEATURES)
        self.assertEqual(self.apple.writes, [
            {"type": "accessibilityDeclarations", "attributes": {"deviceFamily": device, **FLAGS},
             "relationships": {"app": {"data": {"type": "apps", "id": "app"}}}}
            for device in ("IPHONE", "IPAD")])
        self.assertEqual(self.apple.items[0], record("MAC", "PUBLISHED"))

    def test_fill_empty_drafts_without_publishing_or_replacing(self):
        for device in labels.DEVICES:
            self.apple.items.append(record(device, supportsDarkInterface=False, supportsReducedMotion=None,
                                           supportsVoiceControl=False))
        labels.run(self.api, "draft", FEATURES)
        labels.run(self.api, "draft", FEATURES)
        self.assertEqual(self.apple.writes, [
            {"id": device + "DRAFT", "type": labels.KIND, "attributes": FLAGS} for device in labels.DEVICES
        ])
        for item in self.apple.items:
            self.assertEqual(item["attributes"]["state"], "DRAFT")
            self.assertIs(item["attributes"]["supportsVoiceControl"], False)

    def test_empty_published_record_or_partially_filled_draft_blocks_both(self):
        for state, dark in (("PUBLISHED", False), ("DRAFT", True)):
            self.apple.items = [
                record("IPHONE", supportsDarkInterface=False, supportsReducedMotion=False),
                record("IPAD", state, supportsDarkInterface=dark, supportsReducedMotion=False)
            ]
            with self.assertRaises(StoreError):
                labels.run(self.api, "draft", FEATURES)
        self.assertEqual(self.apple.writes, [])

    def test_replaced_empty_draft_aborts_before_patch(self):
        self.apple.items = [record("IPHONE", supportsDarkInterface=False, supportsReducedMotion=False)]
        def replace_id():
            self.apple.items[0]["id"] += "-new"
        self.apple.on_read = replace_id
        with self.assertRaises(StoreError):
            labels.run(self.api, "draft", FEATURES)
        self.assertEqual(self.apple.writes, [])

    def test_conflicts_abort_both_devices_before_write(self):
        for records in ([record("IPAD", supportsVoiceover=True)], [record("IPAD", "PUBLISHED", supportsDarkInterface=False)],
                        [record("IPAD"), record("IPAD", "PUBLISHED")], [record("IPAD", "UNKNOWN")]):
            self.apple.items = records
            with self.assertRaises(StoreError):
                labels.run(self.api, "draft", FEATURES)
        self.assertEqual(self.apple.writes, [])

    def test_no_blind_overwrite_after_concurrent_edit(self):
        def change():
            if self.apple.on_read == change:
                self.apple.on_read = lambda: self.apple.items.append(record("IPAD", supportsVoiceControl=True))
        self.apple.on_read = change
        with self.assertRaises(StoreError):
            labels.run(self.api, "draft", FEATURES)
        self.assertEqual(self.apple.writes, [])

    def test_resume_partial_without_duplicate(self):
        self.apple.fail_ipad = True
        with self.assertRaises(StoreError):
            labels.run(self.api, "draft", FEATURES)
        self.apple.fail_ipad = False
        labels.run(self.api, "draft", FEATURES)
        self.assertEqual([data["attributes"]["deviceFamily"] for data in self.apple.writes], ["IPHONE", "IPAD"])

    def test_never_retry_unconfirmed_write(self):
        self.apple.ignore = True
        with self.assertRaisesRegex(StoreError, "nie potwierdziło"):
            labels.run(self.api, "draft", FEATURES)
        self.assertEqual(len(self.apple.writes), 1)

    def test_publish_requires_both_drafts_and_live_version(self):
        self.apple.items = [record("IPHONE")]
        with self.assertRaisesRegex(StoreError, "szkic"):
            labels.run(self.api, "publish", FEATURES)
        self.apple.items.append(record("IPAD"))
        for state, available in (("READY_FOR_REVIEW", True), ("READY_FOR_DISTRIBUTION", False)):
            self.apple.versions = [{"attributes": {"platform": "IOS", "appVersionState": state, "downloadable": available}}]
            with self.assertRaisesRegex(StoreError, "wersji iOS"):
                labels.run(self.api, "publish", FEATURES)
        self.assertEqual(self.apple.writes, [])

    def test_publish_only_matching_existing_drafts(self):
        self.apple.versions = [{"attributes": {"platform": "IOS", "appVersionState": "READY_FOR_DISTRIBUTION",
                                              "downloadable": True}}]
        self.apple.items = [record("IPHONE", "PUBLISHED"), record("IPAD")]
        with self.assertRaises(StoreError):
            labels.run(self.api, "publish", "dark")
        labels.run(self.api, "publish", FEATURES)
        labels.run(self.api, "publish", FEATURES)
        self.assertEqual(self.apple.writes, [
            {"id": "IPADDRAFT", "type": "accessibilityDeclarations", "attributes": {"publish": True}}])


if __name__ == "__main__":
    unittest.main()
