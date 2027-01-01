"""Wymiana kompilacji od wycofania po ponowne zgłoszenie, bez połączeń z Apple."""

from copy import deepcopy
from hashlib import sha256
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "ci" / "ios"), str(ROOT)]
import release
import replace
import submit
from store_api import StoreAPI, StoreError, ref, resource
from tools.test_submit import APP, BUILD, NUMBER, REVIEW, VERSION, Apple

NEW = "12346"
DRAFT = "/v1/reviewSubmissions/draft"
NOTES = "/appStoreVersionLocalizations"


class ReplacementApple(Apple):
    def __init__(self):
        super().__init__()
        self.accept()
        self.version["attributes"].update(releaseType="MANUAL", copyright="Home Labs")
        self.train = {"type": "preReleaseVersions", "id": "train", "attributes": {"platform": "IOS", "version": NUMBER}}
        self.new = {"id": "new", **resource("builds", dict(self.build["attributes"], version=NEW,
                     usesNonExemptEncryption=False), {"preReleaseVersion": self.train, "app": self.app})}
        self.draft = {"id": "draft", "type": "reviewSubmissions",
                      "attributes": {"state": submit.READY, "platform": "IOS"}}
        self.data.update({
            "/v1/builds": [self.new],
            "/v1/appStoreVersions/previous" + NOTES: [{"attributes": {"locale": "pl"}}],
            VERSION + NOTES: [{"attributes": {"locale": "pl", "whatsNew": "test"}}],
            APP + "/betaAppReviewDetail": None,
            VERSION + "/appStoreReviewDetail": {"attributes": {
                **dict.fromkeys(release.CONTACT, "test"), "contactEmail": "test@example.com",
                "notes": release.NOTES, "demoAccountRequired": False}},
            DRAFT + "/items": [],
        })
        self.cancel_status = 200
        self.cancel_wait = 1

    def finish_cancel(self):
        self.version["attributes"]["appVersionState"] = "DEVELOPER_REJECTED"
        self.review["attributes"]["state"] = "COMPLETE"

    def request(self, method, path, params=None, body=None):
        if method == "GET":
            if path == "/v1/builds":
                assert params["filter[app]"] == submit.APP_ID and params["filter[version]"] == NEW
                assert params["filter[preReleaseVersion.version]"] == NUMBER
                assert params["filter[preReleaseVersion.platform]"] == "IOS"
                return 200, {"data": deepcopy(self.data[path]), "included": [deepcopy(self.train)]}
            if path == APP + "/appStoreVersions" and self.review["attributes"]["state"] == "CANCELING":
                if self.cancel_wait == 0:
                    self.finish_cancel()
                self.cancel_wait -= 1
            if path == APP + "/reviewSubmissions" and params.get("filter[state]") == submit.READY:
                return 200, {"data": [deepcopy(x) for x in self.data[path] if x["attributes"]["state"] == submit.READY]}
            return super().request(method, path, params, body)
        data = body["data"]
        if method == "PATCH" and path == REVIEW and data == {**ref(self.review), "attributes": {"canceled": True}}:
            self.review["attributes"]["state"] = "CANCELING"
            self.writes.append((path, data))
            return self.cancel_status, {"data": deepcopy(self.review)}
        if method == "PATCH" and path == VERSION and data.get("relationships") == {"build": {"data": ref(self.new)}}:
            assert self.version["attributes"]["appVersionState"] in replace.EDITABLE
            self.version["attributes"].update(data.get("attributes", {}))
            assert self.version["attributes"]["versionString"] == self.train["attributes"]["version"]
            self.data[VERSION + "/build"] = self.new
            result = self.version
        elif method == "PATCH" and path == "/v1/appStoreVersionLocalizations/pl":
            result = self.data[VERSION + NOTES][0]
            result["attributes"].update(data["attributes"])
        elif method == "POST" and path == "/v1/reviewSubmissions":
            self.data[APP + "/reviewSubmissions"].append(self.draft)
            result = self.draft
        elif method == "POST" and path == "/v1/reviewSubmissionItems":
            assert data["relationships"]["reviewSubmission"]["data"] == ref(self.draft)
            result = {"id": "new-item", "type": "reviewSubmissionItems", "attributes": {"state": submit.READY},
                      "relationships": {"appStoreVersion": data["relationships"]["appStoreVersion"]}}
            self.data[DRAFT + "/items"].append(result)
            self.version["attributes"]["appVersionState"] = submit.READY
        elif method == "PATCH" and path == DRAFT and data == {**ref(self.draft), "attributes": {"submitted": True}}:
            self.draft["attributes"].update(state="WAITING_FOR_REVIEW", submittedDate="2026-02-01")
            self.version["attributes"]["appVersionState"] = "WAITING_FOR_REVIEW"
            result = self.draft
        else:
            return super().request(method, path, params, body)
        self.writes.append((path, data))
        return 200, {"data": deepcopy(result)}


