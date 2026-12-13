#!/usr/bin/env python3
"""Testy harmonogramu cen Pro bez połączenia z Apple."""
from contextlib import redirect_stdout
from datetime import date
import io
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci" / "ios"))
import promotion as promo  # noqa: E402
from store_api import StoreAPI, StoreError, resource  # noqa: E402

START = "2027-02-01"
POL = {"id": "POL", "type": "territories"}
USA = {"id": "USA", "type": "territories"}


def point(sid, amount):
    return {"type": "subscriptionPricePoints", "id": sid + "-" + amount, "attributes": {"customerPrice": amount}}


def price(sid, amount, start=None, territory=POL):
    data = resource("subscriptionPrices", {"planType": "UPFRONT", "startDate": start, "preserved": False},
                    {"territory": territory, "subscriptionPricePoint": point(sid, amount)})
    return {**data, "id": sid + amount}


class Apple:
    """Mock na granicy HTTP. Dozwolone wyłącznie POST polskich cen i GET."""

    def __init__(self):
        self.posts = []
        self.ignore_post = False
        self.fail_on = None
        self.subs = []
        self.data = {
            "/v1/apps": [{"id": "app", "attributes": {"bundleId": "com.miho120.MyMultiParcels"}}],
            "/v1/apps/app/subscriptionGroups": [{"id": "g", "attributes": {"referenceName": "Multi Parcels Pro"}}],
            "/v1/subscriptionGroups/g/subscriptions": self.subs,
            "/v1/territories": [POL, USA],
        }
        for sid, period, old, new in (("monthly", "ONE_MONTH", "5.99", "9.99"),
                                      ("yearly", "ONE_YEAR", "29.99", "59.99")):
            self.subs.append({"type": "subscriptions", "id": sid, "attributes": {
                "productId": "com.miho120.MyMultiParcels.pro." + sid, "subscriptionPeriod": period,
                "groupLevel": 1, "state": "READY_TO_SUBMIT"}})
            root = "/v1/subscriptions/" + sid
            self.data[root + "/versions"] = [{"attributes": {"state": "READY_FOR_REVIEW"}}]
            self.data[root + "/planAvailabilities"] = [resource("subscriptionPlanAvailabilities", {
                "planType": "UPFRONT", "availableInNewTerritories": False}, {"availableTerritories": [POL]})]
            self.data[root + "/introductoryOffers"] = [{"attributes": {
                "offerMode": "FREE_TRIAL", "duration": "TWO_WEEKS", "numberOfPeriods": 1}}]
            self.data[root + "/pricePoints"] = [point(sid, val) for val in ("4.99", old, new)]
            self.data[root + "/prices"] = [price(sid, old), price(sid, "1.99", territory=USA)]

    def request(self, method, path, params=None, body=None):
        if method == "GET":
            if path.startswith("/v1/subscriptions/") and path.count("/") == 3:
                return 200, {"data": next(s for s in self.subs if path.endswith("/" + s["id"]))}
            if path.endswith("/pricePoints"):
                assert params["filter[territory]"] == "POL"
                assert params["filter[planType]"] == "UPFRONT"
            if path.endswith("/prices"):
                assert params["filter[planType]"] == "UPFRONT"
            return 200, {"data": self.data[path]}
        if (method, path) != ("POST", "/v1/subscriptionPrices"):
            raise AssertionError((method, path))
        data = body["data"]
        rel = data["relationships"]
        sid = rel["subscription"]["data"]["id"]
        if sid == self.fail_on:
            return 409, {"errors": [{"detail": "Locked"}]}
        self.posts.append(data)
        if not self.ignore_post:
            pid = rel["subscriptionPricePoint"]["data"]["id"]
            rows = self.data["/v1/subscriptions/" + sid + "/prices"]
            rows[0]["attributes"]["preserved"] = data["attributes"]["preserveCurrentPrice"]
            rows.append(price(sid, pid.split("-")[1], data["attributes"]["startDate"]))
        return 201, {"data": {"type": "subscriptionPrices", "id": sid}}


