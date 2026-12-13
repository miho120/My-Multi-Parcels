from copy import deepcopy
from datetime import timedelta
from unittest import TestCase
from unittest.mock import Mock, call, patch

import catalog


class CatalogStatusTests(TestCase):
    def setUp(self):
        self.texts = {"pl-PL": {}, "en-US": {}}
        self.plans = [dict(catalog.plan(key, False), state="ACTIVE") for key in catalog.PLANS]
        self.data = {catalog.SUB: {
            "basePlans": self.plans,
            "listings": [{"languageCode": code} for code in (*self.texts, "fr-FR")],
        }}
        for key in catalog.PLANS:
            path = f"{catalog.SUB}/basePlans/{key}/offers/trial-{key}"
            self.data[path] = dict(catalog.trial(key), state="ACTIVE")
        self.api = Mock(side_effect=lambda method, path, *, optional: self.data.get(path))

    def inspect(self, now=catalog.CUTOFF - timedelta(seconds=1)):
        before = deepcopy(self.data)
        with patch("builtins.print") as output:
            result = catalog.inspect_catalog(self.api, self.texts, now)
        self.output = " ".join(c.args[0] for c in output.call_args_list)
        self.assertEqual(self.data, before)
        return result

    def test_reads_both_trials_and_required_languages(self):
        offer = self.data[f"{catalog.SUB}/basePlans/annual/offers/trial-annual"]
        offer["phases"][0]["duration"] = "P2W"
        self.assertTrue(self.inspect())
        self.assertEqual(self.api.call_args_list, [call("GET", path, optional=True) for path in self.data])
        self.assertIn("5,99 zł", self.output)
        self.assertIn("29,99 zł", self.output)
        self.assertIn("Tłumaczenia Pro 2/2", self.output)

    def test_cutoff_never_writes_or_reports_unapplied_prices(self):
        self.assertFalse(self.inspect(catalog.CUTOFF))
        self.assertNotIn("59,99 zł", self.output)
        self.plans[:] = [dict(catalog.plan(key, True), state="ACTIVE") for key in catalog.PLANS]
        self.assertTrue(self.inspect(catalog.CUTOFF))
        self.assertIn("59,99 zł", self.output)

    def test_missing_subscription_or_translation(self):
        self.data[catalog.SUB]["listings"].pop(0)
        self.assertFalse(self.inspect())
        self.data.clear()
        self.assertFalse(self.inspect())

    def test_inactive_plan_and_invalid_trials(self):
        path = f"{catalog.SUB}/basePlans/monthly/offers/trial-monthly"
        for change in ({"state": "DRAFT"}, {"targeting": {}}, {"phases": []}):
            with self.subTest(change=change), patch.dict(self.data[path], change):
                self.assertFalse(self.inspect())
        with patch.dict(self.plans[0], state="DRAFT"):
            self.assertFalse(self.inspect())
        del self.data[path]
        self.assertFalse(self.inspect())
