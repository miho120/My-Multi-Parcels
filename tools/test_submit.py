"""Sprawdzenie zgłoszenia iOS na atrapie App Store Connect. Bez połączeń z Apple."""
from copy import deepcopy
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci" / "ios"))
import submit
from store_api import StoreAPI, StoreError, ref, resource

APP = "/v1/apps/" + submit.APP_ID
VERSION = "/v1/appStoreVersions/version"
REVIEW = "/v1/reviewSubmissions/review"
NUMBER = "1.2.3"
BUILD = "12345"


class Apple:
    def __init__(self):
        self.app = {"type": "apps", "id": submit.APP_ID, "attributes": {"bundleId": submit.BUNDLE}}
        self.version = {"type": "appStoreVersions", "id": "version", "attributes": {
            "versionString": NUMBER, "platform": "IOS", "releaseType": "MANUAL", "appVersionState": "READY_FOR_REVIEW"}}
        self.build = {"type": "builds", "id": "build", "attributes": {
            "version": BUILD, "processingState": "VALID", "buildAudienceType": "APP_STORE_ELIGIBLE", "expired": False}}
        self.review = {"type": "reviewSubmissions", "id": "review",
                       "attributes": {"platform": "IOS", "state": "READY_FOR_REVIEW", "submittedDate": None}}
        self.item = {"id": "item", **resource("reviewSubmissionItems", {"state": "READY_FOR_REVIEW"},
                                              {"appStoreVersion": self.version})}
        self.data = {
            "/v1/apps": [self.app],
            "/v1/territories": [{"type": "territories", "id": code} for code in ("POL", "DEU")],
            APP + "/appStoreVersions": [self.version, {"type": "appStoreVersions", "id": "previous",
                "attributes": {"versionString": "1.0", "platform": "IOS", "appVersionState": "READY_FOR_DISTRIBUTION"}}],
            APP + "/reviewSubmissions": [self.review, {"id": "withdrawn", "attributes": {"state": "COMPLETE"}}],
            VERSION + "/build": self.build,
            REVIEW + "/items": [self.item, {"id": "removed", "attributes": {"state": "REMOVED"}}],
        }
        self.writes = []
        self.after_mode = None
        self.ignore_submission = False
        self.lost_response = False

    def accept(self):
        self.version["attributes"].update(releaseType="AFTER_APPROVAL", appVersionState="WAITING_FOR_REVIEW")
        self.review["attributes"].update(state="WAITING_FOR_REVIEW", submittedDate="2026-01-01T10:00:00Z")

    def request(self, method, path, params=None, body=None):
        if method == "GET":
            if path == VERSION + "/appStoreVersionPhasedRelease" and path not in self.data:
                return 404, {}
            return 200, {"data": deepcopy(self.data[path])}
        if method != "PATCH":
            raise AssertionError((method, path))
        self.writes.append((path, body["data"]))
        if path == VERSION and body["data"] == {**ref(self.version), "attributes": {"releaseType": "AFTER_APPROVAL"}}:
            self.version["attributes"]["releaseType"] = "AFTER_APPROVAL"
            if self.after_mode:
                self.after_mode()
            return 200, {"data": deepcopy(self.version)}
        if path == REVIEW and body["data"] == {**ref(self.review), "attributes": {"submitted": True}}:
            if not self.ignore_submission:
                self.accept()
            if self.lost_response:
                return 0, {}
            return 200, {"data": deepcopy(self.review)}
        raise AssertionError((method, path, body))


