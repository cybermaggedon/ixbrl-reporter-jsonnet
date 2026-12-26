"""Check the interest split in rendered UK computations using example2.gnucash."""

import subprocess
import tempfile
import unittest
from decimal import Decimal
from pathlib import Path
from xml.etree import ElementTree


BANK = "dpl:BankInterestSimilarIncomeReceivable"
OTHER = "dpl:Non-bankInterestSimilarIncomeReceivable"
ADJUSTMENT = "ct-comp:AdjustmentsNon-tradingLoanRelationshipCreditsPerAccounts"
CREDIT = "ct-comp:ProfitsAndGainsFromNon-tradingLoanRelationships"

REPORT = '''
    local lib = (import "lib/uk-corptax.libsonnet") + {
        accounts +: { line_inputs +: { income: ["Income:Sales"] } },
    };
    local c = { metadata: import "test-examples/metadata-ct.jsonnet" };
    local config = lib.from_element_def({
        element: "corptax", accounts_file: "example2.gnucash", accounts_kind: "piecash",
        title: "Non-trading interest",
        elements: [{ element: "composite", id: "report", elements: [
            { element: "detailed-profit-and-loss" }, { element: "tax-calculation" },
        ] }],
    }, c).with_metadata(c.metadata);
'''


def render(expr):
    config = subprocess.check_output(["jsonnet", "-J", ".", "-e", expr])
    with tempfile.TemporaryDirectory() as temp:
        path = Path(temp) / "report.json"
        path.write_bytes(config)
        xml = subprocess.check_output(["ixbrl-reporter", str(path), "report", "ixbrl"])
    return ElementTree.fromstring(xml)


def amounts(report, tag):
    return [Decimal(f.get("sign", "") + f.text.replace(",", ""))
            for f in report.findall(f".//*[@name='{tag}']")]


class NonTradingInterest(unittest.TestCase):
    def test_bank_interest_and_comparative(self):
        report = render('import "example-ct/example-ct.jsonnet"')
        self.assertEqual(set(amounts(report, "uk-core:TurnoverRevenue")),
                         {Decimal("11520.12"), Decimal("6824.00")})
        self.assertEqual(amounts(report, BANK), [98, 142])
        self.assertEqual(amounts(report, OTHER), [])
        self.assertEqual(amounts(report, ADJUSTMENT), [-98, -142])
        self.assertEqual(amounts(report, CREDIT), [98, 142])
        for tag, kind in [(ADJUSTMENT, "Trade"), (CREDIT, "Company")]:
            for fact in report.findall(f".//*[@name='{tag}']"):
                ctx = report.find(f".//{{*}}context[@id='{fact.get('contextRef')}']")
                member = ctx.find(".//{*}explicitMember[@dimension='ct-comp:BusinessTypeDimension']")
                self.assertEqual(member.text, "ct-comp:" + kind)
                if tag == ADJUSTMENT:
                    name = ctx.find(".//{*}typedMember[@dimension='ct-comp:BusinessNameDimension']")
                    self.assertEqual("".join(name.itertext()).strip(), "Example Biz Ltd.")
                    self.assertEqual(
                        {m.text for m in ctx.findall(".//{*}explicitMember")},
                        {"ct-comp:Trade", "ct-comp:Post-lossReform", "ct-comp:UK"},
                    )

    def test_non_bank_interest_is_taxed_once(self):
        # The same trading activity, with and without the non-trading receipts.
        base = REPORT + "config"
        empty = render(base + '.with_non_trading_interest(bank=["Income:Misc"])')
        report = render(base + '.with_non_trading_interest(non_bank=["Income:Interest"])')
        for tag in (OTHER, BANK, ADJUSTMENT, CREDIT):
            self.assertEqual(amounts(empty, tag), [])
        self.assertEqual(amounts(report, OTHER), [98, 142])
        self.assertEqual(amounts(report, BANK), [])
        for tag in ("uk-core:TurnoverRevenue", "ct-comp:NetTradingProfits"):
            self.assertEqual(amounts(report, tag), amounts(empty, tag))
        for tag in ("uk-core:ProfitLossBeforeTax", "ct-comp:ProfitLossPerAccounts",
                    "ct-comp:TotalProfitsChargeableToCorporationTax"):
            current = amounts(report, tag)
            baseline = amounts(empty, tag)
            self.assertEqual([a - b for a, b in zip(current, baseline)], [98, 142])

    def test_rejects_double_counted_accounts(self):
        for args in ('bank=["Income:Interest"]',
                     'bank=["Deposits"], non_bank=["Deposits:Interest"]'):
            with self.subTest(args=args):
                result = subprocess.run([
                    "jsonnet", "-J", ".", "-e",
                    '(import "lib/uk-corptax.libsonnet").components.corptax({})'
                    '.with_non_trading_interest(' + args + ')',
                ], capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("interest accounts", result.stderr)

    def test_later_overrides_cannot_drop_or_duplicate_interest(self):
        base = REPORT + 'config.with_non_trading_interest(bank=["Income:Interest"])'
        for edit, message in [
            ('.include_computations([lib.group("profit-before-tax", "Profit").in_year()])',
             'profit computations'),
            ('.replace_worksheet("tax-calculation", {id:"tax-calculation", computations:["ct-tax-total"]})',
             'tax-calculation worksheet'),
            ('.include_computations([lib.line("income", "All income").in_year() + {accounts:["Income"]}])',
             'interest accounts'),
        ]:
            with self.subTest(edit=edit):
                result = subprocess.run(["jsonnet", "-J", ".", "-e", base + edit],
                                        capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(message, result.stderr)


if __name__ == "__main__":
    unittest.main()
