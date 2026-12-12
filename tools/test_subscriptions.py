#!/usr/bin/env python3
"""Konfiguracja Pro i szkic do recenzji, bez dostępu do konta Apple."""

from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))
import subscriptions as pro  # noqa: E402
from store_api import StoreAPI, StoreError  # noqa: E402


APP = {"type": "apps", "id": "app"}
PNG = b"abc123"


class FakeApple:
    """Przechowuje produkty, oferty i szkic. Wysłanie lub usunięcie czegokolwiek jest błędem testu."""

    def __init__(self):
        self.items = {}
        self.posts = []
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
        if method == "PATCH" and path.startswith("/v1/subscriptionAppStoreReviewScreenshots/"):
            screen = next(s[0] for k, s in self.items.items()
                          if k.endswith("/appStoreReviewScreenshot") and pro.path(s[0]) == path)
            screen["attributes"] = {"assetDeliveryState": {"state": "COMPLETE"}}
            return 200, {"data": screen}
        if method != "GET":
            raise AssertionError((method, path))
        data = self.items.get(path, [])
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

    def test_configure_and_repeat(self):
        self.assertEqual(self.configure(), [b"abc", b"123"] * 2)
        products = self.created("subscriptions")
        self.assertEqual([p["attributes"]["productId"] for p in products],
                         ["com.miho120.MyMultiParcels.pro." + p for p in ("monthly", "yearly")])
        self.assertEqual([p["attributes"]["subscriptionPeriod"] for p in products], ["ONE_MONTH", "ONE_YEAR"])
        self.assertEqual([p["attributes"]["groupLevel"] for p in products], [1, 1])
        self.assertEqual(len(self.created("subscriptionGroups")), 1)
        self.assertEqual(len(self.created("subscriptionLocalizations")), 6)
        self.assertEqual([p["relationships"]["subscriptionPricePoint"]["data"]["id"]
                          for p in self.created("subscriptionPrices")], ["tier5.99", "tier29.99"])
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

    def test_missing_price_does_not_substitute_another(self):
        self.client.prices = ["4.99"]
        with self.assertRaisesRegex(StoreError, "5.99 PLN"):
            self.configure()
        self.assertEqual(self.created("subscriptionPrices"), [])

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
