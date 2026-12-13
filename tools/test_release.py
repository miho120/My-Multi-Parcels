"""Przypisywanie builda i przygotowanie wersji bez wysyłania do recenzji."""
import io
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci" / "ios"))
import beta
import release as r
from store_api import StoreError

APP = {"type": "apps", "id": "1"}
VERSION = {"type": "appStoreVersions", "id": "2", "attributes": {"versionString": "1.0"}}
BUILD = {"type": "builds", "id": "3", "attributes": {"version": "123", "processingState": "VALID",
                                                     "expired": False, "usesNonExemptEncryption": False}}


PRICE = {"type": "appPricePoints", "id": "free", "attributes": {"customerPrice": "0.00"}}
SCHEDULE = {"data": {"type": "appPriceSchedules", "id": "schedule"}}
LOCAL = {"attributes": {"available": True},
         "relationships": {"territory": {"data": r.TERRITORY}, "appPricePoint": {"data": PRICE}}}


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.api = Mock()
        self.output = io.StringIO()
        self.report = r.asc.Report(self.output)

    def test_beta_preserves_notes_and_does_not_notify_or_invite(self):
        self.api.app.return_value = {**APP, "attributes": {}}
        self.api.request.return_value = {"data": {"attributes": {"internalBuildState": "IN_BETA_TESTING"}}}
        self.api.list.side_effect = [[BUILD], [{"attributes": {"isInternalGroup": True, "hasAccessToAllBuilds": True}}],
                                     [{"attributes": {"locale": "pl", "whatsNew": "Zachowaj tekst."}}]]
        beta.prepare(self.api, "1.0", "123", self.report)
        self.api.create.assert_called_once()
        self.assertEqual(self.api.create.call_args.args[0], "betaBuildLocalizations")
        self.assertEqual(self.api.create.call_args.args[1]["locale"], "en-US")
        self.assertEqual(self.api.create.call_args.kwargs, {"build": BUILD})
        self.assertIn("IN_BETA_TESTING", self.output.getvalue())
        self.api.patch.assert_not_called()
        self.assertEqual(self.api.request.call_args.args, ("GET", "/v1/builds/3/buildBetaDetail"))

    def test_beta_refuses_other_or_expired_build(self):
        self.api.app.return_value = {**APP, "attributes": {}}
        self.api.list.side_effect = [[BUILD], [{**BUILD, "attributes": {**BUILD["attributes"], "expired": True}}]]
        for number in ("124", "123"):
            with self.assertRaises(StoreError):
                beta.prepare(self.api, "1.0", number, self.report)
        self.api.patch.assert_not_called()
        self.api.create.assert_not_called()

    def test_exact_build_only(self):
        self.api.list.return_value = [BUILD]
        self.api.request.side_effect = [None, {"data": BUILD}]
        r.attach(self.api, APP, VERSION, "123", self.report)
        self.api.patch.assert_called_once_with(VERSION, build=BUILD)
        self.api.patch.reset_mock()
        with self.assertRaises(StoreError):
            r.attach(self.api, APP, VERSION, "124", self.report)
        self.api.patch.assert_not_called()

    @patch("release.time.sleep")
    def test_build_replacement_requires_readback(self, sleep):
        self.api.list.return_value = [BUILD]
        self.api.request.return_value = {"data": {"type": "builds", "id": "previous"}}
        with self.assertRaisesRegex(StoreError, "nie potwierdziło przypisania"):
            r.attach(self.api, APP, VERSION, "123", self.report)
        self.api.patch.assert_called_once_with(VERSION, build=BUILD)
        self.assertNotIn("Przypisano", self.output.getvalue())

    @patch.dict(os.environ, {}, clear=True)
    def test_contact_keeps_private_fields_and_notes(self):
        saved = {"attributes": {"notes": "Original", "contactFirstName": "Existing"}}
        beta = {"attributes": {"contactLastName": "Person", "contactPhone": "+1234567890"}}
        self.api.request.side_effect = [{"data": saved}, {"data": beta}]
        r.review(self.api, APP, VERSION, self.report)
        attrs = self.api.patch.call_args.args[1]
        self.assertNotIn("contactFirstName", attrs)
        self.assertEqual(attrs["contactPhone"], "+1234567890")
        self.assertNotIn("+1234567890", self.output.getvalue())
        self.assertTrue(attrs["notes"].startswith("Original"))
        self.assertFalse(self.report.errors)

    @patch.dict(os.environ, {}, clear=True)
    def test_saved_places_replace_only_previous_notes_in_existing_draft(self):
        saved = {"attributes": {"notes": f"Start\n{r.PREVIOUS_NOTES}\nEnd", "contactFirstName": "Existing",
                                "contactLastName": "Person", "contactPhone": "+1234567890",
                                "contactEmail": "manual@example.invalid", "demoAccountRequired": True}}
        self.api.request.side_effect = [{"data": saved}, None, {"data": saved}, None]
        r.review(self.api, APP, VERSION, self.report)
        new_notes = f"Start\n{r.NOTES}\nEnd"
        self.api.patch.assert_called_once_with(saved, {"notes": new_notes})
        self.assertIn("one named place", new_notes)
        self.assertIn("up to eight saved places", new_notes)
        self.assertIn("Pickup point reminders are always free", new_notes)
        self.assertIn("skip the Always option", new_notes)
        saved["attributes"]["notes"] = new_notes
        r.review(self.api, APP, VERSION, self.report)
        self.api.patch.assert_called_once()
        self.assertFalse(self.report.errors)

    @patch.dict(os.environ, {}, clear=True)
    def test_unchanged_review_notes_do_not_trigger_empty_patch(self):
        saved = {"attributes": {"notes": r.NOTES, "demoAccountRequired": False}}
        self.api.request.side_effect = [{"data": saved}, None]
        r.review(self.api, APP, VERSION, self.report)
        self.api.patch.assert_not_called()
        self.api.create.assert_not_called()
        self.assertEqual(len(self.report.errors), 3)

    def test_existing_availability_and_price_are_preserved(self):
        self.api.request.side_effect = [{"data": {"id": "1"}}, SCHEDULE]
        self.api.list.side_effect = [[LOCAL], [PRICE], [], [LOCAL]]
        r.availability(self.api, APP)
        r.free_download(self.api, APP)
        self.assertEqual([c.args[0] for c in self.api.request.call_args_list], ["GET", "GET"])

    def test_create_free_price_for_empty_schedule_and_verify(self):
        self.api.request.side_effect = [SCHEDULE, {}, SCHEDULE]
        self.api.list.side_effect = [[PRICE], [], [], [LOCAL], []]
        r.free_download(self.api, APP)
        self.assertEqual([c.args[0] for c in self.api.request.call_args_list], ["GET", "POST", "GET"])
        data = self.api.request.call_args_list[1].kwargs["body"]
        self.assertEqual(data["data"]["relationships"]["baseTerritory"]["data"], r.TERRITORY)
        self.assertEqual(data["included"][0]["relationships"]["appPricePoint"]["data"]["id"], "free")

    def test_no_overwrite_of_paid_schedule(self):
        paid = {**LOCAL, "relationships": {**LOCAL["relationships"], "appPricePoint": {"data": {"id": "paid"}}}}
        self.api.request.return_value = SCHEDULE
        self.api.list.side_effect = [[PRICE], [paid], []]
        with self.assertRaisesRegex(StoreError, "inny cennik"):
            r.free_download(self.api, APP)
        self.api.request.assert_called_once()

    def test_only_poland_available_on_first_setup(self):
        self.api.request.return_value = None
        self.api.list.return_value = [{"type": "territories", "id": code} for code in ("POL", "MDG", "USA")]
        r.availability(self.api, APP)
        body = self.api.request.call_args.kwargs["body"]
        self.assertEqual(len(body["included"]), 3)
        self.assertEqual([v["attributes"]["available"] for v in body["included"]], [True, False, False])

    def test_internal_build_cannot_ship(self):
        self.api.list.return_value = [{**BUILD, "attributes": {**BUILD["attributes"], "buildAudienceType": "INTERNAL_ONLY"}}]
        with self.assertRaisesRegex(StoreError, "wewnętrznych"):
            r.attach(self.api, APP, VERSION, "123", self.report)
        self.api.patch.assert_not_called()

    def test_no_paid_default(self):
        self.api.request.return_value = None
        self.api.list.return_value = [{"attributes": {"customerPrice": "0.99"}}]
        with self.assertRaises(StoreError):
            r.free_download(self.api, APP)
        self.api.request.assert_not_called()


if __name__ == "__main__":
    unittest.main()
