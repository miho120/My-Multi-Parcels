"""Przypisywanie builda i przygotowanie wersji bez wysyłania do recenzji."""
from contextlib import redirect_stdout
from hashlib import sha256
import io
import json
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
from store_api import StoreAPI, StoreError, resource

APP = {"type": "apps", "id": "1"}
VERSION = {"type": "appStoreVersions", "id": "2", "attributes": {"versionString": "1.0"}}
BUILD = {"type": "builds", "id": "3", "attributes": {"version": "123", "processingState": "VALID",
                                                     "expired": False, "usesNonExemptEncryption": False}}


PRICE = {"type": "appPricePoints", "id": "free", "attributes": {"customerPrice": "0.00"}}
SCHEDULE = {"data": {"type": "appPriceSchedules", "id": "schedule"}}
LOCAL = {"attributes": {"available": True},
         "relationships": {"territory": {"data": r.TERRITORY}, "appPricePoint": {"data": PRICE}}}
MARKETS = {code: {"type": "territories", "id": code} for code in ("POL", "USA", "CHN")}
EXISTING = {"type": "appAvailabilities", "id": "app-setting", "attributes": {"availableInNewTerritories": False}}


def market(code, active=True, statuses=None):
    row = resource("territoryAvailabilities", {"available": active, "contentStatuses": statuses or []},
                   {"territory": MARKETS[code]})
    return {**row, "id": "row-" + code}


def download_price(code, price="0.00", **dates):
    point = {**PRICE, "id": "free-" + code, "attributes": {"customerPrice": price}}
    row = resource("appPrices", dates, {"appPricePoint": point, "territory": MARKETS[code]})
    return {"data": [row], "included": [MARKETS[code], point]}


