"""Check the interest split using the example GnuCash book and small CSV ledgers."""

import csv
import json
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
RECEIPTS = "profits-and-gains-from-non-trading-loan-relationships"
DEDUCTION = "adjustments-non-trading-loan-relationship-credits-per-accounts"
INTEREST = '.with_non_trading_interest(bank=["Income:Interest"])'

REPORT = '''
    local lib = (import "lib/uk-corptax.libsonnet") + {
        accounts +: { line_inputs +: { income: ["Income:Sales"] } },
    };
    local c = { metadata: import "test-examples/metadata-ct.jsonnet" };
    local config = lib.from_element_def({
        element: "corptax", accounts_file: "example2.gnucash", accounts_kind: "piecash",
        title: "Non-trading interest",
        elements: [{ element: "composite", id: "report", elements: [
            { element: "detailed-profit-and-loss" },
            { element: "tax-calculation" },
        ] }],
    }, c).with_metadata(c.metadata);
'''


def generate(expr):
    return subprocess.run(["jsonnet", "-J", ".", "-e", expr], capture_output=True, text=True)


def render(expr):
    config = subprocess.check_output(["jsonnet", "-J", ".", "-e", expr])
    with tempfile.TemporaryDirectory() as temp:
        path = Path(temp) / "report.json"
        path.write_bytes(config)
        xml = subprocess.check_output(["ixbrl-reporter", str(path), "report", "ixbrl"])
    return ElementTree.fromstring(xml)


def csv_book(folder, entries):
    path = Path(folder) / "ledger.csv"
    with path.open("w", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(["Date", "Transaction ID", "Description", "Full Account Name", "Amount Num."])
        for n, (account, receipt) in enumerate(entries):
            writer.writerow(["01/06/20", n, "Receipt", account, -Decimal(receipt)])
            writer.writerow(["", "", "", "Bank", receipt])
    return REPORT + 'config.with_accounts_kind("csv").with_accounts_file(' + json.dumps(str(path)) + ')'


def override(row, changes):
    return ''' + { report +: { computations: [
        if row.id == "%s" then row + %s else row
        for row in super.computations
    ] } }''' % (row, changes)


def amounts(report, tag):
    return [Decimal(f.get("sign", "") + f.text.replace(",", ""))
            for f in report.findall(f".//*[@name='{tag}']")]


class NonTradingInterest(unittest.TestCase):
    def assert_rejected(self, expr, message):
        result = generate(expr)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(message, result.stderr)

    def test_fractional_interest_preserves_whole_trading_profit(self):
        with tempfile.TemporaryDirectory() as temp:
            for interest in ("24.06", "24.07"):
                with self.subTest(interest=interest):
                    base = csv_book(temp, [("Income:Sales", "1000"), ("Income:Interest", interest)])
                    report = render(base + INTEREST)
                    self.assertEqual(amounts(report, CREDIT)[0], Decimal(interest))
                    self.assertEqual(amounts(report, ADJUSTMENT)[0], -Decimal(interest))
                    self.assertEqual(amounts(report, "ct-comp:NetTradingProfits")[0], 1000)
                    self.assertEqual(amounts(report, "ct-comp:TotalProfitsChargeableToCorporationTax")[0], 1024)
                    self.assertEqual(amounts(report, "ct-comp:CorporationTaxChargeable")[0], Decimal("194.56"))

    def test_cancelling_pence_are_not_a_deficit(self):
        with tempfile.TemporaryDirectory() as temp:
            base = csv_book(temp, [("Income:Sales", "1000"), ("Income:Interest", "0.30"),
                                   ("Income:Interest", "-0.10"), ("Income:Interest", "-0.20")])
            report = render(base + INTEREST)
            self.assertEqual(amounts(report, CREDIT), [])
            self.assertEqual(amounts(report, BANK), [])
            self.assertEqual(amounts(report, "ct-comp:NetTradingProfits")[0], 1000)

    def test_rejects_bypassed_interest(self):
        bypass = override("profit-loss-per-accounts", '{ inputs: ["gross-profit-raw", "total-costs"] }')
        self.assert_rejected(REPORT + "(config" + bypass + ")" + INTEREST, "profit-loss-per-accounts")
        self.assert_rejected(REPORT + "config" + INTEREST + bypass, "profit-loss-per-accounts")
        for row in ("ct-net-trading-profits", "profits-before-charges-and-group-relief",
                    "total-profits-chargeable-to-corporation-tax-raw"):
            with self.subTest(row=row):
                self.assert_rejected(REPORT + "config" + INTEREST + override(row, '{ inputs: ["income"] }'), row)

    def test_credit_and_adjustment_cannot_be_redefined(self):
        for row, change in [
            (RECEIPTS, '{ inputs: ["bank-interest-received", "bank-interest-received"] }'),
            (DEDUCTION, "{ factor: 1 }"),
            (DEDUCTION, '{ input: "income" }'),
            (RECEIPTS, "{ minimum: -100 }"),
        ]:
            with self.subTest(row=row, change=change):
                self.assert_rejected(REPORT + "config" + INTEREST + override(row, change), "credit or adjustment")

    def test_required_breakdowns(self):
        for sheet, row in [("tax-calculation", "ct-trading-profits-raw"),
                           ("detailed-profit-and-loss", "profit-before-tax")]:
            with self.subTest(sheet=sheet):
                base = REPORT + "config" + INTEREST
                sheet_edit = '''.replace_worksheet("%s", {
                    id: "%s", kind: "simple", computations: ["%s"],
                })''' % (sheet, sheet, RECEIPTS)
                self.assert_rejected(base + sheet_edit, sheet + " worksheet")
                self.assert_rejected(base + override(row, '{ kind: "sum" }'), sheet + " worksheet")
                self.assert_rejected(base + override(row, '{ "hide-breakdown": true }'), sheet + " worksheet")

    def test_csv_prefix_overlap(self):
        with tempfile.TemporaryDirectory() as temp:
            base = csv_book(temp, [("Income:Interest", "20"), ("Income:Interest HMRC", "10")])
            args = '.with_non_trading_interest(bank=["Income:Interest"], non_bank=["Income:Interest HMRC"])'
            self.assert_rejected(base + args, "interest accounts")
            self.assert_rejected(REPORT + "config" + args + '.with_accounts_kind("csv")', "interest accounts")
            # The same two names are siblings for the hierarchical backends.
            for kind in ("piecash", "gnucash"):
                generate(REPORT + 'config.with_accounts_kind("' + kind + '")' + args).check_returncode()
            report = render(base + INTEREST)
            self.assertEqual(amounts(report, CREDIT)[0], 30)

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
                self.assert_rejected(
                    '(import "lib/uk-corptax.libsonnet").components.corptax({})'
                    '.with_non_trading_interest(' + args + ')', "interest accounts"
                )

    def test_later_overrides_cannot_drop_or_duplicate_interest(self):
        base = REPORT + "config" + INTEREST
        for edit, message in [
            ('.include_computations([lib.group("profit-before-tax", "Profit").in_year()])',
             'profit computations'),
            ('.replace_worksheet("tax-calculation", {id:"tax-calculation", computations:["ct-tax-total"]})',
             'tax-calculation worksheet'),
            ('.include_computations([lib.line("income", "All income").in_year() + {accounts:["Income"]}])',
             'interest accounts'),
        ]:
            with self.subTest(edit=edit):
                self.assert_rejected(base + edit, message)


if __name__ == "__main__":
    unittest.main()