class ReplacementTests(unittest.TestCase):
    def setUp(self):
        self.apple = ReplacementApple()
        self.api = StoreAPI(self.apple)
        self.report = Mock(errors=[])
        for guard in (patch.dict(os.environ, APP_BUNDLE_ID=submit.BUNDLE), patch.object(replace.time, "sleep"),
                      patch.object(release.release_history, "installed_versions", return_value={"ios": NUMBER}),
                      patch.object(release, "update_notes", return_value={"pl": "test"}),
                      patch.object(release, "availability", return_value={"POL", "DEU"})):
            guard.start()
            self.addCleanup(guard.stop)

    def apply(self):
        replace.replace(self.api, self.report, NUMBER, NEW, BUILD, apply=True)

    def test_preflight_has_no_side_effects(self):
        replace.replace(self.api, self.report, NUMBER, NEW, BUILD)
        self.assertEqual(self.apple.writes, [])

    def pending_update(self):
        self.apple.version["attributes"].update(versionString="1.2.2", releaseType=submit.AUTOMATIC)
        row = self.apple.data[VERSION + NOTES][0]
        row.update(id="pl", type="appStoreVersionLocalizations")
        row["attributes"]["whatsNew"] = "previous"
        return row["attributes"]

    def advance(self, *, apply=True):
        with patch.object(release, "catalog_notes", return_value={"pl": "previous"}):
            replace.replace(self.api, self.report, NUMBER, NEW, BUILD, previous_version="1.2.2", apply=apply)

    def test_move_review_to_newer_version_preserves_record_and_resumes(self):
        note = self.pending_update()
        self.advance(apply=False)
        self.assertEqual(self.apple.writes, [])
        self.advance()
        writes = list(self.apple.writes)
        self.assertEqual(writes[0][0], REVIEW)
        self.assertEqual(writes[1], (VERSION, {**ref(self.apple.version), "attributes": {"versionString": NUMBER},
                                              "relationships": {"build": {"data": ref(self.apple.new)}}}))
        self.assertEqual(writes[-1][0], DRAFT)
        self.assertEqual(note["whatsNew"], "test")
        self.assertEqual(self.apple.data[VERSION + "/build"], self.apple.new)
        self.assertEqual(self.apple.version["attributes"]["appVersionState"], "WAITING_FOR_REVIEW")
        self.advance()
        self.assertEqual(self.apple.writes, writes)

    def test_advance_requires_explicit_matching_source_and_automatic_release(self):
        note = self.pending_update()
        with self.assertRaises(StoreError):
            self.apply()
        for obj, key, wrong in (
            (self.apple.version["attributes"], "versionString", "1.2.1"),
            (self.apple.version["attributes"], "releaseType", "MANUAL"),
            (self.apple.version["attributes"], "appVersionState", "IN_REVIEW"),
            (self.apple.review["attributes"], "state", "IN_REVIEW"),
            (self.apple.version["attributes"], "versionString", NUMBER),
            (self.apple.build["attributes"], "version", "888"),
            (self.apple.new["attributes"], "buildAudienceType", "INTERNAL_ONLY"),
            (note, "whatsNew", "handwritten"),
        ):
            with self.subTest(key=key, value=wrong), patch.dict(obj, {key: wrong}), self.assertRaises(StoreError):
                self.advance()
        self.assertEqual(self.apple.writes, [])

    def test_advance_accepts_previously_submitted_notes_after_catalog_rewrite(self):
        old = "Previously submitted 1.0.2 notes"
        rewritten = "Rewritten catalog notes"
        note = self.pending_update()
        note["whatsNew"] = old
        with patch.object(release, "catalog_notes", return_value={"pl": rewritten}), \
                patch.dict(release.DRAFT_NOTES_SHA256, {"1.2.2": {"pl": sha256(old.encode()).hexdigest()}}):
            replace.replace(self.api, self.report, NUMBER, NEW, BUILD, previous_version="1.2.2")
            self.assertEqual(self.apple.writes, [])
            replace.replace(self.api, self.report, NUMBER, NEW, BUILD, previous_version="1.2.2", apply=True)
        self.assertEqual(note["whatsNew"], "test")
        self.assertEqual(self.apple.writes[-1][0], DRAFT)

        self.apple = ReplacementApple()
        self.api = StoreAPI(self.apple)
        note = self.pending_update()
        note["whatsNew"] = old + " (manual edit)"
        with patch.object(release, "catalog_notes", return_value={"pl": rewritten}), \
                patch.dict(release.DRAFT_NOTES_SHA256, {"1.2.2": {"pl": sha256(old.encode()).hexdigest()}}), \
                self.assertRaises(StoreError):
            replace.replace(self.api, self.report, NUMBER, NEW, BUILD, previous_version="1.2.2", apply=True)
        self.assertEqual(self.apple.writes, [])
        self.assertEqual(note["whatsNew"], old + " (manual edit)")

    def test_advance_rechecks_notes_after_cancellation(self):
        note = self.pending_update()
        finish = self.apple.finish_cancel

        def edit():
            finish()
            note["whatsNew"] = "handwritten"

        with patch.object(self.apple, "finish_cancel", side_effect=edit), self.assertRaises(StoreError):
            self.advance()
        self.assertEqual([url for url, _ in self.apple.writes], [REVIEW])
        self.assertEqual(note["whatsNew"], "handwritten")

    def test_resume_after_renumbering_does_not_cancel_or_change_version_twice(self):
        self.pending_update()
        with patch.object(release, "prepare_update", return_value=1), self.assertRaises(StoreError):
            self.advance()
        self.assertEqual([url for url, _ in self.apple.writes], [REVIEW, VERSION])
        self.advance()
        self.assertEqual(self.apple.writes[-1][0], DRAFT)
        self.assertEqual(sum(p in (REVIEW, VERSION) for p, _ in self.apple.writes), 2)

    def test_generated_draft_is_rechecked_after_withdrawal(self):
        old = "Previous generated text"
        row = self.apple.data[VERSION + NOTES][0]["attributes"]
        row["whatsNew"] = old
        finish = self.apple.finish_cancel

        def change_note():
            finish()
            row["whatsNew"] = old + " (manual edit)"

        with patch.dict(release.DRAFT_NOTES_SHA256, {NUMBER: {"pl": sha256(old.encode()).hexdigest()}}):
            replace.replace(self.api, self.report, NUMBER, NEW, BUILD)
            self.assertEqual(self.apple.writes, [])
            with patch.object(self.apple, "finish_cancel", side_effect=change_note), self.assertRaises(StoreError):
                self.apply()
        self.assertEqual(row["whatsNew"], old + " (manual edit)")
        self.assertEqual([url for url, _ in self.apple.writes], [REVIEW, VERSION])

    def test_cancel_once_wait_replace_submit_then_resume(self):
        self.apply()
        replace.time.sleep.assert_called_once_with(5)
        self.apply()
        self.assertEqual([url for url, _ in self.apple.writes], [
            REVIEW, VERSION, "/v1/reviewSubmissions", "/v1/reviewSubmissionItems", VERSION, DRAFT])
        self.assertEqual(self.apple.version["attributes"]["releaseType"], "AFTER_APPROVAL")
        self.assertEqual(self.apple.data[VERSION + "/build"], self.apple.new)
        self.assertIn("WAITING_FOR_REVIEW", self.report.notice.call_args.args[0])

    def test_in_review_lost_cancellation_response(self):
        self.apple.version["attributes"]["appVersionState"] = "IN_REVIEW"
        self.apple.review["attributes"]["state"] = "IN_REVIEW"
        self.apple.cancel_status = 0
        self.apply()
        self.assertEqual(sum(p == REVIEW for p, _ in self.apple.writes), 1)
        self.assertEqual(self.apple.writes[-1][0], DRAFT)

    def test_timeout_blocks_replacement(self):
        self.apple.cancel_wait = 100
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual([url for url, _ in self.apple.writes], [REVIEW])
        self.assertEqual(self.apple.data[VERSION + "/build"], self.apple.build)

    def test_resume_while_canceling_never_repeats_cancellation(self):
        self.apple.review["attributes"]["state"] = "CANCELING"
        self.apple.cancel_wait = 2
        self.apply()
        self.assertNotIn(REVIEW, [url for url, _ in self.apple.writes])
        self.assertEqual(self.apple.writes[-1][0], DRAFT)

    def test_apple_detaches_build_during_verified_withdrawal(self):
        finish = self.apple.finish_cancel

        def detach():
            finish()
            self.apple.data[VERSION + "/build"] = None

        with patch.object(self.apple, "finish_cancel", side_effect=detach):
            self.apply()
        self.assertEqual(self.apple.data[VERSION + "/build"], self.apple.new)
        self.assertEqual(self.apple.writes[-1][0], DRAFT)

    def test_cleared_build_before_start_or_on_other_state_is_not_touched(self):
        self.apple.data[VERSION + "/build"] = None
        with self.assertRaises(StoreError):
            self.apply()
        self.apple.finish_cancel()
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual(self.apple.writes, [])
        self.apple.accept()
        self.apple.data[VERSION + "/build"] = self.apple.build
        finish = self.apple.finish_cancel

        def detach():
            finish()
            self.apple.data[VERSION + "/build"] = None
            self.apple.version["attributes"]["appVersionState"] = "PREPARE_FOR_SUBMISSION"

        with patch.object(self.apple, "finish_cancel", side_effect=detach), self.assertRaises(StoreError):
            self.apply()
        self.assertEqual([url for url, _ in self.apple.writes], [REVIEW])

    def test_editable_with_old_or_new_build_never_withdraws(self):
        for new in (False, True):
            self.apple = ReplacementApple()
            self.api = StoreAPI(self.apple)
            self.apple.finish_cancel()
            if new:
                self.apple.data[VERSION + "/build"] = self.apple.new
            self.apply()
            self.assertNotIn(REVIEW, [url for url, _ in self.apple.writes])
            self.assertEqual(self.apple.writes[-1][0], DRAFT)

    def test_incorrect_or_unconfirmed_replacement_keeps_old_review(self):
        for build, old in [(BUILD, BUILD), ("123", BUILD), (NEW, "100"), (NEW, "bad")]:
            with self.subTest(build=build, previous=old), self.assertRaises(StoreError):
                replace.replace(self.api, self.report, NUMBER, build, old, apply=True)
        a = self.apple
        for target, key, value in [
                (a.data, "/v1/builds", []), (a.data, "/v1/builds", [a.new, a.new]),
                (a.new["attributes"], "version", "999"), (a.new["attributes"], "processingState", "PROCESSING"),
                (a.new["attributes"], "expired", True), (a.new["attributes"], "buildAudienceType", "INTERNAL_ONLY"),
                (a.new["attributes"], "buildAudienceType", None), (a.train["attributes"], "version", "1.2.2"),
                (a.train["attributes"], "platform", "MAC_OS"), (a.new["relationships"], "app", {"data": None}),
                (a.data, APP + "/reviewSubmissions", [a.review, a.draft]), (a.data, REVIEW + "/items", [a.item] * 2),
                (a.item["relationships"], "appStoreVersion", {"data": {"id": "other"}}),
                (a.data, VERSION + "/appStoreVersionPhasedRelease", {"id": "phase"}),
                (a.review["attributes"], "submittedDate", None), (a.review["attributes"], "state", "UNRESOLVED_ISSUES"),
                (a.version["attributes"], "appVersionState", "PENDING_DEVELOPER_RELEASE"),
                (a.data[VERSION + NOTES][0]["attributes"], "whatsNew", "handwritten"),
                (a.build["attributes"], "version", "999"), (os.environ, "APP_BUNDLE_ID", "other")]:
            with self.subTest(key=key, val=value), patch.dict(target, {key: value}), self.assertRaises(StoreError):
                self.apply()
        release.update_notes.side_effect = StoreError("missing notes")
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual(a.writes, [])

    def test_unrelated_editable_build_blocked(self):
        self.apple.finish_cancel()
        self.apple.build["attributes"]["version"] = "987"
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual(self.apple.writes, [])

    def test_failed_preparation_does_not_submit_and_can_resume(self):
        with patch.object(release, "prepare_update", return_value=1), self.assertRaises(StoreError):
            self.apply()
        self.assertEqual([url for url, _ in self.apple.writes], [REVIEW])
        self.apply()
        self.assertEqual(self.apple.writes[-1][0], DRAFT)


if __name__ == "__main__":
    unittest.main()