class DownloadTests(unittest.TestCase):
    def setUp(self):
        self.client = Mock()
        self.api = StoreAPI(self.client)
        self.log = io.StringIO()
        for guard in (patch.object(r.time, "sleep"), redirect_stdout(self.log)):
            guard.__enter__()
            self.addCleanup(guard.__exit__, None, None, None)

    def replies(self, *rows):
        self.client.request.side_effect = [(200, {"data": list(MARKETS.values())}), *rows]

    def writes(self):
        return [(call.args, call.kwargs["body"]) for call in self.client.request.call_args_list
                if call.args[0] != "GET"]

    def test_free_download_checks_automatic_prices_across_pages_without_mutation(self):
        page = download_price("USA", "0")
        page["links"] = {"next": "/v1/appPriceSchedules/schedule/automaticPrices?cursor=2"}
        self.client.request.side_effect = [(200, SCHEDULE), (200, download_price("POL")),
                                           (200, page), (200, download_price("CHN"))]
        r.verify_free_download(self.api, APP, MARKETS)
        self.assertEqual(self.writes(), [])

    def test_free_download_rejects_nonzero_unverifiable_and_expired_prices(self):
        for entry in [download_price("USA", "0.99"), download_price("USA", endDate="2001-02-03"),
                      download_price("USA", startDate="2999-01-01"), {**download_price("USA"), "included": []}]:
            self.client.request.side_effect = [(200, SCHEDULE), (200, download_price("POL")), (200, entry)]
            with self.assertRaisesRegex(StoreError, "USA"):
                r.verify_free_download(self.api, APP, MARKETS)
        self.assertEqual(self.writes(), [])

    def test_audit_shows_storefront_restrictions_and_missing_settings(self):
        rows = [market("POL", statuses=["AVAILABLE"]), market("CHN", statuses=["ICP_NUMBER_MISSING"])]
        self.replies((200, {"data": EXISTING}), (200, {"data": rows}))
        self.assertEqual(r.availability(self.api, APP), {"POL", "CHN"})
        self.assertIn("ICP_NUMBER_MISSING (1) — CHN", self.log.getvalue())
        self.assertIn("['USA']", self.log.getvalue())
        self.assertEqual(self.writes(), [])

    def test_setup_stops_before_enabling_territories_on_unverified_prices(self):
        self.replies((200, SCHEDULE), (200, download_price("POL")), (200, download_price("USA", "1.99")))
        with patch.object(r, "free_download"), self.assertRaisesRegex(StoreError, "USA"):
            r.setup_download(self.api, APP)
        self.assertEqual(self.writes(), [])

    def test_setup_includes_all_markets_and_new_territories(self):
        self.replies((404, {}), (201, {}), (200, {"data": EXISTING}),
                     (200, {"data": [market(code) for code in MARKETS]}))
        self.assertEqual(r.availability(self.api, APP, apply=True), MARKETS.keys())
        (method, body), = self.writes()
        self.assertEqual(method, ("POST", "/v2/appAvailabilities"))
        self.assertTrue(body["data"]["attributes"]["availableInNewTerritories"])
        self.assertEqual(len(body["included"]), len(MARKETS))
        for row in body["included"]:
            self.assertEqual(row["attributes"], {"available": True, "preOrderEnabled": False})

    def test_verify_before_retrying_only_inactive_territories(self):
        def settings(*inactive):
            return (200, {"data": EXISTING}), (200, {"data": [market(c, c not in inactive) for c in MARKETS]})

        self.replies(*settings("USA", "CHN"), (502, {}), (0, {}), *settings("USA"),
                     (200, {"data": market("USA")}), *settings())
        self.assertEqual(r.availability(self.api, APP, apply=True), MARKETS.keys())
        writes = self.writes()
        self.assertEqual([m for m, _ in writes],
                         [("PATCH", "/v1/territoryAvailabilities/row-" + c) for c in ("CHN", "USA", "USA")])
        for _, body in writes:
            self.assertEqual(body["data"]["attributes"], {"available": True})
            self.assertNotIn("relationships", body["data"])
        self.replies(*settings())
        r.availability(self.api, APP, apply=True)
        self.assertEqual(self.writes(), writes)

    def test_missing_confirmation_does_not_repeat_successful_writes(self):
        rows = [market("POL"), market("USA"), market("CHN", False)]
        old = [(200, {"data": EXISTING}), (200, {"data": rows})]
        self.replies(*old, (200, {"data": market("CHN")}), *(old * 3))
        with self.assertRaisesRegex(StoreError, "CHN"):
            r.availability(self.api, APP, apply=True)
        self.assertEqual(len(self.writes()), 1)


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
        for mode, expected in [("store", "update"), ("archive", "archive"), ("upload", "testing"),
                               ("check", "check"), ("crashes", "skip")]:
            event = dict(self.main, inputs={"mode": mode})
            self.assertEqual(testflight_plan.plan("workflow_dispatch", event), expected)
            if mode in ("store", "archive"):
                self.assertEqual(testflight_plan.plan("workflow_dispatch", dict(event, ref="refs/heads/topic")), "skip")
        for message, expected in [("[testflight]", "testing"), ("[testflight] [distribution]", "all"),
                                  ("[store-archive]", "archive"), ("[store-archive] [testflight] [distribution]", "archive"),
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

    def test_only_exact_generated_draft_for_the_same_version_and_locale_can_change(self):
        old = (
            "- Przy szacowaniu dostawy uwzględniamy godzinę nadania, weekendy i święta.\n"
            "- Filtry chowają się przy przewijaniu, więc widzisz więcej paczek. Mapa UPS pokazuje ostatni skan także w mieście dostawy.\n"
            "- Zeskanuj kod kreskowy z etykiety, sprawdź, dla kogo jest paczka, i oznacz ją jako odebraną.\n"
            "- Jeśli przewoźnik poda numer, zadzwonisz do kuriera prosto z powiadomienia."
        )
        draft = {**VERSION, "id": "4", "attributes": {"versionString": "1.0.1"}}
        notes = {"pl": "New", "en-US": "English"}

        def row(locale, text):
            return {"attributes": {"locale": locale, "whatsNew": text}}

        existing, saved = row("pl", old), row("pl", "New")
        self.api.list.side_effect = [[], [existing], [saved]]
        r.write_notes(self.api, draft, VERSION, notes, self.report)
        self.api.patch.assert_called_once_with(existing, {"whatsNew": "New"})
        self.api.patch.reset_mock()
        for version, rows in [(VERSION, [existing]), (draft, [row("pl", old + " ")]),
                              (draft, [existing, row("en-US", old)]), (draft, [existing, existing])]:
            self.api.list.side_effect = [[], rows]
            with self.subTest(version=version, rows=rows), self.assertRaises(StoreError):
                r.write_notes(self.api, version, VERSION, notes, self.report)
            self.api.patch.assert_not_called()

    def test_submitted_notes_survive_later_catalog_rewrite_for_every_store_locale(self):
        fixture = json.loads((Path(__file__).resolve().parents[1] / "tools" / "fixtures" /
                              "ios-1.0.2-submitted-whatsnew.json").read_text(encoding="utf-8"))
        submitted = fixture["notes"]
        current = r.catalog_notes("1.0.2")
        known = r.DRAFT_NOTES_SHA256["1.0.2"]
        self.assertEqual(fixture["source_commit"], "7874385edd8222b19fec80493e761fde5b8c1d36")
        self.assertEqual(set(submitted), set(current))
        self.assertEqual(set(known), set(submitted))
        self.assertTrue(all(submitted[locale] != current[locale] for locale in submitted))
        for locale, text in submitted.items():
            self.assertEqual(sha256(text.encode("utf-8")).hexdigest(), known[locale])

        previous = VERSION
        draft = {**VERSION, "id": "4", "attributes": {"versionString": "1.1.1"}}
        notes = {locale: "Nowe " + locale for locale in submitted}

        def rows(texts):
            return [{"type": "appStoreVersionLocalizations", "id": locale,
                     "attributes": {"locale": locale, "whatsNew": texts[locale]}} for locale in submitted]

        existing, saved = rows(submitted), rows(notes)
        self.api.list.side_effect = [[], existing, saved]
        r.write_notes(self.api, draft, previous, notes, self.report,
                      replaced_notes=current, replaced_version="1.0.2")
        self.assertEqual(self.api.patch.call_count, len(submitted))
        self.api.patch.reset_mock()

        self.api.list.side_effect = [[], existing]
        with self.assertRaises(StoreError):
            r.write_notes(self.api, draft, previous, notes, self.report, replaced_notes=current)
        self.api.patch.assert_not_called()

        handwritten = {locale: text + " (ręczna zmiana)" for locale, text in submitted.items()}
        self.api.list.side_effect = [[], rows(handwritten)]
        with self.assertRaises(StoreError):
            r.write_notes(self.api, draft, previous, notes, self.report,
                          replaced_notes=current, replaced_version="1.0.2")
        self.api.patch.assert_not_called()

        older = dict(submitted)
        older["pl"] = (
            "- Przy szacowaniu dostawy uwzględniamy godzinę nadania, weekendy i święta.\n"
            "- Filtry chowają się przy przewijaniu, więc widzisz więcej paczek. Mapa UPS pokazuje ostatni skan także w mieście dostawy.\n"
            "- Zeskanuj kod kreskowy z etykiety, sprawdź, dla kogo jest paczka, i oznacz ją jako odebraną.\n"
            "- Jeśli przewoźnik poda numer, zadzwonisz do kuriera prosto z powiadomienia."
        )
        self.api.list.side_effect = [[], rows(older)]
        with self.assertRaises(StoreError):
            r.write_notes(self.api, draft, previous, notes, self.report,
                          replaced_notes=current, replaced_version="1.0.2")
        self.api.patch.assert_not_called()

        later = "Earlier generated draft"
        digest = sha256(later.encode("utf-8")).hexdigest()
        with patch.dict(r.DRAFT_NOTES_SHA256, {"1.0.2": {**known, "pl": [known["pl"], digest]}}):
            mixed = dict(submitted)
            mixed["pl"] = later
            self.api.list.side_effect = [[], rows(mixed), saved]
            r.write_notes(self.api, draft, previous, notes, self.report,
                          replaced_notes=current, replaced_version="1.0.2")
        self.assertEqual(self.api.patch.call_count, len(submitted))

    def test_release_notes_must_match_localized_export(self):
        entry = {"version": "1.0.1", "platforms": ["ios"], "notes": {"en": ["New colour"]}}
        with (patch.object(r.release_history, "installed_versions", return_value={"ios": "1.0.1"}),
              patch.object(r.release_history, "read", return_value=entry) as read,
              patch.object(r.store, "STORE_LOCALES", {"en": ["en-US"]}),
              patch.object(r.store, "text_file", return_value="- New colour"),
              patch.object(r, "metadata", return_value={"whatsNew": "- New color"}) as exported):
            self.assertEqual(r.update_notes("1.0.1"), {"en-US": "- New color"})
            self.assertEqual(read.call_args.args[0].name, "1.0.1.json")
            with tempfile.TemporaryDirectory() as work, patch.object(r.asc, "ROOT", work):
                source = Path(work) / r.release_history.CATALOG / "1.0.1-ios.json"
                source.parent.mkdir(parents=True)
                source.touch()
                self.assertEqual(r.update_notes("1.0.1"), {"en-US": "- New color"})
                read.assert_called_with(source)
            exported.return_value = {"whatsNew": "- Old text"}
            with self.assertRaises(StoreError):
                r.update_notes("1.0.1")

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
        self.api.request.side_effect = [{"data": EXISTING}, SCHEDULE]
        self.api.list.side_effect = [[r.TERRITORY], [LOCAL], [PRICE], [], [LOCAL]]
        r.availability(self.api, APP, apply=True)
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
