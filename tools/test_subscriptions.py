#!/usr/bin/env python3
"""Konfiguracja Pro i szkic do recenzji, bez dostępu do konta Apple."""

from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci" / "ios"))
import subscriptions as pro  # noqa: E402
from store_api import StoreAPI, StoreError  # noqa: E402


APP = {"type": "apps", "id": "app"}
PNG = b"abc123"


class FakeApple:
    """Pozwala zastąpić wyłącznie poprzednią grafikę. Wysłanie do oceny jest błędem testu."""

    def __init__(self):
        self.items = {}
        self.posts = []
        self.deleted = []
        self.matrices = []
        self.prices = ["4.99", "5.99", "29.99"]

    def request(self, method, path, params=None, body=None):
        if method == "POST":
            data = body["data"]
            kind = data["type"]
            self.posts.append(data)
            name = {"subscriptionPrices": "prices", "subscriptionIntroductoryOffers": "introductoryOffers",
                    "subscriptionPlanAvailabilities": "planAvailabilities",
                    "reviewSubmissionItems": "items", "subscriptionAppStoreReviewScreenshots":
                        "appStoreReviewScreenshot"}.get(kind, kind)
            relations = data["relationships"]
            owner = next(relations[k]["data"] for k in ("app", "group", "subscription", "subscriptionGroup",
                                                         "reviewSubmission") if k in relations)
            if kind == "subscriptionPrices" and not self.items.get(pro.path(owner) + "/planAvailabilities"):
                return 409, {"errors": [{"detail": "Territory not available for plan"}]}
            item = {**data, "id": str(len(self.posts))}
            if kind in {"subscriptionGroups", "subscriptions"}:
                self.items[pro.path(item) + "/versions"] = [{"type": kind[:-1] + "Versions",
                    "id": item["id"], "attributes": {"state": "PREPARE_FOR_SUBMISSION"}}]
            if kind == "subscriptions":
                item["attributes"]["state"] = "MISSING_METADATA"
            if kind == "subscriptionAppStoreReviewScreenshots":
                item["attributes"]["uploadOperations"] = [
                    {"method": "PUT", "url": "https://example.test/part", "offset": i, "length": 3}
                    for i in [0, 3]]
            if kind == "reviewSubmissionItems":
                item["attributes"] = {"state": "READY_FOR_REVIEW"}
                item["relationships"] = {k: v for k, v in relations.items() if k != "reviewSubmission"}
            self.items.setdefault(pro.path(owner) + "/" + name, []).append(item)
            return 201, {"data": item}
        if method in ("PATCH", "DELETE") and path.startswith("/v1/subscriptionAppStoreReviewScreenshots/"):
            screens = next(s for k, s in self.items.items()
                           if k.endswith("/appStoreReviewScreenshot") and s and pro.path(s[0]) == path)
            if method == "DELETE":
                if screens[0]["attributes"]["sourceFileChecksum"] != pro.PREVIOUS_PAYWALL_MD5:
                    raise AssertionError("Próba usunięcia innego zrzutu")
                self.deleted.append(screens.pop())
                return 204, None
            screen = screens[0]
            screen["attributes"] = {"assetDeliveryState": {"state": "COMPLETE"},
                                    "sourceFileChecksum": body["data"]["attributes"]["sourceFileChecksum"]}
            return 200, {"data": screen}
        if method == "PATCH" and path.startswith(("/v1/subscriptions/", "/v1/subscriptionLocalizations/")):
            item = next(i for values in self.items.values() for i in values if pro.path(i) == path)
            if "included" in body:
                rows = body["included"]
                if [pro.ref(r) for r in rows] != body["data"]["relationships"]["prices"]["data"]:
                    raise AssertionError("Niespójne identyfikatory cen")
                if not self.items.get(path + "/planAvailabilities"):
                    raise AssertionError("Brak dostępności")
                self.matrices.append(rows)
                self.items[path + "/prices"] = rows
                item["attributes"]["state"] = "READY_TO_SUBMIT"
            else:
                item["attributes"].update(body["data"]["attributes"])
            return 200, {"data": item}
        if method != "GET":
            raise AssertionError((method, path))
        data = self.items.get(path, [])
        if path.startswith("/v1/subscriptions/") and path.count("/") == 3:
            data = next(i for values in self.items.values() for i in values if pro.path(i) == path)
        if path == "/v1/territories":
            data = [pro.TERRITORY, {"type": "territories", "id": "USA"}]
        if path.endswith("/equalizations"):
            data = [{"type": "subscriptionPricePoints", "id": "usa-" + path.split("/")[-2],
                     "relationships": {"territory": {"data": {"type": "territories", "id": "USA"}}}}]
        if path.endswith("/pricePoints"):
            data = [{"type": "subscriptionPricePoints", "id": "tier" + price, "attributes": {"customerPrice": price}}
                    for price in self.prices]
        if path.endswith("/appStoreReviewScreenshot"):
            data = data[0] if data else None
        if path.endswith("/appStoreVersions"):
            data = [{"type": "appStoreVersions", "id": "release", "attributes": {"versionString": "1.0"}}]
        if path.endswith("/build"):
            data = {"type": "builds", "id": "binary", "attributes": {"version": "123", "processingState": "VALID"}}
        return 200, {"data": data}


