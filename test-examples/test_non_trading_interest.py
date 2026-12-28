"""Render a credit and an unrelieved deficit in each period, using one config."""

import subprocess
import tempfile
import unittest
from decimal import Decimal
from pathlib import Path
from xml.etree import ElementTree


REPORT = '''
    local lib = (import "lib/uk-corptax.libsonnet") + {
        accounts +: { line_inputs +: { income: ["Income:Sales"] } },
    };
    local c = {metadata: import "test-examples/metadata-ct.jsonnet"};
    lib.from_element_def({
        element: "corptax", title: "Interest", accounts_kind: "csv", accounts_file: "book.csv",
        elements: [{element: "composite", id: "return", elements: [
            {element: "detailed-profit-and-loss"}, {element: "tax-calculation"},
        ]}],
    }, c).with_metadata(c.metadata)
'''


class NonTradingInterest(unittest.TestCase):
    def test_credit_and_deficit(self):
        config = subprocess.check_output([
            "jsonnet", "-J", ".", "-e", REPORT +
            '.with_non_trading_interest(bank=["Income:Bank"], non_bank=["Income:HMRC"])',
        ])
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "report.json").write_bytes(config)
            for years in [(20, 19), (19, 20)]:
                credit, debit = years
                (folder / "book.csv").write_text(
                    "Date,Transaction ID,Description,Full Account Name,Amount Num.\n"
                    f"01/06/{credit},1,Sales,Income:Sales,-1000\n,,,Bank,1000\n"
                    f"02/06/{credit},2,Interest,Income:Bank,-90\n,,,Bank,90\n"
                    f"03/06/{credit},3,Interest,Income:HMRC,-8\n,,,Bank,8\n"
                    f"01/06/{debit},4,Sales,Income:Sales,-1000\n,,,Bank,1000\n"
                    f"02/06/{debit},5,Reversal,Income:Bank,10\n,,,Bank,-10\n"
                )
                xml = subprocess.check_output(["ixbrl-reporter", "report.json", "return", "ixbrl"], cwd=tmp)
                report = ElementTree.fromstring(xml)
                for concept, values in [
                    ("ProfitLossPerAccounts", [1098, 990]),
                    ("AdjustmentsNon-tradingLoanRelationshipCreditsPerAccounts", [98, 0]),
                    ("AdjustmentsNon-tradingLoanRelationshipDebitsPerAccounts", [0, 10]),
                    ("NetTradingProfits", [1000, 1000]),
                    ("ProfitsAndGainsFromNon-tradingLoanRelationships", [98, 0]),
                    ("TotalProfitsChargeableToCorporationTax", [1098, 1000]),
                    ("CorporationTaxChargeable", [Decimal("208.62"), 190]),
                ]:
                    with self.subTest(years=years, concept=concept):
                        facts = report.findall(f".//*[@name='ct-comp:{concept}']")
                        actual = [Decimal(f.get("sign", "") + f.text.replace(",", "")) for f in facts]
                        self.assertEqual(actual, values if credit == 20 else values[::-1])

    def test_overlapping_accounts(self):
        for expr in [
            REPORT.replace('"Income:Sales"', '"Income"') + '.with_non_trading_interest(bank=["Income:Bank"])',
            REPORT + '.with_non_trading_interest(bank=["Income:Bank"], non_bank=["Income:Bank HMRC"])',
        ]:
            result = subprocess.run(["jsonnet", "-J", ".", "-e", expr], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("overlapping interest accounts", result.stderr)


if __name__ == "__main__":
    unittest.main()
