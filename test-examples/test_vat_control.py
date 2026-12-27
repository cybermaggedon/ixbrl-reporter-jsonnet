"""Check the balance sheet and cash flows before display rounding."""

import json
import subprocess
import tempfile
import unittest
from pathlib import Path

from ixbrl_reporter.accounts_csv import Accounts
from ixbrl_reporter.config import Config
from ixbrl_reporter.data_source import DataSource


REPORT = '''
    local lib = (import "lib/frs102.libsonnet") + {
        accounts +: { line_inputs +: { "vat-control": std.extVar("control") } },
    };
    lib.components.frs102({}).with_accounts_kind("csv")
        .with_metadata(import "test-examples/metadata.jsonnet")
'''


def configure(paths):
    return subprocess.run([
        "jsonnet", "-J", ".", "--ext-code", "control=" + json.dumps(paths), "-e", REPORT,
    ], capture_output=True)


class VatControl(unittest.TestCase):
    def results(self, transactions, paths=("VAT:",)):
        config = configure(paths)
        self.assertEqual(config.returncode, 0, config.stderr)
        with tempfile.TemporaryDirectory() as tmp:
            book = Path(tmp) / "book.csv"
            book.write_text("Date,Transaction ID,Description,Full Account Name,Amount Num.\n" + transactions)
            source = DataSource(Config.makevalue(json.loads(config.stdout)), Accounts(book))
            return [source.perform_computations(period) for period in source.get_periods()]

    def test_credit_becomes_debit_after_billing(self):
        # Moving last year's £30 VAT to a supplier bill is not a cash payment.
        current, prior = self.results(
            "01/06/19,1,Sale,Income:Sales,-200\n,,,VAT:Output:Sales,-40\n,,,Bank Accounts,240\n"
            "02/06/19,2,Costs,Expenses:VAT Purchases:Office,50\n,,,VAT:Input,10\n,,,Bank Accounts,-60\n"
            "01/01/20,3,Bill,VAT:Liabilities,30\n,,,Accounts Payable,-30\n"
            "31/12/20,4,Costs,Expenses:VAT Purchases:Office,75\n,,,VAT:Input,15\n,,,Bank Accounts,-90\n"
        )
        self.assertEqual(prior["other-creditors"].value, -30)
        self.assertEqual(current["other-creditors"].value, 0)
        self.assertEqual(current["trade-creditors"].value, -30)
        self.assertEqual(current["trade-payables"].value, 0)
        self.assertEqual(current["trade-and-other-receivables"].value, -15)
        for result, cash, assets in [(prior, 180, 180), (current, 90, 105)]:
            self.assertEqual(result["current-assets"].value, assets)
            self.assertEqual(result["creditors-within-1-year"].value, -30)
            self.assertEqual(result["net-assets"].value, assets - 30)
            self.assertEqual(result["cash-at-end-of-year"].value, cash)

    def test_separate_refund_survives_settlement(self):
        current, prior = self.results(
            "01/06/19,1,Input VAT,VAT:Input,5\n,,,Bank Accounts,-5\n"
            "01/01/20,2,Refund due,VAT:Settlement:Input,-5\n,,,Assets:VAT Repayments Due,5\n",
            ["VAT:Input", "VAT:Output", "VAT:Settlement"],
        )
        self.assertEqual(prior["vat-receivable"].value, 5)
        self.assertEqual(current["vat-receivable"].value, 0)
        self.assertEqual(current["vat-refund-due"].value, 5)
        self.assertEqual(current["trade-and-other-receivables"].value, 0)

    def test_settled_pence_leave_neither_debtor_nor_creditor(self):
        for sign in (1, -1):
            current, prior = self.results(
                f"01/06/19,1,VAT,VAT:Input,{sign * 0.1}\n,,,Bank Accounts,{-sign * 0.1}\n"
                f"02/06/19,2,VAT,VAT:Input,{sign * 0.2}\n,,,Bank Accounts,{-sign * 0.2}\n"
                f"03/06/19,3,VAT,VAT:Output,{-sign * 0.3}\n,,,Bank Accounts,{sign * 0.3}\n"
            )
            self.assertEqual(prior["vat-payable"].value, 0)
            self.assertEqual(prior["vat-receivable"].value, 0)
            self.assertEqual(current["trade-payables"].value, 0)
            self.assertEqual(current["trade-and-other-receivables"].value, 0)

    def test_overlapping_controls(self):
        for paths in [["VAT", "VAT:Input"], ["VAT:Input", "VAT:Input UK"]]:
            result = configure(paths)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"overlapping VAT control accounts", result.stderr)


if __name__ == "__main__":
    unittest.main()