class SubscriptionTests(unittest.TestCase):
    def setUp(self):
        self.client = FakeApple()
        self.api = StoreAPI(self.client)
        self.group = pro.catalog()

    def created(self, kind):
        return [v for v in self.client.posts if v["type"] == kind]

    def configure(self):
        with patch("store_api.urllib.request.urlopen") as send:
            send.return_value.__enter__.return_value.status = 200
            pro.apply(self.api, APP, self.group, PNG)
            return [call.args[0].data for call in send.call_args_list]

    def test_release_verifies_schedule_without_rewriting_prices(self):
        self.configure()
        with patch.object(pro, "verify_configured_prices") as verify, patch.object(pro, "pricing") as reset:
            pro.apply(self.api, APP, self.group, PNG, verify_pricing=True)
            self.assertEqual(verify.call_count, 2)
            reset.assert_not_called()

    def test_configure_and_repeat(self):
        self.assertEqual(self.configure(), [b"abc", b"123"] * 2)
        products = self.created("subscriptions")
        self.assertEqual([p["attributes"]["productId"] for p in products],
                         ["com.miho120.MyMultiParcels.pro." + p for p in ("monthly", "yearly")])
        self.assertEqual([p["attributes"]["subscriptionPeriod"] for p in products], ["ONE_MONTH", "ONE_YEAR"])
        self.assertEqual([p["attributes"]["groupLevel"] for p in products], [1, 1])
        self.assertEqual(len(self.created("subscriptionGroups")), 1)
        self.assertEqual(len(self.created("subscriptionLocalizations")), 6)
        self.assertEqual([[p["relationships"]["subscriptionPricePoint"]["data"]["id"] for p in rows]
                          for rows in self.client.matrices],
                         [["tier5.99", "usa-tier5.99"], ["tier29.99", "usa-tier29.99"]])
        self.assertTrue(all(p["attributes"] == {"planType": "UPFRONT"} for rows in self.client.matrices for p in rows))
        self.assertEqual([p["relationships"]["availableTerritories"]["data"]
                          for p in self.created("subscriptionPlanAvailabilities")], [[pro.TERRITORY]] * 2)
        offers = self.created("subscriptionIntroductoryOffers")
        self.assertEqual(len(offers), 2)
        for offer in offers:
            self.assertEqual(offer["attributes"]["duration"], "TWO_WEEKS")
            self.assertEqual(offer["attributes"]["offerMode"], "FREE_TRIAL")
            self.assertEqual(offer["relationships"]["territory"]["data"]["id"], "POL")
        count = len(self.client.posts)
        self.assertEqual(self.configure(), [])
        self.assertEqual(len(self.client.posts), count)

    def test_repair_only_base_price_and_do_not_change_availability(self):
        self.configure()
        sub = next(rows[0] for key, rows in self.client.items.items() if key.endswith("/subscriptions"))
        rows = self.client.items[pro.path(sub) + "/prices"]
        rows.pop()
        self.configure()
        self.assertEqual(len(self.client.matrices), 3)
        self.assertEqual(len(self.created("subscriptionPlanAvailabilities")), 2)
        self.assertEqual(len(self.client.items[pro.path(sub) + "/prices"]), 2)
        rows = self.client.items[pro.path(sub) + "/prices"]
        rows[0]["relationships"]["subscriptionPricePoint"]["data"]["id"] = "otherPrice"
        with self.assertRaisesRegex(StoreError, "inna cena"):
            self.configure()
        self.assertEqual(len(self.client.matrices), 3)

    def test_missing_price_does_not_substitute_another(self):
        self.client.prices = ["4.99"]
        with self.assertRaisesRegex(StoreError, "5.99 PLN"):
            self.configure()
        self.assertEqual(self.created("subscriptionPrices"), [])

    def test_update_price_copy_and_screenshots_once(self):
        self.configure()
        for item in self.created("subscriptions"):
            item["attributes"].update(state="READY_TO_SUBMIT", reviewNote="Manual\n" + pro.PREVIOUS_REVIEW_NOTE)
        for loc in self.created("subscriptionLocalizations"):
            loc["attributes"]["description"] = ("Więcej numerów telefonu i integracji"
                                                if loc["attributes"]["locale"] == "pl"
                                                else "More phone numbers and integrations")
        for key, screens in self.client.items.items():
            if key.endswith("/appStoreReviewScreenshot"):
                screens[0]["attributes"]["sourceFileChecksum"] = "51f69726803538e39aa815fad90a30b1"
        self.assertEqual(self.configure(), [b"abc", b"123"] * 2)
        self.assertEqual(self.configure(), [])
        self.assertEqual(len(self.client.deleted), 2)
        self.assertEqual(len(self.client.matrices), 2)
        self.assertEqual(len(self.created("subscriptionIntroductoryOffers")), 2)
        for sub in self.created("subscriptions"):
            self.assertEqual(sub["attributes"]["reviewNote"], "Manual\n" + pro.REVIEW_NOTE)
        self.assertIn("January 31, 2027", pro.REVIEW_NOTE)
        self.assertIn("PLN 9.99 and PLN 59.99", pro.REVIEW_NOTE)
        self.assertIn("one named place", pro.REVIEW_NOTE)
        self.assertIn("up to eight saved places", pro.REVIEW_NOTE)
        self.assertIn("Pickup point reminders are always free", pro.REVIEW_NOTE)
        for loc in self.created("subscriptionLocalizations"):
            expected = ("Więcej numerów, integracji i miejsc" if loc["attributes"]["locale"] == "pl"
                        else "More numbers, connections and saved places")
            self.assertEqual(loc["attributes"]["description"], expected)

    def test_preserve_manual_edits(self):
        self.configure()
        sub = next(rows[0] for key, rows in self.client.items.items() if key.endswith("/subscriptions"))
        sub["attributes"]["reviewNote"] = "Notes"
        loc = self.created("subscriptionLocalizations")[0]
        loc["attributes"]["description"] = "Personalizacja"
        for key, screens in self.client.items.items():
            if key.endswith("/appStoreReviewScreenshot"):
                screens[0]["attributes"]["sourceFileChecksum"] = "a" * 32
        with self.assertRaisesRegex(StoreError, "inny zrzut"):
            self.configure()
        self.assertEqual(self.client.deleted, [])
        self.assertEqual(sub["attributes"]["reviewNote"], "Notes")
        self.assertEqual(loc["attributes"]["description"], "Personalizacja")

    def test_existing_product_in_review_blocks_mutation(self):
        self.configure()
        self.created("subscriptions")[0]["attributes"]["state"] = "IN_REVIEW"
        count = len(self.client.posts)
        with self.assertRaises(StoreError):
            self.configure()
        self.assertEqual(len(self.client.posts), count)

    def test_redact_apple_review_contact_errors(self):
        client = Mock()
        client.request.return_value = (409, {"errors": [{"detail": "Invalid phone contact123"}]})
        with self.assertRaises(StoreError) as raised:
            StoreAPI(client).create("appStoreReviewDetails", {"contactPhone": "contact123"})
        self.assertNotIn("contact123", str(raised.exception))
        self.assertEqual(raised.exception.status, 409)

    def test_review_issues_do_not_print_raw_fields(self):
        client = Mock()
        issue = {"code": "ENTITY_ERROR.REQUIRED", "source": {"pointer": "/data/attributes/contactFirstName"},
                 "detail": "Private Example, 123456789, test@example.invalid"}
        client.request.return_value = (409, {"errors": [{"meta": {"associatedErrors": {"detail": [issue]}}}]})
        with self.assertRaises(StoreError) as raised:
            StoreAPI(client).create("reviewSubmissionItems")
        message = str(raised.exception)
        self.assertIn("ENTITY_ERROR.REQUIRED", message)
        self.assertIn("imię", message)
        for private in ("Private", "123456789", "example.invalid"):
            self.assertNotIn(private, message)

    def test_unavailable_version_keeps_prepared_plans_and_retries_only_version(self):
        self.configure()
        create = self.api.create
        def block_version(kind, *args, **kwargs):
            if "appStoreVersion" in kwargs:
                raise StoreError("prawa do treści", 409)
            return create(kind, *args, **kwargs)

        with patch.object(self.api, "create", side_effect=block_version):
            with self.assertRaisesRegex(StoreError, "prawa do treści"):
                pro.draft(self.api, APP, self.group, "1.0", "123")
        self.assertEqual(len(self.created("reviewSubmissionItems")), 3)
        pro.draft(self.api, APP, self.group, "1.0", "123")
        self.assertEqual(len(self.created("reviewSubmissionItems")), 4)
        self.assertEqual(len(self.created("reviewSubmissions")), 1)

    def test_apple_locks_draft_metadata_then_returns_it_to_the_same_submission(self):
        target = {"type": "subscriptionVersions", "id": "sv", "attributes": {"state": "READY_FOR_REVIEW"}}
        sub = {"type": "subscriptions", "id": "sub"}
        draft = {"type": "reviewSubmissions", "id": "draft",
                 "attributes": {"state": "READY_FOR_REVIEW", "platform": "IOS"}}
        entry = {"type": "reviewSubmissionItems", "id": "entry", "attributes": {"state": "READY_FOR_REVIEW"},
                 "relationships": {"subscriptionVersion": {"data": pro.ref(target)}}}
        for field in ("DESCRIPTION", "DELETE /v1/subscriptionAppStoreReviewScreenshots/1"):
            with self.subTest(field=field):
                api = Mock()
                api.list.side_effect = [[target], [draft], [entry], [], [entry]]
                api.request.return_value = {"data": {"attributes": {"state": "PREPARE_FOR_SUBMISSION"}}}
                with patch.object(pro, "localize") as localize, patch.object(pro, "review_image") as image:
                    locked = localize if field == "DESCRIPTION" else image
                    locked.side_effect = [StoreError(field, 409), None]
                    pro.plan_metadata(api, APP, sub, self.group["subscriptions"][0], PNG)
                    self.assertEqual(locked.call_count, 2)
                    image.assert_called_with(api, sub, PNG)
                self.assertEqual(api.request.call_args_list[0].args, ("DELETE", pro.path(entry)))
                api.create.assert_called_once_with("reviewSubmissionItems", reviewSubmission=draft,
                                                   subscriptionVersion=target)

    def test_reattach_after_failure_and_never_change_a_submitted_item(self):
        target = {"type": "subscriptionVersions", "id": "sv", "attributes": {"state": "READY_FOR_REVIEW"}}
        draft = {"type": "reviewSubmissions", "id": "draft",
                 "attributes": {"state": "READY_FOR_REVIEW", "platform": "IOS"}}
        entry = {"type": "reviewSubmissionItems", "id": "r", "attributes": {"state": "READY_FOR_REVIEW"},
                 "relationships": {"subscriptionVersion": {"data": pro.ref(target)}}}
        api = Mock()
        api.list.side_effect = [[draft], [entry], [], [entry], [draft]]
        api.request.return_value = {"data": {"attributes": {"state": "PREPARE_FOR_SUBMISSION"}}}
        with self.assertRaisesRegex(StoreError, "test failure"):
            with pro.edit_draft_item(api, APP, target):
                raise StoreError("test failure")
        api.create.assert_called_once_with("reviewSubmissionItems", reviewSubmission=draft, subscriptionVersion=target)
        api.request.reset_mock()
        draft["attributes"]["submittedDate"] = "2026-12-01"
        with self.assertRaises(StoreError):
            with pro.edit_draft_item(api, APP, target):
                self.fail("Edytowanie wysłanego zgłoszenia")
        api.request.assert_not_called()

    def test_draft_requires_exact_build_and_is_idempotent(self):
        self.configure()
        with self.assertRaises(StoreError):
            pro.draft(self.api, APP, self.group, "1.0", "999")
        self.assertEqual(self.created("reviewSubmissions"), [])
        for _ in range(2):
            pro.draft(self.api, APP, self.group, "1.0", "123")
        self.assertEqual(len(self.created("reviewSubmissions")), 1)
        items = self.created("reviewSubmissionItems")
        self.assertEqual([next(k for k in i["relationships"] if k != "reviewSubmission") for i in items],
                         ["appStoreVersion", "subscriptionGroupVersion", "subscriptionVersion", "subscriptionVersion"])


if __name__ == "__main__":
    unittest.main()
