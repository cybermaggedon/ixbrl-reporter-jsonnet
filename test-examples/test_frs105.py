"""Reconcile the example's FRS 105 calculations before display rounding."""

import json
import shutil
import sqlite3
import subprocess
import tempfile
import unittest
from contextlib import closing
from pathlib import Path

from ixbrl_reporter.accounts_piecash import Accounts
from ixbrl_reporter.config import Config
from ixbrl_reporter.data_source import DataSource


class ExampleAccounts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        output = subprocess.check_output(
            ["jsonnet", "-J", ".", "example-accts/example-accts-full.jsonnet"]
        )
        cls.config = Config.makevalue(json.loads(output))
        cls.book = cls.config.get("accounts.file")

    def results(self, path):
        ledger = Accounts(str(path), self.config.get("metadata.accounting.currency"))
        with ledger.book:
            source = DataSource(self.config, ledger)
            return {
                period.end.year: source.perform_computations(period)
                for period in source.get_periods()
            }

    def check_profit(self, years):
        # Equity uses the entire Income and Expenses trees, independently of
        # the P&L categories. Exclude capital issued and dividends paid.
        current = years[2020]
        change = (
            current["total-capital-and-reserves"].value
            - years[2019]["total-capital-and-reserves"].value
        )
        earnings = change - current["shares-issued"].value - current["dividends-paid"].value
        self.assertAlmostEqual(current["profit"].value, earnings, places=2)

    def test_profit_matches_equity(self):
        self.check_profit(self.results(self.book))

    def reclassify(self, moves):
        # Exercise accounts with no postings in the original example.
        with tempfile.TemporaryDirectory() as folder:
            path = shutil.copyfile(self.book, Path(folder) / "example.gnucash")
            with closing(sqlite3.connect(path)) as db, db:
                for old, new in moves.items():
                    moved = db.execute(
                        """UPDATE splits SET account_guid = (SELECT guid FROM accounts WHERE name = ?)
                           WHERE account_guid = (SELECT guid FROM accounts WHERE name = ?)
                           AND tx_guid IN (SELECT guid FROM transactions WHERE post_date LIKE '2020-%')""",
                        (new, old),
                    )
                    self.assertEqual(moved.rowcount, 1, old)
            return self.results(path)

    def test_miscellaneous_income(self):
        years = self.reclassify({"Interest": "Misc"})
        self.check_profit(years)
        self.assertAlmostEqual(years[2020]["other-operating-income"].value, 98, places=2)
        self.assertAlmostEqual(years[2020]["profit"].value, 1723.08, places=2)

    def test_other_expenses(self):
        years = self.reclassify({
            "Office": "Director's Fees",
            "Sundries": "Other non-VAT expenses",
            "Bank Charges": "EU Reverse VAT",
        })
        self.check_profit(years)

    def test_cash_flow_matches_closing_cash(self):
        prior = self.results(self.book)[2019]
        self.assertAlmostEqual(prior["cash-at-end-of-year"].value, prior["cash"].value, places=2)
        self.assertAlmostEqual(prior["cash-at-end-of-year"].value, 6073.39, places=2)


if __name__ == "__main__":
    unittest.main()