class SubmitTests(unittest.TestCase):
    def setUp(self):
        self.apple = Apple()
        self.api = StoreAPI(self.apple)
        self.report = Mock()
        for guard in (patch.dict(os.environ, APP_BUNDLE_ID=submit.BUNDLE), patch.object(submit.time, "sleep"),
                      patch.object(submit.release.release_history, "installed_versions", return_value={"ios": NUMBER}),
                      patch.object(submit.release, "availability", return_value={"POL", "DEU"})):
            guard.start()
            self.addCleanup(guard.stop)

    def apply(self):
        submit.submit(self.api, self.report, NUMBER, BUILD, apply=True)

    def test_default_only_checks(self):
        submit.submit(self.api, self.report, NUMBER, BUILD)
        self.assertEqual(self.apple.writes, [])
        submit.release.availability.assert_called_once_with(self.api, self.apple.app)

    def test_release_and_submit_exact_version_only_once(self):
        self.apply()
        self.apply()
        self.assertEqual([url for url, _ in self.apple.writes], [VERSION, REVIEW])
        self.assertIn("WAITING_FOR_REVIEW", self.report.notice.call_args.args[0])

    def test_resume_after_automatic_release_enabled(self):
        self.apple.version["attributes"]["releaseType"] = "AFTER_APPROVAL"
        self.apply()
        self.assertEqual([url for url, _ in self.apple.writes], [REVIEW])

    def test_delayed_draft_and_release_type_only_retry_reads(self):
        attrs = self.apple.version["attributes"]
        attrs["appVersionState"] = "DEVELOPER_REJECTED"
        self.apple.after_mode = lambda: attrs.update(releaseType="MANUAL")

        def propagate(_):
            if self.apple.writes:
                attrs["releaseType"] = "AFTER_APPROVAL"
            else:
                attrs["appVersionState"] = "READY_FOR_REVIEW"

        submit.time.sleep.side_effect = propagate
        self.apply()
        self.assertEqual(submit.time.sleep.call_count, 2)
        self.assertEqual([url for url, _ in self.apple.writes], [VERSION, REVIEW])

    def test_changed_draft_while_waiting_fails_immediately(self):
        self.apple.version["attributes"]["appVersionState"] = "PREPARE_FOR_SUBMISSION"
        submit.time.sleep.side_effect = lambda _: self.apple.item.update(id="new")
        with self.assertRaises(StoreError):
            self.apply()
        submit.time.sleep.assert_called_once_with(5)
        self.assertEqual(self.apple.writes, [])

    def test_invalid_inputs_never_change_a_release(self):
        for number, build in [("1.2.2", BUILD), (NUMBER, "bad"), (NUMBER, "12346")]:
            with self.subTest(number=number, build=build), self.assertRaises(StoreError):
                submit.submit(self.api, self.report, number, build, apply=True)
        for target, key, value in [
                (self.apple.app, "id", "other"),
                (self.apple.build["attributes"], "processingState", "PROCESSING"),
                (self.apple.build["attributes"], "expired", True),
                (self.apple.build["attributes"], "buildAudienceType", "INTERNAL_ONLY"),
                (self.apple.version["attributes"], "platform", "MAC_OS"),
                (self.apple.version["attributes"], "appVersionState", "DEVELOPER_REJECTED"),
                (self.apple.version["attributes"], "releaseType", "SCHEDULED"),
                (self.apple.review["attributes"], "submittedDate", "2026-12-01"),
                (self.apple.review["attributes"], "state", "CANCELING"),
                (self.apple.item["attributes"], "state", "REJECTED"),
                (self.apple.item["relationships"], "subscriptionVersion", {"data": {"id": "other"}}),
                (self.apple.item["relationships"], "appStoreVersion", {"data": {"id": "other"}}),
                (self.apple.data, VERSION + "/appStoreVersionPhasedRelease", {"id": "phase"}),
                (os.environ, "APP_BUNDLE_ID", "other")]:
            with self.subTest(key=key, value=value), patch.dict(target, {key: value}), self.assertRaises(StoreError):
                self.apply()
        submit.release.availability.return_value = {"POL"}
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual(self.apple.writes, [])

    def test_ambiguous_submissions_are_never_sent(self):
        for url in (APP + "/appStoreVersions", APP + "/reviewSubmissions", REVIEW + "/items"):
            with self.subTest(url=url), patch.dict(self.apple.data, {url: self.apple.data[url] * 2}):
                with self.assertRaises(StoreError):
                    self.apply()
        self.assertEqual(self.apple.writes, [])

    def test_rereads_before_submit(self):
        for target, key, value in [
                (self.apple.build, "id", "swapped"), (self.apple.item, "id", "swapped"),
                (self.apple.version["attributes"], "releaseType", "MANUAL")]:
            saved = target[key]
            self.apple.after_mode = lambda: target.update({key: value})
            with self.subTest(key=key), self.assertRaises(StoreError):
                self.apply()
            target[key] = saved
            self.apple.version["attributes"]["releaseType"] = "MANUAL"
        self.assertEqual([url for url, _ in self.apple.writes], [VERSION] * 3)

    def test_lost_confirmation_read_back_without_resubmitting(self):
        self.apple.lost_response = True
        self.apply()
        self.assertEqual([url for url, _ in self.apple.writes], [VERSION, REVIEW])

    def test_unconfirmed_write_does_not_report_success(self):
        self.apple.ignore_submission = True
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual([url for url, _ in self.apple.writes], [VERSION, REVIEW])
        self.report.notice.assert_not_called()

    def test_already_in_review_or_live_is_read_only(self):
        self.apple.accept()
        self.apple.version["attributes"]["appVersionState"] = "IN_REVIEW"
        self.apple.review["attributes"]["state"] = "IN_REVIEW"
        self.apply()
        self.apple.version["attributes"]["appVersionState"] = "READY_FOR_DISTRIBUTION"
        self.apple.review["attributes"]["state"] = "COMPLETE"
        self.apply()
        self.assertEqual(self.apple.writes, [])

    def test_sent_manually_or_other_build_is_never_replaced(self):
        self.apple.accept()
        with patch.dict(self.apple.version["attributes"], releaseType="MANUAL"), self.assertRaises(StoreError):
            self.apply()
        with patch.dict(self.apple.build["attributes"], version="11111"), self.assertRaises(StoreError):
            self.apply()
        self.assertEqual(self.apple.writes, [])


if __name__ == "__main__":
    unittest.main()
