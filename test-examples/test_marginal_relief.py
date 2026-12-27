"""Standard-rate UK marginal relief, including the amounts actually tagged."""

import json
import runpy
import subprocess
import sys
import tempfile
import unittest
from datetime import date
from decimal import Decimal
from pathlib import Path
from xml.etree import ElementTree


PREPARE = Path("prepare-marginal-relief.py").resolve()
calculate = runpy.run_path(str(PREPARE))["calculate"]
REPORT = '''
    local lib = import "lib/uk-corptax.libsonnet";
    local periods = std.extVar("periods");
    local sample = import "test-examples/metadata-ct.jsonnet";
    local c = {metadata: sample + {
        accounting +: {periods: periods},
        tax: {utr: sample.tax.utr} + std.extVar("tax"),
    }};
    lib.from_element_def({
        element: "corptax", title: "Tax", accounts_kind: "csv", accounts_file: "book.csv",
        elements: [{element: "composite", id: "report", elements: [
            {element: "detailed-profit-and-loss"}, {element: "tax-calculation"},
        ] + (if !std.extVar("worksheetsOnly") then [
            {element: "front-page"}, {element: "profits"}, {element: "tax-chargeable"},
        ] else []),
        }],
    }, c).with_metadata(c.metadata)
'''


class MarginalRelief(unittest.TestCase):
    def test_limits_and_augmented_profits(self):
        start, end = date(2025, 4, 1), date(2026, 3, 31)
        for profit, associated, exempt, rate, pence in [
            (0, 0, 0, 19, 0), (50000, 0, 0, 19, 0), (50001, 0, 0, 25, 299999),
            (249999, 0, 0, 25, 2), (250000, 0, 0, 25, 0), (260000, 0, 0, 25, 0),
            (4250, 7, 2000, 19, 0), (55000, 2, 0, 25, 42500),
            (90000, 0, 8000, 25, 209388), (40000, 0, 20000, 25, 190000),
        ]:
            with self.subTest(profit=profit, associated=associated, exempt=exempt):
                _, actual, _, relief = calculate(start, end, profit, associated, exempt)
                self.assertEqual((actual, relief), (rate, pence))

    def test_short_leap_year_and_transition(self):
        # 183 days of a 366-day financial year. The lower limit is exactly £25,000.
        for profit, rate, relief in [(25000, 19, 0), (25001, 25, 149999)]:
            _, first, _, pence = calculate(date(2023, 4, 1), date(2023, 9, 30), profit, 0, 0)
            self.assertEqual((first, pence), (rate, relief))
        # CTM03955: the 19% charge before April 2023 is not eligible for relief.
        self.assertEqual(calculate(date(2023, 1, 1), date(2023, 12, 31), 175000, 2, 0)[1:], (19, 25, 0))

    def test_invalid_inputs(self):
        for associated, exempt in [(-1, 0), (0.5, 0), (True, 0), (0, -1)]:
            with self.assertRaises(ValueError):
                calculate(date(2025, 4, 1), date(2026, 3, 31), 60000, associated, exempt)
        with self.assertRaises(ValueError):
            calculate(date(2025, 4, 1), date(2026, 4, 1), 60000, 0, 0)

    def render(self, periods, tax, transactions, *, worksheets_only=False, report=REPORT):
        automatic = tax["fy1"]["rate"] == "auto"
        if automatic:
            tax = {"period": periods[0], **tax}
        config = subprocess.check_output([
            "jsonnet", "-J", ".", "-e", report,
            "--ext-code", "periods=" + json.dumps(periods), "--ext-code", "tax=" + json.dumps(tax),
            "--ext-code", "worksheetsOnly=" + json.dumps(worksheets_only),
        ], stderr=subprocess.PIPE)
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            (path / "book.csv").write_text("Date,Transaction ID,Description,Full Account Name,Amount Num.\n" + transactions)
            if automatic:
                config = subprocess.check_output([sys.executable, str(PREPARE)], input=config,
                                                 cwd=path, stderr=subprocess.PIPE)
            (path / "report.json").write_bytes(config)
            xml = subprocess.check_output(["ixbrl-reporter", "report.json", "report", "ixbrl"], cwd=path)
        return ElementTree.fromstring(xml)

    def contexts_ending(self, report, end):
        return {c.get("id") for c in report.findall(".//{*}context")
                if c.findtext("{*}period/{*}endDate") == end}

    def check_facts(self, report, end, **expected):
        contexts = self.contexts_ending(report, end)
        for concept, amount in expected.items():
            with self.subTest(concept=concept, end=end):
                facts = report.findall(f".//*[@name='ct-comp:{concept}']")
                values = {Decimal(f.get("sign", "") + f.text.replace(",", ""))
                          for f in facts if f.get("contextRef") in contexts}
                self.assertEqual(values, {Decimal(str(amount))})

    def turnover(self, report):
        # Box 145 reads the total, not a country or activity breakdown.
        ends = {c.get("id"): c.findtext("{*}period/{*}endDate")
                for c in report.findall(".//{*}context") if c.find(".//{*}segment") is None}
        return [(ends[f.get("contextRef")], Decimal(f.text.replace(",", "")))
                for f in report.findall(".//*[@name='uk-core:TurnoverRevenue']") if f.get("contextRef") in ends]

    def check_no_fy2(self, report, end):
        contexts = self.contexts_ending(report, end)
        for concept in ("FinancialYear2CoveredByTheReturn", "FY2FirstRateOfTax",
                        "FY2AmountOfProfitChargeableAtFirstRate", "FY2TaxAtFirstRate"):
            facts = report.findall(f".//*[@name='ct-comp:{concept}']")
            self.assertFalse(any(f.get("contextRef") in contexts for f in facts), concept)

    def test_adjusted_profit_and_comparative(self):
        report = self.render([
            {"name": "current", "start": "2025-04-06", "end": "2026-03-31"},
            {"name": "previous", "start": "2024-01-01", "end": "2024-12-31"},
        ], {
            "fy1": {"year": "2025", "rate": "auto"},
            "associated-companies": {"2026-03-31": 0, "2024-12-31": 1}, "exempt-distributions": 0,
        }, "01/07/25,1,Sales,Income:Sales,-62000\n,,,Bank,62000\n"
           "01/08/25,2,Asset,Assets:Capital Equipment:Computer Equipment,2000\n,,,Bank,-2000\n"
           "01/07/24,3,Sales,Income:Sales,-25000\n,,,Bank,25000\n")
        self.check_facts(report, "2026-03-31", FY1FirstRateOfTax=25,
                         TotalProfitsChargeableToCorporationTax=60000, CorporationTaxChargeable=15000,
                         MarginalRateReliefForRingFenceTradesPayable=2798.63,
                         CorporationTaxChargeablePayable=12201.37, NetCorporationTaxPayable=12201.37,
                         TaxPayable=12201.37)
        self.check_no_fy2(report, "2026-03-31")
        self.assertEqual(self.turnover(report), [("2026-03-31", 62000), ("2024-12-31", 25000)])
        # The comparative still includes both years' shares (£6,216 + £18,784).
        self.check_facts(report, "2024-12-31", FY1AmountOfProfitChargeableAtFirstRate=6216,
                         TotalProfitsChargeableToCorporationTax=25000, CorporationTaxChargeable=4750)

    def test_small_profits_rate_on_the_return(self):
        report = self.render([{"name": "return", "start": "2025-04-01", "end": "2026-03-31"}], {
            "fy1": {"year": "2025", "rate": "auto"}, "associated-companies": 1, "exempt-distributions": 0,
        }, "01/06/25,1,Sales,Income:Sales,-25000\n,,,Bank,25000\n")
        self.check_facts(report, "2026-03-31", FY1FirstRateOfTax=19, CorporationTaxChargeable=4750,
                         MarginalRateReliefForRingFenceTradesPayable=0, TaxPayable=4750)
        self.check_no_fy2(report, "2026-03-31")

    def test_limits_use_each_financial_year_length(self):
        # £12,445 exceeds £50,000 × 91/366, but not £50,000 × 91/365.
        for rate in ("auto", "//ref metadata.tax.fy1.rate"):
            with self.subTest(fy2_rate=rate):
                report = self.render([{"name": "return", "start": "2024-01-01", "end": "2024-06-30"}], {
                    "period": "//ref metadata.accounting.periods.0",
                    "fy1": {"year": "2023", "rate": "auto"}, "fy2": {"year": "2024", "rate": rate},
                    "associated-companies": 0, "exempt-distributions": 0,
                }, "01/06/24,1,Sales,Income:Sales,-24890\n,,,Bank,24890\n")
                self.check_facts(report, "2024-06-30", FY1FirstRateOfTax=25, FY2FirstRateOfTax=19,
                                 FY2AmountOfProfitChargeableAtFirstRate=12445,
                                 FY1TaxAtFirstRate=3111.25, FY2TaxAtFirstRate=2364.55,
                                 MarginalRateReliefForRingFenceTradesPayable=745.70, TaxPayable=4730.10)

    def test_return_facts_use_tax_period_not_worksheet_dates(self):
        report = self.render([{"name": "accounts", "start": "2020-01-01", "end": "2020-12-31"}], {
            "period": {"name": "return", "start": "2025-04-06", "end": "2026-03-31"},
            "fy1": {"year": "2025", "rate": "auto"}, "associated-companies": 0, "exempt-distributions": 0,
        }, "01/06/20,1,Sales,Income:Sales,-1000\n,,,Bank,1000\n"
           "01/07/25,2,Sales,Income:Sales,-60000\n,,,Bank,60000\n")
        # Keep the accounts period first: other facts can refer to periods[0].
        self.assertEqual(self.turnover(report), [("2020-12-31", 1000), ("2026-03-31", 60000)])
        self.check_facts(report, "2020-12-31", CorporationTaxChargeable=190)
        self.check_facts(report, "2026-03-31", FinancialYear1CoveredByTheReturn=2025,
                         FY1FirstRateOfTax=25, FY1TaxAtFirstRate=15000, TaxPayable=12201.37)

    def test_later_worksheet_cannot_replace_return_for_extraction(self):
        current = {"name": "return", "start": "2025-04-06", "end": "2026-03-31"}
        later = {"name": "later", "start": "2026-04-01", "end": "2026-09-30"}
        with self.assertRaises(subprocess.CalledProcessError) as error:
            self.render([current, later], {
                "fy1": {"year": "2025", "rate": "auto"},
                "associated-companies": 0, "exempt-distributions": 0,
            }, "01/07/25,1,Sales,Income:Sales,-60000\n,,,Bank,60000\n")
        self.assertIn(b"2026-09-30 is later than the tax return ending 2026-03-31", error.exception.stderr)

    def test_manual_worksheets_without_tax_period(self):
        report = self.render([{"name": "accounts", "start": "2024-01-01", "end": "2024-12-31"}], {
            "fy1": {"name": "FY1", "year": "2023", "start": "2024-01-01", "end": "2024-03-31", "rate": 19},
            "fy2": {"name": "FY2", "year": "2024", "start": "2024-04-01", "end": "2024-12-31", "rate": 25},
        }, "01/07/24,1,Sales,Income:Sales,-36600\n,,,Bank,36600\n", worksheets_only=True)
        self.assertEqual(self.turnover(report), [("2024-12-31", 36600)])
        self.check_facts(report, "2024-12-31", FY1TaxAtFirstRate=1729, FY2TaxAtFirstRate=6875,
                         CorporationTaxChargeable=8604)

    def test_manual_return_requires_matching_dates(self):
        prior = {"name": "previous", "start": "2020-01-01", "end": "2020-12-31"}
        current = {"name": "return", "start": "2024-01-01", "end": "2024-12-31"}
        later = {"name": "later", "start": "2025-01-01", "end": "2025-12-31"}
        tax = {
            "fy1": {"name": "FY1", "year": "2023", "start": "2024-01-01", "end": "2024-03-31", "rate": 25},
            "fy2": {"name": "FY2", "year": "2024", "start": "2024-04-01", "end": "2024-12-31", "rate": 25},
        }
        sales = ("01/06/20,1,Sales,Income:Sales,-1000\n,,,Bank,1000\n"
                 "01/07/24,2,Sales,Income:Sales,-60000\n,,,Bank,60000\n")
        explicit = dict(tax, period=current)
        for dates, settings, message in [
            ([prior], tax, b"Set metadata.tax.period explicitly"),
            ([prior], explicit, b"first worksheet period must match"),
            ([dict(current, start="2024-01-02")], explicit, b"first worksheet period must match"),
            ([current, later], explicit, b"Comparative worksheets must end before"),
        ]:
            with self.subTest(dates=dates, message=message):
                with self.assertRaises(subprocess.CalledProcessError) as error:
                    self.render(dates, settings, sales)
                self.assertIn(message, error.exception.stderr)

        # A late override must not leave the original dates validated while
        # changing the actual DPL to the earlier comparative.
        for override in ['+ {metadata +: {accounting +: {periods: [periods[1]]}}}',
                         '+ {metadata: c.metadata + {accounting +: {periods: [periods[1]]}}}']:
            with self.assertRaises(subprocess.CalledProcessError) as error:
                self.render([current, prior], explicit, sales, report=REPORT + override)
            self.assertIn(b"first worksheet period must match", error.exception.stderr)

        for period in (current, "//ref metadata.accounting.periods.0"):
            report = self.render([current, prior], dict(tax, period=period), sales)
            self.assertEqual(self.turnover(report), [("2024-12-31", 60000), ("2020-12-31", 1000)])
            self.check_facts(report, "2024-12-31", TotalProfitsChargeableToCorporationTax=60000,
                             TaxPayable=15000)

    def test_split_profit_half_pound_and_exempt_distributions(self):
        # Two equal halves of an odd profit must still sum to box 315.
        report = self.render([{"name": "return", "start": "2023-10-01", "end": "2024-09-30"}], {
            "fy1": {"year": "2023", "rate": "auto"}, "fy2": {"year": "2024", "rate": "auto"},
            "associated-companies": 0, "exempt-distributions": 19999,
        }, "01/06/24,1,Sales,Income:Sales,-40001\n,,,Bank,40001\n")
        self.check_facts(report, "2024-09-30", TotalProfitsChargeableToCorporationTax=40001,
                         FY1AmountOfProfitChargeableAtFirstRate=20001, FY2AmountOfProfitChargeableAtFirstRate=20000,
                         FY1FirstRateOfTax=25, FY2FirstRateOfTax=25, CorporationTaxChargeable=10000.25,
                         # Each half gives £950.02375, rounded separately to £950.02.
                         MarginalRateReliefForRingFenceTradesPayable=1900.04, TaxPayable=8100.21)


if __name__ == "__main__":
    unittest.main()
