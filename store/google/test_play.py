"""Offline checks for the exact Play operations used by CI. No Google credentials needed."""

from copy import deepcopy
import csv
from datetime import datetime, timezone
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, call, patch
from zipfile import ZipFile

import catalog
import data_safety
import play


@patch("catalog.print", new=lambda *args: None)
class PriceTests(unittest.TestCase):
    def setUp(self):
        self.launch = datetime(2027, 1, 31, 22, 59, tzinfo=timezone.utc)
        self.standard = datetime(2027, 1, 31, 23, 0, tzinfo=timezone.utc)
        self.plans = [dict(catalog.plan(k, False), state="ACTIVE") for k in catalog.PLANS]

    def test_exact_warsaw_cutoff_and_preserved_settings(self):
        self.plans[0]["autoRenewingBasePlanType"]["gracePeriodDuration"] = "P3D"
        api = Mock()
        catalog.configure(api, {}, prices_only=True, now=self.launch)
        api.assert_not_called()
        api.side_effect = [
            {"basePlans": self.plans},
            {"regionVersion": {"version": "2026/01"}},
            {"basePlans": [dict(catalog.plan(k, True), state="ACTIVE") for k in catalog.PLANS]},
        ]
        catalog.configure(api, {}, prices_only=True, now=self.standard)
        self.assertEqual(len(api.mock_calls), 3)
        method, path, body = api.call_args.args
        self.assertEqual((method, path), ("PATCH", "subscriptions/multiparcels_pro"))
        self.assertEqual(api.call_args.kwargs["query"], {"updateMask": "basePlans", "regionsVersion.version": "2026/01"})
        self.assertEqual([p["regionalConfigs"][0]["price"] for p in body["basePlans"]],
                         [catalog.price(9), catalog.price(59)])
        self.assertEqual(body["basePlans"][0]["autoRenewingBasePlanType"]["gracePeriodDuration"], "P3D")
        self.assertNotIn("state", body["basePlans"][0])
        self.assertEqual(self.plans[0]["regionalConfigs"][0]["price"], catalog.price(5))

    def test_existing_prices_left_alone(self):
        api = Mock(side_effect=[
            {"basePlans": catalog.check_or_update(self.plans, True)},
            {"regionVersion": {"version": "r"}},
        ])
        catalog.configure(api, {}, prices_only=True, now=self.standard)
        self.assertEqual(len(api.mock_calls), 2)

    def test_catalog_only_one_shared_trial(self):
        plans = [dict(p, state="DRAFT") for p in self.plans]
        texts = play.listings()
        listings = [dict(t["subscription"], languageCode=lang) for lang, t in texts.items()]
        api = Mock(side_effect=[
            None, {"regionVersion": {"version": "r"}}, {"basePlans": plans, "listings": listings},
            {}, None, dict(catalog.trial("monthly"), state="DRAFT"), {"state": "ACTIVE"},
            {}, None, dict(catalog.trial("annual"), state="DRAFT"), {"state": "ACTIVE"},
        ])
        catalog.configure(api, texts, now=self.launch)
        self.assertEqual(api.call_args_list[2].args[2]["listings"], listings)
        offer_payloads = [x.args[2] for x in api.call_args_list if x.args[1].endswith("/offers")]
        self.assertEqual([p["offerId"] for p in offer_payloads], ["trial-monthly", "trial-annual"])
        for p in offer_payloads:
            self.assertEqual(p["targeting"]["acquisitionRule"]["scope"], {"thisSubscription": {}})
            self.assertEqual(p["phases"], [{"duration": "P14D", "recurrenceCount": 1,
                                             "regionalConfigs": [{"regionCode": "PL", "free": {}}]}])

    def test_existing_subscription_keeps_owner_translations(self):
        texts = play.listings()
        existing = [{"languageCode": "pl-PL", "title": "Owner text"},
                    {"languageCode": "en-GB", "title": "Owner extra translation"}]
        added = [dict(t["subscription"], languageCode=k) for k, t in texts.items() if k != "pl-PL"]
        api = Mock(side_effect=[
            {"basePlans": self.plans, "listings": existing},
            {"regionVersion": {"version": "r"}},
            {"basePlans": self.plans, "listings": existing + added},
            dict(catalog.trial("monthly"), state="ACTIVE"),
            dict(catalog.trial("annual"), state="ACTIVE"),
        ])
        catalog.configure(api, texts, now=self.launch)
        update = api.call_args_list[2]
        self.assertEqual(update.args[:2], ("PATCH", catalog.SUB))
        self.assertEqual(update.kwargs["query"]["updateMask"], "listings")
        self.assertEqual(update.args[2]["listings"], existing + added)

    def test_rejects_unmanaged_prices_and_different_offers(self):
        for mutation in ({"state": "INACTIVE"}, {"basePlanId": "lifetime"},
                         {"regionalConfigs": [{"newSubscriberAvailability": True, "regionCode": "PL",
                                               "price": catalog.price(1)}]}):
            current = deepcopy(self.plans)
            current[0].update(mutation)
            with self.assertRaises(ValueError):
                catalog.check_or_update(current, True)
        expected = catalog.trial("monthly")
        weeks = dict(deepcopy(expected), state="ACTIVE")
        weeks["phases"][0]["duration"] = "P2W"
        catalog.verify_trial(weeks, expected)
        for mutation in ({"targeting": {}}, {"state": "INACTIVE"}, {"phases": []}):
            changed = dict(expected, state="ACTIVE")
            changed.update(mutation)
            with self.assertRaises(ValueError):
                catalog.verify_trial(changed, expected)


