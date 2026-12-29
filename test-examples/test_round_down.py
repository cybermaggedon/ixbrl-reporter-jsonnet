"""Check whole-pound truncation with a published ixbrl-reporter release."""

import subprocess
import tempfile
import unittest
from decimal import Decimal
from pathlib import Path
from xml.etree import ElementTree


# Map the receipt explicitly so this regression also runs without the
# optional non-trading interest helper. The trade must not lose a pound
# when (1000 + 24.07) - 24.07 produces 999.9999999999999.
REPORT = '''
    local interest = {kind: "line", period: "in-year", accounts: ["Income:Bank"]};
    local lib = (import "lib/uk-corptax.libsonnet") + {
        accounts +: {
            line_inputs +: { income: ["Income:Sales"] },
            compound_inputs +: {
                "profit-before-tax" +: [interest],
                "ct-trading-profits-raw" +: [{kind: "factor", factor: -1, input: interest}],
                "profits-before-other-deductions-and-reliefs" +: [interest],
            },
        },
    };
    local c = {metadata: import "test-examples/metadata-ct.jsonnet"};
    lib.from_element_def({
        element: "corptax", title: "Rounding", accounts_kind: "csv", accounts_file: "book.csv",
        elements: [{element: "composite", id: "report", elements: [{element: "tax-calculation"}]}],
    }, c).with_metadata(c.metadata)
'''


class RoundDown(unittest.TestCase):
    def test_whole_trading_profit_after_interest_deduction(self):
        config = subprocess.check_output(["jsonnet", "-J", ".", "-e", REPORT])
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "report.json").write_bytes(config)
            (folder / "book.csv").write_text(
                "Date,Transaction ID,Description,Full Account Name,Amount Num.\n"
                "01/06/20,1,Sales,Income:Sales,-1000\n,,,Bank,1000\n"
                "02/06/20,2,Interest,Income:Bank,-24.07\n,,,Bank,24.07\n"
                "01/06/19,3,Sales,Income:Sales,-1000\n,,,Bank,1000\n"
                "02/06/19,4,Interest,Income:Bank,-24.07\n,,,Bank,24.07\n"
                "03/06/19,5,Equipment,Assets:Capital Equipment:Computer Equipment,990\n,,,Bank,-990\n"
            )
            xml = subprocess.check_output(["ixbrl-reporter", "report.json", "report", "ixbrl"], cwd=tmp)
        report = ElementTree.fromstring(xml)
        for concept, expected in [
            ("NetTradingProfits", [1000, 10]),
            ("TotalProfitsChargeableToCorporationTax", [1024, 34]),
            ("CorporationTaxChargeable", [Decimal("194.56"), Decimal("6.46")]),
        ]:
            with self.subTest(concept=concept):
                facts = report.findall(f".//*[@name='ct-comp:{concept}']")
                self.assertEqual([Decimal(f.text.replace(",", "")) for f in facts], expected)


if __name__ == "__main__":
    unittest.main()
