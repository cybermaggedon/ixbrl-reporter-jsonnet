"""The displayed trade subtotal and rounded company profit are different facts."""

import subprocess
import tempfile
import unittest
from decimal import Decimal
from pathlib import Path
from xml.etree import ElementTree


REPORT = '''
    local lib = import "lib/uk-corptax.libsonnet";
    local sample = import "test-examples/metadata-ct.jsonnet";
    local c = {metadata: sample + {accounting +: {periods +: [
        {name: "2018", start: "2018-01-01", end: "2018-12-31"},
    ]}}};
    lib.from_element_def({
        element: "corptax", title: "Adjusted results", accounts_kind: "csv", accounts_file: "book.csv",
        elements: [{element: "composite", id: "report", elements: [
            {element: "profits"}, {element: "tax-calculation"},
        ]}],
    }, c).with_metadata(c.metadata)
'''


class AdjustedProfit(unittest.TestCase):
    def test_trade_subtotal_by_period(self):
        config = subprocess.check_output(["jsonnet", "-J", ".", "-e", REPORT])
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "report.json").write_bytes(config)
            # The allowance turns a profit into a loss in 2019 and leaves exactly zero in 2018.
            (folder / "book.csv").write_text(
                "Date,Transaction ID,Description,Full Account Name,Amount Num.\n"
                "01/06/20,1,Sales,Income:Sales,-1000\n,,,Bank,1000\n"
                "02/06/20,2,Office,Expenses:VAT Purchases:Office,99.76\n,,,Bank,-99.76\n"
                "03/06/20,3,Equipment,Assets:Capital Equipment:Computer Equipment,200\n,,,Bank,-200\n"
                "01/06/19,4,Sales,Income:Sales,-1000\n,,,Bank,1000\n"
                "02/06/19,5,Office,Expenses:VAT Purchases:Office,0.25\n,,,Bank,-0.25\n"
                "03/06/19,6,Equipment,Assets:Capital Equipment:Computer Equipment,1200\n,,,Bank,-1200\n"
                "01/06/18,7,Sales,Income:Sales,-250\n,,,Bank,250\n"
                "02/06/18,8,Equipment,Assets:Capital Equipment:Computer Equipment,250\n,,,Bank,-250\n"
            )
            xml = subprocess.check_output(["ixbrl-reporter", "report.json", "report", "ixbrl"], cwd=tmp)
        report = ElementTree.fromstring(xml)

        contexts = {c.get("id"): c for c in report.findall(".//{*}context")}
        profit = "ct-comp:AdjustedProfitForThePeriod"
        loss = "ct-comp:AdjustedLossOfPeriod"
        rows = [[f for f in row.findall(".//{*}nonFraction") if f.get("name") in (profit, loss)]
                for row in report.findall(".//{*}tr")]
        (totals,) = [row for row in rows if row]
        self.assertEqual([f.get("name") for f in totals], [profit, loss, profit])
        self.assertEqual([f.text for f in totals], ["700.24", "200.25", "0.00"])
        for year, fact in zip((2020, 2019, 2018), totals):
            self.assertIsNone(fact.get("sign"))
            self.assertEqual(fact.get("unitRef"), "GBP")
            context = contexts[fact.get("contextRef")]
            self.assertEqual(context.findtext("{*}period/{*}endDate"), f"{year}-12-31")
            self.assertEqual({m.text for m in context.findall(".//{*}explicitMember")},
                             {"ct-comp:Trade", "ct-comp:Post-lossReform", "ct-comp:UK"})
            self.assertEqual(context.findtext(".//{*}typedMember/{*}BusinessNameDomain"), "Example Biz Ltd.")

        (company,) = report.findall(".//*[@name='ct-comp:AdjustedTradingProfitOfThisPeriod']")
        self.assertEqual(Decimal(company.text), 700)
        self.assertEqual(contexts[company.get("contextRef")].findtext(".//{*}explicitMember"), "ct-comp:Company")


if __name__ == "__main__":
    unittest.main()
