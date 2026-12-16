"""Offline tests of the exact Google Play test-track promotion requests."""

from contextlib import redirect_stdout
from hashlib import sha256
from io import StringIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, call, patch

import play
import tracks


def release(code, status="completed"):
    return {"versionCodes": [str(code)], "status": status, "name": "private@example.com"}


class TrackTests(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.bundle = Path(work.name) / "app.aab"
        self.bundle.write_bytes(b"signed")
        self.bundles = {"bundles": [{"versionCode": 52, "sha256": sha256(b"signed").hexdigest().upper()}]}
        self.rows = [{"track": "internal", "releases": [release(52)]},
                     {"track": "production", "releases": [release(16)]},
                     {"track": "alpha", "releases": [release(47)]},
                     {"track": "beta"}, {"track": "Testy zamknięte"}]
        self.log = StringIO()

    def inspect(self, response, *args, draft=False):
        self.api = Mock(side_effect=[{"id": "a"}, {"tracks": self.rows}, self.bundles, *response])
        with redirect_stdout(self.log):
            tracks.inspect_or_promote(self.api, self.bundle, *args, draft=draft)

    def test_inventory_is_discarded_and_contains_only_track_ids_status_and_codes(self):
        self.rows.append({"track": "private@example.com"})
        self.inspect([{}])
        self.assertIn("Ścieżka alpha — completed 47", self.log.getvalue())
        self.assertIn("Ścieżka beta — brak wydań", self.log.getvalue())
        self.assertNotIn("private@", self.log.getvalue())
        self.assertEqual(self.api.call_args_list, [
            call("POST", "edits", {}), call("GET", "edits/a/tracks"), call("GET", "edits/a/bundles"),
            call("DELETE", "edits/a")])

    def test_separate_android_changelog(self):
        root = self.bundle.parent
        folder = root / "shared" / "Releases"
        folder.mkdir(parents=True)
        entry = {"version": "2.0", "platforms": ["android"], "notes": {"pl": ["Tylko Android"]}}
        (folder / "2.0-android.json").write_text(json.dumps(entry))
        with patch.object(tracks, "BASE", root / "store" / "google"), patch.object(tracks, "LOCALES", ["pl-PL"]):
            self.assertEqual(tracks.release_notes("2.0"), [{"language": "pl-PL", "text": "• Tylko Android"}])

    def test_only_selected_track_changes_and_signed_bundle_is_not_uploaded_again(self):
        for target, path in (("alpha", "alpha"), ("beta", "beta"), ("Testy zamknięte", "Testy%20zamkni%C4%99te")):
            with self.subTest(target=target):
                saved = {"tracks": [self.rows[0], {"track": target, "releases": [release(52)]}]}
                self.inspect([{}, {}, {}, {"id": "b"}, saved, self.bundles, {}], target, "1.0.1")
                calls = self.api.call_args_list
                self.assertEqual(calls[3].args[:2], ("PUT", "edits/a/tracks/" + path))
                body = calls[3].args[2]
                self.assertEqual(body["track"], target)
                item, = body["releases"]
                self.assertEqual(item["status"], "completed")
                self.assertEqual(item["versionCodes"], ["52"])
                notes = {n["language"]: n["text"] for n in item["releaseNotes"]}
                self.assertEqual(set(notes), set(play.LOCALES))
                source = play.BASE.parents[1] / "shared" / "Releases" / "1.0.1.json"
                items = json.loads(source.read_text(encoding="utf-8"))["notes"]
                for locale in play.LOCALES:
                    expected = "\n".join("• " + line for line in items[locale.split("-")[0]])
                    self.assertEqual(notes[locale], expected)
                self.assertEqual(calls[4:], [
                    call("POST", "edits/a:validate", {}),
                    call("POST", "edits/a:commit", {}, query={"changesInReviewBehavior": "ERROR_IF_IN_REVIEW"}),
                    call("POST", "edits", {}), call("GET", "edits/b/tracks"), call("GET", "edits/b/bundles"),
                    call("DELETE", "edits/b")])

    def test_draft_keeps_test_release_and_never_asks_for_review(self):
        for target, existing in (("alpha", [release(47)]), ("beta", [])):
            with self.subTest(target=target):
                saved = {"tracks": [self.rows[0], {"track": target, "releases": [release(52, "draft"), *existing]}]}
                self.inspect([{}, {}, {}, {"id": "b"}, saved, self.bundles, {}], target, "1.0.1", draft=True)
                writes = [c for c in self.api.call_args_list if c.args[0] == "PUT"]
                self.assertEqual(len(writes), 1)
                self.assertEqual(writes[0].args[1], "edits/a/tracks/" + target)
                versions = writes[0].args[2]["releases"]
                self.assertEqual(versions[:-1], existing)
                self.assertEqual(versions[-1]["versionCodes"], ["52"])
                self.assertEqual(versions[-1]["status"], "draft")
                self.assertEqual(len(versions[-1]["releaseNotes"]), 23)
                self.api.assert_any_call("POST", "edits/a:commit", {}, query={
                    "changesInReviewBehavior": "ERROR_IF_IN_REVIEW", "changesNotSentForReview": "true"})
                self.api.assert_called_with("DELETE", "edits/b")

    def test_same_draft_is_a_noop_and_conflicting_draft_stops_publication(self):
        self.rows[2]["releases"].append(release(52, "draft"))
        self.inspect([{}], "alpha", "1.0.1", draft=True)
        self.assertEqual(len(self.api.call_args_list), 4)
        self.api.assert_called_with("DELETE", "edits/a")
        for target, draft in (("alpha", False), ("beta", True)):
            with self.assertRaisesRegex(ValueError, "pending"):
                self.inspect([{}], target, "1.0.1", draft=draft)
        self.rows[2]["releases"][-1] = release(51, "draft")
        with self.assertRaisesRegex(ValueError, "pending"):
            self.inspect([{}], "alpha", "1.0.1", draft=True)

    def test_draft_never_retries_with_review_or_accepts_an_unexpected_rollout(self):
        with self.assertRaisesRegex(RuntimeError, "changesNotSentForReview"):
            self.inspect([{}, {}, RuntimeError("changesNotSentForReview must not be set"), {}],
                         "alpha", "1.0.1", draft=True)
        self.assertEqual(sum(c.args[1].endswith(":commit") for c in self.api.call_args_list), 1)
        self.api.assert_called_with("DELETE", "edits/a")
        for result in ([release(52)], [release(52, "draft")]):
            saved = {"tracks": [self.rows[0], {"track": "alpha", "releases": result}]}
            with self.assertRaisesRegex(ValueError, "committed"):
                self.inspect([{}, {}, {}, {"id": "b"}, saved, self.bundles, {}], "alpha", "1.0.1", draft=True)

    def test_unsafe_targets_are_rejected_before_opening_an_edit(self):
        for name in ("", " production", "PRODUCTION", "Production", "internal", "wear:alpha", "wear_alpha",
                     "tv:production", "automotive:alpha", "Beta", "beta/../production", "beta%2F", "x\ny"):
            with self.subTest(track=name), self.assertRaises(ValueError):
                self.inspect([], name, "1.0.1")
            self.api.assert_not_called()

    def test_wrong_upload_or_inactive_internal_does_not_promote(self):
        self.bundle.write_bytes(b"different")
        with self.assertRaises(ValueError):
            self.inspect([{}], "alpha", "1.0.1")
        self.api.assert_called_with("DELETE", "edits/a")
        self.bundle.write_bytes(b"signed")
        for other in (release(52, "draft"), release(51), dict(release(52), versionCodes=["51", "52"])):
            self.rows[0]["releases"] = [other]
            with self.assertRaises(ValueError):
                self.inspect([{}], "alpha", "1.0.1")
            self.api.assert_called_with("DELETE", "edits/a")

    def test_idempotent_unknown_target_pending_changes_and_rollback(self):
        with self.assertRaises(ValueError):
            self.inspect([{}], "unknown", "1.0.1")
        self.rows[2]["releases"] = [release(52)]
        self.inspect([{}], "alpha", "1.0.1")
        self.assertEqual(len(self.api.call_args_list), 4)
        self.api.assert_called_with("DELETE", "edits/a")
        for previous in (release(53), release(51, "halted"), release(50, "inProgress"),
                         dict(release(47), countryTargeting={"countries": ["PL"]})):
            self.rows[2]["releases"] = [previous]
            with self.assertRaises(ValueError):
                self.inspect([{}], "alpha", "1.0.1")
            self.api.assert_called_with("DELETE", "edits/a")
        self.rows[1]["releases"].append(release(49, "draft"))
        with self.assertRaisesRegex(ValueError, "pending"):
            self.inspect([{}], "beta", "1.0.1")

    def test_review_conflict_discards_edit_without_retry_or_replacing_review(self):
        with self.assertRaisesRegex(RuntimeError, "review"):
            self.inspect([{}, {}, RuntimeError("in review"), {}], "alpha", "1.0.1")
        self.api.assert_called_with("DELETE", "edits/a")
        self.assertEqual(sum(c.args[1].endswith(":commit") for c in self.api.call_args_list), 1)

    def test_stale_readback_is_not_success(self):
        with self.assertRaisesRegex(ValueError, "committed"):
            self.inspect([{}, {}, {}, {"id": "b"}, {"tracks": self.rows}, self.bundles, {}], "alpha", "1.0.1")
        self.api.assert_called_with("DELETE", "edits/b")
