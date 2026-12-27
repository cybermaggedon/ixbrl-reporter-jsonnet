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
    local c = {metadata: (import "test-examples/metadata-ct.jsonnet") + {
        accounting +: {periods: periods},
        tax: std.extVar("tax") + {period: periods[0]},
    }};
    lib.from_element_def({
        element: "corptax", title: "Tax", accounts_kind: "csv", accounts_file: "book.csv",
        elements: [{element: "composite", id: "report", elements: [
            {element: "profits"}, {element: "tax-chargeable"}, {element: "tax-calculation"},
        ]}],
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

    def render(self, periods, tax, transactions):
        config = subprocess.check_output([
            "jsonnet", "-J", ".", "-e", REPORT,
            "--ext-code", "periods=" + json.dumps(periods), "--ext-code", "tax=" + json.dumps(tax),
        ])
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            (path / "book.csv").write_text("Date,Transaction ID,Description,Full Account Name,Amount Num.\n" + transactions)
            prepared = subprocess.check_output([sys.executable, str(PREPARE)], input=config, cwd=path)
            (path / "report.json").write_bytes(prepared)
            xml = subprocess.check_output(["ixbrl-reporter", "report.json", "report", "ixbrl"], cwd=path)
        return ElementTree.fromstring(xml)

    def check_facts(self, report, end, **expected):
        contexts = {c.get("id") for c in report.findall(".//{*}context")
                    if c.findtext("{*}period/{*}endDate") == end}
        for concept, amount in expected.items():
            with self.subTest(concept=concept, end=end):
                facts = report.findall(f".//*[@name='ct-comp:{concept}']")
                values = {Decimal(f.get("sign", "") + f.text.replace(",", ""))
                          for f in facts if f.get("contextRef") in contexts}
                self.assertEqual(values, {Decimal(str(amount))})

    def test_adjusted_profit_and_comparative(self):
        report = self.render([
            {"name": "current", "start": "2025-04-06", "end": "2026-03-31"},
            {"name": "previous", "start": "2024-04-01", "end": "2025-03-31"},
        ], {
            "fy1": {"year": "2025", "rate": "auto"},
            "associated-companies": {"2026-03-31": 0, "2025-03-31": 1}, "exempt-distributions": 0,
        }, "01/07/25,1,Sales,Income:Sales,-62000\n,,,Bank,62000\n"
           "01/08/25,2,Asset,Assets:Capital Equipment:Computer Equipment,2000\n,,,Bank,-2000\n"
           "01/07/24,3,Sales,Income:Sales,-25000\n,,,Bank,25000\n")
        self.check_facts(report, "2026-03-31", FY1FirstRateOfTax=25,
                         TotalProfitsChargeableToCorporationTax=60000, CorporationTaxChargeable=15000,
                         MarginalRateReliefForRingFenceTradesPayable=2798.63,
                         CorporationTaxChargeablePayable=12201.37, NetCorporationTaxPayable=12201.37,
                         TaxPayable=12201.37)
        self.check_facts(report, "2025-03-31", TotalProfitsChargeableToCorporationTax=25000,
                         CorporationTaxChargeable=4750)

    def test_small_profits_rate_on_the_return(self):
        report = self.render([{"name": "return", "start": "2025-04-01", "end": "2026-03-31"}], {
            "fy1": {"year": "2025", "rate": "auto"}, "associated-companies": 1, "exempt-distributions": 0,
        }, "01/06/25,1,Sales,Income:Sales,-25000\n,,,Bank,25000\n")
        self.check_facts(report, "2026-03-31", FY1FirstRateOfTax=19, CorporationTaxChargeable=4750,
                         MarginalRateReliefForRingFenceTradesPayable=0, TaxPayable=4750)

    def test_split_profit_half_pound_and_exempt_distributions(self):
        # Two equal halves of an odd profit must still sum to box 315.
        report = self.render([{"name": "return", "start": "2023-10-01", "end": "2024-09-30"}], {
            "fy1": {"year": "2023", "rate": "auto"}, "fy2": {"year": "2024", "rate": "auto"},
            "associated-companies": 0, "exempt-distributions": 19999,
        }, "01/06/24,1,Sales,Income:Sales,-40001\n,,,Bank,40001\n")
        self.check_facts(report, "2024-09-30", TotalProfitsChargeableToCorporationTax=40001,
                         FY1AmountOfProfitChargeableAtFirstRate=20001, FY2AmountOfProfitChargeableAtFirstRate=20000,
                         FY1FirstRateOfTax=25, FY2FirstRateOfTax=25, CorporationTaxChargeable=10000.25,
                         MarginalRateReliefForRingFenceTradesPayable=1900.05, TaxPayable=8100.20)


if __name__ == "__main__":
    unittest.main()
