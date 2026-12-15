"""Przypisywanie builda i przygotowanie wersji bez wysyłania do recenzji."""
import io
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci" / "ios"))
import beta
import release as r
import testflight_plan
from store_api import StoreError

APP = {"type": "apps", "id": "1"}
VERSION = {"type": "appStoreVersions", "id": "2", "attributes": {"versionString": "1.0"}}
BUILD = {"type": "builds", "id": "3", "attributes": {"version": "123", "processingState": "VALID",
                                                     "expired": False, "usesNonExemptEncryption": False}}


PRICE = {"type": "appPricePoints", "id": "free", "attributes": {"customerPrice": "0.00"}}
SCHEDULE = {"data": {"type": "appPriceSchedules", "id": "schedule"}}
LOCAL = {"attributes": {"available": True},
         "relationships": {"territory": {"data": r.TERRITORY}, "appPricePoint": {"data": PRICE}}}


class TestFlightPlanTests(unittest.TestCase):
    main = {"ref": "refs/heads/main", "head_commit": {"message": "Zwykły merge"}}

    def test_push_uses_all_commits_and_only_build_inputs(self):
        with tempfile.TemporaryDirectory() as repo:
            def git(*args):
                return subprocess.check_output(["git", "-C", repo, *args], text=True).strip()

            def commit(path):
                file = Path(repo, path)
                file.parent.mkdir(parents=True, exist_ok=True)
                file.touch()
                git("add", path)
                git("-c", "user.name=CI", "-c", "user.email=ci@example.org", "commit", "-qm", "test")
                return git("rev-parse", "HEAD")

            git("init", "-q")
            before = commit("README.md")
            android = commit("android/app/build.gradle.kts")
            tests = commit("shared/ParcelKit/Tests/Tests.swift")
            widget = commit("ios/Widget/Widget.swift")
            docs = commit("docs/App.md")
            core = commit("shared/ParcelKit/Sources/Example.swift")
            previous = os.getcwd()
            try:
                os.chdir(repo)
                for start, end, expected in [(before, android, "skip"), (android, tests, "skip"),
                                             (tests, docs, "testing"), (widget, docs, "skip"), (docs, core, "testing")]:
                    event = dict(self.main, before=start, after=end)
                    self.assertEqual(testflight_plan.plan("push", event), expected)
                event = dict(self.main, before=before, after=core, head_commit={"message": "[distribution]"})
                self.assertEqual(testflight_plan.plan("push", event), "testing")
            finally:
                os.chdir(previous)

    def test_manual_modes_and_explicit_drafts(self):
        for mode, expected in [("store", "update"), ("upload", "testing"), ("check", "check"), ("crashes", "skip")]:
            event = dict(self.main, inputs={"mode": mode})
            self.assertEqual(testflight_plan.plan("workflow_dispatch", event), expected)
        for message, expected in [("[testflight]", "testing"), ("[testflight] [distribution]", "all"),
                                  ("[testflight] [distribution] [refresh]", "refresh")]:
            event = dict(self.main, head_commit={"message": message})
            self.assertEqual(testflight_plan.plan("push", event), expected)
            self.assertEqual(testflight_plan.plan("push", dict(event, ref="refs/heads/feature")), "skip")
            self.assertEqual(testflight_plan.plan("pull_request", event), "skip")


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.api = Mock()
        self.output = io.StringIO()
        self.report = r.asc.Report(self.output)

    def test_update_creates_only_a_manual_version_or_reuses_the_existing_one(self):
        live = {**VERSION, "attributes": {"versionString": "1.0", "appVersionState": "READY_FOR_DISTRIBUTION"}}
        new = {"type": "appStoreVersions", "id": "4", "attributes": {
            "versionString": "1.0.1", "appVersionState": "PREPARE_FOR_SUBMISSION"}}
        self.api.list.return_value = [live]
        self.api.create.return_value = new
        self.assertEqual(r.version_for_update(self.api, APP, "1.0.1"), (new, live))
        self.api.create.assert_called_once_with("appStoreVersions", {
            "platform": "IOS", "versionString": "1.0.1", "releaseType": "MANUAL"}, app=APP)
        self.api.create.reset_mock()
        for state in ("PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "DEVELOPER_REJECTED"):
            new["attributes"]["appVersionState"] = state
            with self.subTest(state=state):
                self.api.list.return_value = [new, live]
                self.assertEqual(r.version_for_update(self.api, APP, "1.0.1"), (new, live))
                for number in ("1.0", "1.0.0", "0.9", "1.1"):
                    with self.assertRaises(StoreError):
                        r.version_for_update(self.api, APP, number)
                self.api.list.return_value = [new, live, {**new, "id": "5"}]
                with self.assertRaises(StoreError):
                    r.version_for_update(self.api, APP, "1.0.1")
        self.api.list.return_value = [new, live]
        for state in ("WAITING_FOR_REVIEW", "IN_REVIEW", "REJECTED", "METADATA_REJECTED",
                      "INVALID_BINARY", "PENDING_DEVELOPER_RELEASE"):
            new["attributes"]["appVersionState"] = state
            with self.subTest(state=state), self.assertRaises(StoreError):
                r.version_for_update(self.api, APP, "1.0.1")
        self.api.create.assert_not_called()
        self.api.patch.assert_not_called()

    def test_update_changes_only_whats_new_and_checks_the_readback(self):
        def localized(text):
            return {"type": "appStoreVersionLocalizations", "id": "5",
                    "attributes": {"locale": "pl", "description": "Original", "whatsNew": text}}
        existing, saved = localized("Old"), localized("New")
        self.api.list.side_effect = [[existing], [existing], [saved]]
        r.write_notes(self.api, VERSION, VERSION, {"pl": "New"}, self.report)
        self.api.patch.assert_called_once_with(existing, {"whatsNew": "New"})
        self.api.patch.reset_mock()
        self.api.list.side_effect = [[existing], [localized("Manual")]]
        with self.assertRaises(StoreError):
            r.write_notes(self.api, VERSION, VERSION, {"pl": "New"}, self.report)
        self.api.patch.assert_not_called()
        self.api.list.side_effect = [[existing], [existing], [existing]]
        with self.assertRaises(StoreError):
            r.write_notes(self.api, VERSION, VERSION, {"pl": "New"}, self.report)

    def test_update_never_attaches_an_internal_only_build(self):
        self.api.list.return_value = [{**BUILD, "attributes": {
            **BUILD["attributes"], "buildAudienceType": "INTERNAL_ONLY"}}]
        with self.assertRaises(StoreError):
            r.attach(self.api, APP, VERSION, "123", self.report)
        self.api.patch.assert_not_called()
        self.api.create.assert_not_called()

    def test_update_drafts_only_the_checked_version_and_never_submits(self):
        new = {**VERSION, "id": "7", "attributes": {"versionString": "1.0.1",
                                                    "appVersionState": "PREPARE_FOR_SUBMISSION"}}
        item = {"attributes": {"state": "READY_FOR_REVIEW"},
                "relationships": {"appStoreVersion": {"data": r.ref(new)}}}
        submission = {"type": "reviewSubmissions", "id": "6"}
        self.api.request.return_value = {"data": BUILD}
        self.api.list.side_effect = [[], [], [item]]
        self.api.create.side_effect = [submission, item]
        with (patch.object(r, "update_notes", return_value={"pl": "New"}),
              patch.object(r, "version_for_update", return_value=(new, VERSION)),
              patch.object(r, "attach"), patch.object(r, "write_notes"), patch.object(r, "review")):
            self.assertEqual(r.prepare_update(self.api, APP, "1.0.1", "123", self.report), 0)
        self.assertEqual(len(self.api.create.call_args_list), 2)
        self.api.create.assert_called_with("reviewSubmissionItems", reviewSubmission=submission,
                                           appStoreVersion=new)
        self.api.patch.assert_called_once()
        self.assertEqual(self.api.patch.call_args.args[0], new)
        self.assertEqual(set(self.api.patch.call_args.args[1]), {"copyright"})
        self.assertIn("READY_FOR_REVIEW", self.output.getvalue())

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

    @patch("beta.time.sleep")
    def test_beta_waits_for_exact_internal_build_without_attaching_to_store(self, sleep):
        ready = {**BUILD, "attributes": {**BUILD["attributes"], "buildAudienceType": "INTERNAL_ONLY"}}
        processing = {**BUILD, "attributes": {**BUILD["attributes"], "processingState": "PROCESSING"}}
        self.api.list.side_effect = [[], [processing], [ready]]
        result = beta.find_build(self.api, APP, "1.0", "123", self.report, wait=True)
        self.assertEqual(result, ready)
        self.assertEqual(sleep.call_count, 2)
        self.api.patch.assert_not_called()
        self.api.create.assert_not_called()

    @patch("beta.time.sleep")
    def test_beta_does_not_retry_rejected_or_ambiguous_builds(self, sleep):
        rejected = {**BUILD, "attributes": {**BUILD["attributes"], "processingState": "INVALID"}}
        for result in ([rejected], [BUILD, BUILD]):
            self.api.list.return_value = result
            with self.assertRaises(StoreError):
                beta.find_build(self.api, APP, "1.0", "123", self.report, wait=True)
        sleep.assert_not_called()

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
