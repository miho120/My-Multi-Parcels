"""Kolejność i zakres zmian dostępności w App Store Connect."""
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci" / "ios"))
import markets
from store_api import StoreAPI, StoreError


class MarketsTests(unittest.TestCase):
    def setUp(self):
        self.api = Mock()
        self.report = Mock()
        self.countries = {"POL", "DEU"}
        self.api.list.return_value = [{"type": "territories", "id": code} for code in self.countries]
        self.prices = self.start(patch.object(markets, "existing_prices", return_value={"monthly": [], "yearly": []}))
        self.free = self.start(patch.object(markets.release, "verify_free_download"))
        self.pro = self.start(patch.object(markets.subscriptions, "worldwide", return_value={
            product: self.countries.copy() for product in markets.promotion.PLANS}))
        self.downloads = self.start(patch.object(markets.release, "availability", return_value=self.countries))
        self.start(patch.dict(os.environ, APP_BUNDLE_ID=markets.promotion.BUNDLE))

    def start(self, patcher):
        self.addCleanup(patcher.stop)
        return patcher.start()

    def test_check_is_read_only_even_with_missing_markets(self):
        self.downloads.return_value = {"POL"}
        markets.run(self.api, self.report)
        self.assertFalse(self.pro.call_args.kwargs["apply"])
        self.assertFalse(self.downloads.call_args.kwargs["apply"])
        self.assertIn("1/2", self.report.notice.call_args.args[0])

    def test_paid_download_stops_before_pro(self):
        self.free.side_effect = StoreError("price")
        with self.assertRaises(StoreError):
            markets.run(self.api, self.report, apply=True)
        self.pro.assert_not_called()
        self.downloads.assert_not_called()

    def test_pro_must_be_confirmed_and_keep_original_prices(self):
        self.prices.side_effect = [{"monthly": [1]}, {"monthly": [2]}]
        with self.assertRaises(StoreError):
            markets.run(self.api, self.report, apply=True)
        self.prices.side_effect = None
        self.pro.return_value[next(iter(self.pro.return_value))].remove("DEU")
        with self.assertRaises(StoreError):
            markets.run(self.api, self.report, apply=True)
        self.downloads.assert_not_called()

    def test_apply_requires_all_downloads(self):
        self.downloads.return_value = {"POL"}
        with self.assertRaises(StoreError):
            markets.run(self.api, self.report, apply=True)
        self.downloads.return_value = self.countries
        markets.run(self.api, self.report, apply=True)
        self.assertTrue(self.pro.call_args.kwargs["apply"])
        self.assertTrue(self.downloads.call_args.kwargs["apply"])
        self.assertIn("2/2", self.report.notice.call_args.args[0])

    def test_pages_keep_included_data_and_reject_cycles(self):
        client = Mock()
        client.request.side_effect = [
            (200, {"data": [], "included": ["price"], "links": {"next": "/v1/test?cursor=2"}}),
            (200, {"data": [], "included": ["other"], "links": {"next": "/v1/test?cursor=2"}})]
        pages = StoreAPI(client).pages("/v1/test")
        self.assertEqual(next(pages)["included"], ["price"])
        self.assertEqual(next(pages)["included"], ["other"])
        with self.assertRaises(StoreError):
            next(pages)


if __name__ == "__main__":
    unittest.main()