class PromotionTests(unittest.TestCase):
    def setUp(self):
        for guard in (patch.dict(os.environ, APP_BUNDLE_ID=""), patch.object(promo.time, "sleep"),
                      redirect_stdout(io.StringIO())):
            guard.__enter__()
            self.addCleanup(guard.__exit__, None, None, None)
        self.clock = patch.object(promo, "_today", return_value=date(2027, 1, 1))
        self.today = self.clock.start()
        self.addCleanup(self.clock.stop)
        self.apple = Apple()
        self.api = StoreAPI(self.apple)
        self.rows = self.apple.data["/v1/subscriptions/yearly/prices"]

    def apply(self):
        promo.schedule(self.api, apply=True)

    def test_preview_and_no_future_writes(self):
        self.assertEqual(promo.STANDARD_FROM, START)
        promo.schedule(self.api)
        for today in (date(2027, 2, 1), date(2027, 2, 2)):
            self.today.return_value = today
            with self.assertRaises(StoreError):
                self.apply()
        self.assertEqual(self.apple.posts, [])

    def test_write_once_verify_prices_and_preservation_requested(self):
        self.apply()
        self.apply()
        self.assertEqual(len(self.apple.posts), 2)
        for data, sid, regular in zip(self.apple.posts, ("monthly", "yearly"), ("9.99", "59.99")):
            self.assertEqual(data, resource("subscriptionPrices",
                {"preserveCurrentPrice": True, "planType": "UPFRONT", "startDate": START},
                {"subscription": {"type": "subscriptions", "id": sid}, "territory": POL,
                 "subscriptionPricePoint": point(sid, regular)}))
        for sub in self.apple.subs:
            promo.verify_configured_prices(self.api, sub, date.fromisoformat(START))
        self.assertEqual(len(self.apple.posts), 2)

    def test_refuse_all_on_any_bad_second_plan(self):
        for key in ("versions", "introductoryOffers", "planAvailabilities", "pricePoints", "prices"):
            with self.subTest(key=key):
                target = self.apple.data["/v1/subscriptions/yearly/" + key]
                item = target.pop()
                with self.assertRaises(StoreError):
                    self.apply()
                target.append(item)
        self.apple.subs[1]["attributes"]["state"] = "APPROVED"
        with self.assertRaises(StoreError):
            self.apply()
        self.apple.subs.pop()
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual(self.apple.posts, [])

    def test_refuse_wrong_offer_and_sales_outside_poland(self):
        root = "/v1/subscriptions/yearly/"
        trial = self.apple.data[root + "introductoryOffers"][0]["attributes"]
        trial["duration"] = "ONE_WEEK"
        with self.assertRaises(StoreError):
            self.apply()
        trial["duration"] = "TWO_WEEKS"
        plan = self.apple.data[root + "planAvailabilities"][0]
        plan["relationships"]["availableTerritories"]["data"].append(USA)
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual(self.apple.posts, [])

    def test_refuse_in_review_and_ambiguous_price_points(self):
        root = "/v1/subscriptions/yearly/"
        version = self.apple.data[root + "versions"][0]["attributes"]
        version["state"] = "WAITING_FOR_REVIEW"
        with self.assertRaises(StoreError):
            self.apply()
        version["state"] = "READY_FOR_REVIEW"
        self.apple.data[root + "pricePoints"].append(point("another", "59.9900"))
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual(self.apple.posts, [])

    def test_conflicts_never_overwrite_another_schedule(self):
        for extra in (price("yearly", "59.99", "2027-03-01"), price("yearly", "29.99"),
                      price("yearly", "4.99"), price("yearly", "59.99", None)):
            self.rows.append(extra)
            with self.assertRaises(StoreError):
                self.apply()
            self.rows.pop()
        self.rows[0] = price("yearly", "4.99")
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual(self.apple.posts, [])

    def test_silent_201_failure_cannot_trigger_retry_of_write(self):
        self.apple.ignore_post = True
        with self.assertRaises(StoreError):
            self.apply()
        self.assertEqual(len(self.apple.posts), 1)
        with self.assertRaises(StoreError):
            promo.verify_configured_prices(self.api, self.apple.subs[0], START)

    def test_resume_partial_without_duplicate(self):
        self.apple.fail_on = "yearly"
        with self.assertRaises(StoreError):
            self.apply()
        self.apple.fail_on = None
        self.apply()
        self.assertEqual([p["relationships"]["subscription"]["data"]["id"] for p in self.apple.posts],
                         ["monthly", "yearly"])

    def test_preservation_is_required_as_soon_as_apple_shows_the_schedule(self):
        self.apply()
        for flag in (False, None):
            self.rows[0]["attributes"]["preserved"] = flag
            with self.assertRaisesRegex(StoreError, "odnowieniu"):
                self.apply()
            for day in (date(2027, 1, 31), date(2027, 2, 1), date(2027, 2, 2)):
                self.today.return_value = day
                with self.assertRaisesRegex(StoreError, "odnowieniu"):
                    promo.verify_configured_prices(self.api, self.apple.subs[1])
            self.today.return_value = date(2027, 1, 1)
        self.assertEqual(len(self.apple.posts), 2)

    def test_post_switch_readback_with_or_without_preserved_subscribers(self):
        self.apply()
        self.today.return_value = date(2027, 2, 2)
        yearly = self.apple.subs[1]
        promo.verify_configured_prices(self.api, yearly)
        self.rows.pop(0)
        promo.verify_configured_prices(self.api, yearly)
        self.assertEqual(len(self.apple.posts), 2)


if __name__ == "__main__":
    unittest.main()