@patch("play.print", new=lambda *args: None)
class ReleaseTests(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.file = self.root / "app.aab"
        with ZipFile(self.file, "w") as archive:
            archive.writestr("base/manifest/AndroidManifest.xml", b"fixture")
            archive.writestr("META-INF/UPLOAD.RSA", b"signature placeholder")
        self.metadata = {"versionCode": 7, "sha256": sha256(self.file.read_bytes()).hexdigest()}

    def test_requires_a_single_signed_bundle(self):
        self.assertEqual(play.signed_bundle(self.root), self.file)
        other = self.root / "unsigned.aab"
        with ZipFile(other, "w") as archive:
            archive.writestr("base/manifest/AndroidManifest.xml", b"fixture")
        with self.assertRaises(ValueError):
            play.signed_bundle(self.root)
        self.file.unlink()
        with self.assertRaises(ValueError):
            play.signed_bundle(self.root)

    def test_only_internal_track_updated(self):
        api = Mock(side_effect=[{"id": "a"}, {}, {}, self.metadata, {}, {}, {}])
        play.publish(api, "internal", play.listings(), bundle=self.file)
        self.assertEqual([c.args[:2] for c in api.call_args_list], [
            ("POST", "edits"), ("GET", "edits/a/tracks/internal"), ("GET", "edits/a/bundles"),
            ("POST", "edits/a/bundles"), ("PUT", "edits/a/tracks/internal"),
            ("POST", "edits/a:validate"), ("POST", "edits/a:commit"),
        ])
        release = api.call_args_list[4].args[2]["releases"][0]
        self.assertEqual(release["status"], "completed")
        self.assertEqual(release["versionCodes"], ["7"])
        self.assertEqual({row["language"] for row in release["releaseNotes"]}, set(play.LOCALES))
        self.assertEqual(api.call_args.kwargs["query"]["changesInReviewBehavior"], "ERROR_IF_IN_REVIEW")

    def test_existing_bundle_reused_without_duplicate_upload(self):
        api = Mock(side_effect=[{"id": "b"}, {}, {"bundles": [self.metadata]}, {}, {}, {}])
        with patch.object(play, "update_page"):
            play.publish(api, "draft", play.listings(), bundle=self.file)
        self.assertEqual(api.call_args_list[3].args[2]["releases"][0]["status"], "draft")
        self.assertEqual(api.call_args.kwargs["query"]["changesNotSentForReview"], "true")

    def test_explicit_review_consent_does_not_promote_a_draft(self):
        live = {"versionCodes": ["6"], "status": "completed"}
        api = Mock(side_effect=[{"id": "b"}, {"releases": [live]}, {"bundles": [self.metadata]}, {}, {}, {}])
        with patch.object(play, "update_page"):
            play.publish(api, "draft", play.listings(), bundle=self.file, allow_review=True)
        releases = api.call_args_list[3].args[2]["releases"]
        self.assertEqual(releases[0], live)
        self.assertEqual(releases[1]["status"], "draft")
        self.assertEqual(api.call_args.kwargs["query"], {"changesInReviewBehavior": "ERROR_IF_IN_REVIEW"})

    def test_listing_with_consent_never_touches_tracks(self):
        api = Mock(side_effect=[{"id": "a"}, {}, {}])
        with patch.object(play, "update_page"):
            play.publish(api, "listing", play.listings(), allow_review=True)
        self.assertEqual([c.args[1] for c in api.call_args_list], ["edits", "edits/a:validate", "edits/a:commit"])
        self.assertEqual(api.call_args.kwargs["query"], {"changesInReviewBehavior": "ERROR_IF_IN_REVIEW"})

    def test_listing_text_cli_patches_only_changed_polish_and_english_fields(self):
        texts = play.listings()
        pl = dict(texts["pl-PL"], language="pl-PL", video="existing video")
        en = dict(texts["en-US"], language="en-US")
        for consent in (False, True):
            with self.subTest(consent=consent):
                responses = [
                    {"id": "a"}, {"defaultLanguage": "pl-PL", "contactEmail": "custom@example.org"},
                    dict(pl, shortDescription="old"), pl,
                    dict(en, title="old", fullDescription="old"), en, {}, {},
                ]
                args = ["play.py", "listing-text"] + (["--allow-review"] if consent else [])
                with patch("sys.argv", args), patch.dict("os.environ", PLAY_TOKEN="test"), \
                        patch.object(play, "api", side_effect=responses) as api:
                    play.main()
                query = {"changesInReviewBehavior": "ERROR_IF_IN_REVIEW"}
                if not consent:
                    query["changesNotSentForReview"] = "true"
                self.assertEqual(api.call_args_list, [
                    call("POST", "edits", {}),
                    call("GET", "edits/a/details"),
                    call("GET", "edits/a/listings/pl-PL"),
                    call("PATCH", "edits/a/listings/pl-PL", {"shortDescription": pl["shortDescription"]}),
                    call("GET", "edits/a/listings/en-US"),
                    call("PATCH", "edits/a/listings/en-US", {"title": en["title"], "fullDescription": en["fullDescription"]}),
                    call("POST", "edits/a:validate", {}),
                    call("POST", "edits/a:commit", {}, query=query),
                ])

    def test_matching_listing_text_discards_edit_without_review(self):
        texts = play.listings()
        api = Mock(side_effect=[{"id": "a"}, {"defaultLanguage": "pl-PL"},
                                dict(texts["pl-PL"], language="pl-PL"),
                                dict(texts["en-US"], language="en-US"), {}])
        play.publish(api, "listing-text", texts, allow_review=True)
        self.assertEqual([c.args[0] for c in api.call_args_list], ["POST", "GET", "GET", "GET", "DELETE"])
        api.assert_called_with("DELETE", "edits/a")

    def test_listing_text_fails_closed_on_changed_video_or_incomplete_patch(self):
        texts = play.listings()
        expected = dict(texts["pl-PL"], language="pl-PL", video="existing video")
        for field in ("video", "fullDescription", "language"):
            with self.subTest(field=field):
                api = Mock(side_effect=[{"id": "a"}, {"defaultLanguage": "pl-PL"},
                                        dict(expected, title="old"), {**expected, field: "unexpected"}, {}])
                with self.assertRaisesRegex(ValueError, "Unconfirmed listing"):
                    play.publish(api, "listing-text", texts)
                api.assert_called_with("DELETE", "edits/a")
                self.assertFalse(any(c.args[1].endswith(":commit") for c in api.call_args_list))

    def test_automatic_review_error_is_not_retried_without_consent(self):
        failure = RuntimeError("400 Changes are sent for review automatically. The query parameter changesNotSentForReview must not be set.")
        api = Mock(side_effect=[{"id": "a"}, {}, failure, {}])
        with patch.object(play, "update_page"), self.assertRaisesRegex(RuntimeError, "allow_review"):
            play.publish(api, "listing", play.listings())
        self.assertEqual([c.args[1] for c in api.call_args_list],
                         ["edits", "edits/a:validate", "edits/a:commit", "edits/a"])
        self.assertEqual(api.call_args_list[2].kwargs["query"]["changesNotSentForReview"], "true")
        api.assert_called_with("DELETE", "edits/a")

    def test_review_consent_rejected_for_internal(self):
        api = Mock()
        with self.assertRaises(ValueError):
            play.publish(api, "internal", play.listings(), bundle=self.file, allow_review=True)
        api.assert_not_called()

    def test_refuse_rollback_without_committing(self):
        api = Mock(side_effect=[{"id": "c"}, {"releases": [{"versionCodes": ["8"], "status": "completed"}]},
                                {"bundles": [self.metadata]}, {}])
        with self.assertRaises(ValueError):
            play.publish(api, "internal", play.listings(), bundle=self.file)
        api.assert_called_with("DELETE", "edits/c")

    def test_unknown_mode_rejected_before_credentials_used(self):
        api = Mock()
        with self.assertRaises(ValueError):
            play.publish(api, "production", play.listings())
        api.assert_not_called()

    def test_invalid_images_stop_edit(self):
        api = Mock(side_effect=[{"id": "d"}, {"defaultLanguage": "pl-PL"}, {}, None, {},
                                {"images": []}, {}, {"images": []}, {}])
        (self.root / "icon.png").write_bytes(b"fixture")
        with self.assertRaises(ValueError):
            play.publish(api, "listing", play.listings(), assets=self.root)
        api.assert_called_with("DELETE", "edits/d")
        self.assertFalse(any(c.args[1].endswith(":commit") for c in api.call_args_list))

    def test_unchanged_gallery_skips_upload(self):
        path = self.root / "test.png"
        path.write_bytes(b"fixture")
        api = Mock(return_value={"images": [{"sha256": sha256(path.read_bytes()).hexdigest()}]})
        play.image_set(api, "images", [path])
        api.assert_called_once_with("GET", "images")

    def test_all_listings_with_only_two_gallery_sets(self):
        def fake_api(method, path, *args, **kwargs):
            if path.endswith("/details"):
                return dict(play.CONTACT, defaultLanguage="pl-PL")
            return None

        api = Mock(side_effect=fake_api)
        with patch.object(play, "image_set") as upload:
            play.update_page(api, "edits/1", play.listings(), self.root)
        writes = [c.args for c in api.call_args_list if c.args[0] == "PUT"]
        self.assertEqual([body["language"] for _, _, body in writes], list(play.LOCALES))
        self.assertEqual({c.args[1] for c in upload.call_args_list}, {
            f"edits/1/listings/{locale}/{kind}" for locale in ("pl-PL", "en-US")
            for kind in ("icon", "featureGraphic", *play.GALLERIES.values())
        })
        self.assertEqual(sum(len(c.args[2]) for c in upload.call_args_list if c.args[1].endswith("Screenshots")), 24)

    def test_default_language_mismatch_fails_before_upload(self):
        api = Mock(return_value={"defaultLanguage": "en-US"})
        with self.assertRaisesRegex(ValueError, "pl-PL"):
            play.update_page(api, "edits/1", play.listings(), self.root)
        api.assert_called_once_with("GET", "edits/1/details")

    def test_locales_and_policy(self):
        languages = {p.stem for p in (play.BASE.parents[1] / "shared" / "Localization").glob("*.json")}
        texts = play.listings()
        self.assertEqual(len(texts), 23)
        self.assertEqual({k.split("-")[0] for k in texts}, languages)
        for extension in ("*.json", "*.txt"):
            self.assertEqual({f.stem for f in (play.BASE / "listings").glob(extension)}, set(texts))
        for listing in texts.values():
            self.assertIn("Google Play", listing["fullDescription"])
            self.assertIn("14", listing["fullDescription"])
            self.assertTrue(listing["title"].startswith("Multi Parcels"))
            self.assertTrue(all(term not in listing["shortDescription"] for term in ("Pro ", "14 ")))
        for name in ("terms", "privacy", "support"):
            page = (play.SITE / f"{name}.html").read_text()
            self.assertIn(f'href="{play.URL}/{name}.html"', page)
            self.assertNotIn("<script", page.lower())

    def test_safety_template_and_diagnostics(self):
        self.assertEqual(data_safety.suggestion("PSL_UNKNOWN", ""), "")
        self.assertEqual(data_safety.suggestion("PSL_DATA_TYPES_LOCATION", "PSL_PRECISE_LOCATION"), "TRUE")
        self.assertEqual(data_safety.suggestion("PSL_DATA_TYPES_LOCATION", "PSL_APPROX_LOCATION"), "")
        self.assertEqual(data_safety.suggestion("PSL_DATA_TYPES_FILES_AND_DOCS", "PSL_FILES_AND_DOCS"), "TRUE")
        self.assertEqual(data_safety.suggestion("PSL_DATA_COLLECTION_ENCRYPTED_IN_TRANSIT", ""), "TRUE")
        with data_safety.FORM.open(newline="") as src:
            rows = list(csv.reader(src))[1:]
        answers = {(q, opt): answer for q, opt, answer, _, _ in rows}
        self.assertEqual(answers["PSL_SUPPORTED_ACCOUNT_CREATION_METHODS", "PSL_ACM_NONE"], "TRUE")
        self.assertEqual(answers["PSL_HAS_OUTSIDE_APP_ACCOUNTS", ""], "TRUE")
        self.assertEqual(answers["PSL_OUTSIDE_APP_ACCOUNT_TYPES", "PSL_OUTSIDE_APP_ACCOUNT_TYPE_OTHER"], "TRUE")
        self.assertTrue(answers["PSL_OUTSIDE_APP_ACCOUNT_TYPE_SPECIFY", ""])
        self.assertFalse(answers["PSL_ACCOUNT_DELETION_URL", ""])
        self.assertEqual(answers["PSL_SUPPORT_DATA_DELETION_BY_USER", "DATA_DELETION_YES"], "TRUE")
        self.assertEqual(answers["PSL_DATA_DELETION_URL", ""], play.URL + "/privacy.html#usuwanie")
        self.assertIn('id="usuwanie"', (play.SITE / "privacy.html").read_text())
        self.assertEqual({opt for (q, opt), value in answers.items()
                          if q.startswith("PSL_DATA_TYPES_") and value}, set(data_safety.USES))
        for item, purposes in data_safety.USES.items():
            prefix = f"PSL_DATA_USAGE_RESPONSES:{item}:"
            self.assertEqual(answers[prefix + "PSL_DATA_USAGE_EPHEMERAL", ""], "FALSE")
            for purpose in purposes:
                self.assertEqual(answers[prefix + "DATA_USAGE_COLLECTION_PURPOSE", purpose], "TRUE")
            for control in ("REQUIRED", "OPTIONAL"):
                selected = (control == "REQUIRED") == (item == "PSL_PERFORMANCE_DIAGNOSTICS")
                self.assertEqual(answers[prefix + "DATA_USAGE_USER_CONTROL", "PSL_DATA_USAGE_USER_CONTROL_" + control],
                                 "TRUE" if selected else "")
        self.assertEqual(data_safety.USES["PSL_PERFORMANCE_DIAGNOSTICS"], ("PSL_ANALYTICS",))

    @patch("data_safety.print", new=lambda *args: None)
    def test_safety_only_posts_reviewed_csv_outside_release_edits(self):
        body = data_safety.FORM.read_bytes()
        call = Mock()
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            data_safety.submit(call, "0" * 64)
        call.assert_not_called()
        data_safety.submit(call, sha256(body).hexdigest())
        call.assert_called_once_with("POST", "dataSafety", {"safetyLabels": body.decode()})

    def test_safety_rejects_legacy_form_even_with_same_row_count(self):
        with data_safety.FORM.open(newline="") as src:
            rows = list(csv.reader(src))
        target = next(row for row in rows if row[1] == "PSL_ACM_NONE")
        target[:2] = ["PSL_DATA_COLLECTION_USER_REQUEST_DELETE", ""]
        with self.assertRaisesRegex(ValueError, "current Play Console export"):
            data_safety.validate(rows)

    def test_safety_rejects_partial_or_stale_csv_even_with_matching_hash(self):
        body = data_safety.FORM.read_bytes()
        for invalid in (body[:200], body.replace(b",,TRUE,", b",,,", 1)):
            call = Mock()
            with patch.object(data_safety, "FORM") as form:
                form.read_bytes.return_value = invalid
                with self.assertRaises(ValueError):
                    data_safety.submit(call, sha256(invalid).hexdigest())
            call.assert_not_called()


if __name__ == "__main__":
    unittest.main()
