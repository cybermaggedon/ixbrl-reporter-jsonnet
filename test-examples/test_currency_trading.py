"""Compare exchange rates, operating flows and actual cash on a copy of the sample book."""

import copy
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from datetime import date
from decimal import Decimal
from pathlib import Path
from xml.etree import ElementTree

import piecash
from ixbrl_reporter.accounts_piecash import Accounts
from ixbrl_reporter.config import Config
from ixbrl_reporter.data_source import DataSource


REPORTS = '''
    local accounts = (import "test-examples/unaud-full.jsonnet").with_accounts_file("book.gnucash");
    local ct = import "lib/uk-corptax.libsonnet";
    local c = { metadata: import "test-examples/metadata-ct.jsonnet" };
    local tax = ct.from_element_def({
        element: "corptax", title: "FX", accounts_file: "book.gnucash", accounts_kind: "piecash",
        elements: [{element: "composite", id: "report", elements: [
            {element: "detailed-profit-and-loss"}, {element: "tax-calculation"},
        ]}],
    }, c).with_metadata(c.metadata);
    local micro = (import "test-examples/unaud-micro.jsonnet").with_accounts_file("book.gnucash");
    [accounts, accounts.with_currency_trading(), tax, tax.with_currency_trading(), micro.with_currency_trading()]
'''


class CurrencyTrading(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.configs = json.loads(subprocess.check_output(["jsonnet", "-J", ".", "-e", REPORTS]))

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.path = shutil.copyfile("example2.gnucash", self.folder / "book.gnucash")

    def add_fx(self, cash):
        with piecash.open_book(str(self.path), readonly=False, do_backup=False) as book:
            book.use_trading_accounts = True
            gbp = book.default_currency
            usd = piecash.Commodity("CURRENCY", "USD", "US Dollar", book=book)
            if cash:
                parent = book.accounts(name="Bank Accounts")
                source = parent.children(name="Current Account")
            else:
                parent = book.accounts(name="Owed To Us")
                source = book.accounts(name="UK", type="INCOME")
            dollars = piecash.Account("Dollars", "BANK" if cash else "ASSET", usd, parent=parent)
            piecash.Transaction(gbp, post_date=date(2019, 6, 1), splits=[
                piecash.Split(source, -80), piecash.Split(dollars, 80, quantity=100),
            ])
            for year, rate in [(2019, "0.75"), (2020, "0.82"), (2021, "0.90")]:
                book.add(piecash.Price(usd, gbp, date(year, 12, 31), Decimal(rate)))
            book.save()

    def prepare(self, config):
        return subprocess.run([sys.executable, str(Path("prepare-currency-trading.py").resolve())],
                              input=json.dumps(config), cwd=self.folder, capture_output=True, text=True)

    def assert_rejected(self, config, message):
        result = self.prepare(config)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(message, result.stderr)
        self.assertEqual(result.stdout, "")

    def render(self, config):
        prepared = self.prepare(config)
        self.assertEqual(prepared.returncode, 0, prepared.stderr)
        (self.folder / "prepared.json").write_text(prepared.stdout)
        return ElementTree.fromstring(subprocess.check_output(
            ["ixbrl-reporter", "prepared.json", "report", "ixbrl"], cwd=self.folder
        ))

    def results(self):
        configs = []
        for name, raw in zip(["base", "accounts", "trade", "tax"], self.configs):
            path = self.folder / (name + ".json")
            if "currency-trading" in raw:
                prepared = self.prepare(raw)
                self.assertEqual(prepared.returncode, 0, prepared.stderr)
                path.write_text(prepared.stdout)
            else:
                path.write_text(json.dumps(raw))
            configs.append(Config.load(str(path)))
        ledger = Accounts(str(self.path), "GBP")
        with ledger.book:
            sources = [DataSource(config, ledger) for config in configs]
            return {p.end.year: [s.perform_computations(p) for s in sources]
                    for p in sources[0].get_periods()}

    def test_foreign_cash_revalues_without_an_operating_flow(self):
        self.add_fx(cash=True)
        # A transfer between banks is not a cash flow. $100 bought for £80
        # is worth £75, then £82 with no further transactions.
        for year, results in self.results().items():
            change, cumulative = {2019: (-5, -5), 2020: (7, 2)}[year]
            plain, accounts, trade, tax = results
            self.assertAlmostEqual(accounts["profit"].value - plain["profit"].value, change)
            self.assertAlmostEqual(accounts["fx-gain"].value, max(0, change))
            self.assertAlmostEqual(accounts["fx-loss"].value, min(0, change))
            self.assertAlmostEqual(accounts["fx-on-cash"].value, change)
            self.assertAlmostEqual(accounts["net-cash-from-operating-activities"].value,
                                   plain["net-cash-from-operating-activities"].value)
            self.assertAlmostEqual(accounts["net-assets"].value, accounts["total-capital-and-reserves"].value)
            self.assertAlmostEqual(accounts["fx-closing"].value, cumulative)
            self.assertAlmostEqual(accounts["cash-at-end-of-year"].value, accounts["bank"].value)
            self.assertEqual(tax["ct-turnover"].value, trade["ct-turnover"].value)
            for key in ("profit-before-tax", "ct-trading-profits-raw"):
                self.assertAlmostEqual(tax[key].value - trade[key].value, change)

        for report, concept, expected in [
            ("tax", "dpl:OtherForeignExchangeLossGain", [-7, 5]),
            ("accounts", "uk-core:IncreaseDecreaseInCashCashEquivalentsFromForeignExchangeDifferences", [7, -5]),
        ]:
            xml = subprocess.check_output(["ixbrl-reporter", report + ".json", "report", "ixbrl"], cwd=self.folder)
            facts = ElementTree.fromstring(xml).findall(f".//*[@name='{concept}']")
            self.assertEqual([Decimal(f.get("sign", "") + f.text) for f in facts], expected)

    def test_unpaid_invoice_does_not_create_cash(self):
        self.add_fx(cash=False)
        results = self.results()
        for year, (plain, accounts, _, _) in results.items():
            self.assertAlmostEqual(accounts["cash-at-end-of-year"].value, accounts["bank"].value)
            self.assertAlmostEqual(accounts["fx-on-cash"].value, 0)
            self.assertAlmostEqual(accounts["fx-in-year"].value, -5 if year == 2019 else 7)
            if year == 2020:
                self.assertAlmostEqual(accounts["net-cash-from-operating-activities"].value,
                                       plain["net-cash-from-operating-activities"].value)

    def test_payment_converted_at_settlement_not_year_end(self):
        self.add_fx(cash=False)
        with piecash.open_book(str(self.path), readonly=False, do_backup=False) as book:
            usd = book.commodities(mnemonic="USD")
            cash = piecash.Account("USD bank", "BANK", usd, parent=book.accounts(name="Bank Accounts"))
            piecash.Transaction(usd, post_date=date(2020, 6, 1), splits=[
                piecash.Split(book.accounts(name="Dollars"), -100), piecash.Split(cash, 100),
            ])
            book.add(piecash.Price(usd, book.default_currency, date(2020, 5, 31), Decimal("0.79")))
            book.save()

        # The £75 opening debtor settles at £79; only the subsequent £3
        # revaluation of cash belongs outside operating cash flows.
        plain, accounts, _, _ = self.results()[2020]
        self.assertAlmostEqual(accounts["fx-on-cash"].value, 3)
        self.assertAlmostEqual(accounts["trade-and-other-receivables"].value -
                               plain["trade-and-other-receivables"].value, -7)
        self.assertAlmostEqual(accounts["cash-at-end-of-year"].value, accounts["bank"].value)

    def check_spent_dollars(self, kind, parent):
        self.add_fx(cash=True)
        with piecash.open_book(str(self.path), readonly=False, do_backup=False) as book:
            usd = book.commodities(mnemonic="USD")
            destination = piecash.Account("USD transfer", kind, usd, parent=book.accounts(name=parent))
            # Spending the full USD balance in USD creates no new trading split.
            piecash.Transaction(usd, post_date=date(2019, 7, 1), splits=[
                piecash.Split(book.accounts(name="Dollars"), -100), piecash.Split(destination, 100),
            ])
            book.save()
        for config in self.configs[1::2]:
            self.assert_rejected(config, "USD transfer")
            # Even an opening balance from before the first displayed period
            # would continue to revalue in 2020.
            later = copy.deepcopy(config)
            later["metadata"]["accounting"]["periods"] = later["metadata"]["accounting"]["periods"][:1]
            self.assert_rejected(later, "USD transfer")

    def test_spent_dollars_in_foreign_expense_account(self):
        self.check_spent_dollars("EXPENSE", "Expenses")

    def test_spent_dollars_in_foreign_equity_account(self):
        self.check_spent_dollars("EQUITY", "Equity")

    def test_foreign_closing_splits_are_not_cash_flows_or_ordinary_postings(self):
        self.add_fx(cash=True)
        with piecash.open_book(str(self.path), readonly=False, do_backup=False) as book:
            usd = book.commodities(mnemonic="USD")
            income = piecash.Account("USD sales", "INCOME", usd, parent=book.accounts(name="Income"))
            retained = piecash.Account("USD reserves", "EQUITY", usd, parent=book.accounts(name="Equity"))
            closing = piecash.Transaction(usd, post_date=date(2019, 12, 31), splits=[
                piecash.Split(income, 100), piecash.Split(retained, -100),
            ])
            closing["book_closing"] = 1
            book.save()

        prior = self.results()[2019][1]
        self.assertAlmostEqual(prior["fx-on-cash"].value, -5)
        self.assertAlmostEqual(prior["total-capital-and-reserves"].value, prior["net-assets"].value)

    def test_spent_dollars_in_reporting_currency_expense_account(self):
        self.add_fx(cash=True)
        with piecash.open_book(str(self.path), readonly=False, do_backup=False) as book:
            piecash.Transaction(book.default_currency, post_date=date(2019, 7, 1), splits=[
                piecash.Split(book.accounts(name="Dollars"), -80, quantity=-100),
                piecash.Split(book.accounts(name="Office"), 80),
            ])
            book.save()
        plain, accounts, trade, tax = self.results()[2020]
        self.assertAlmostEqual(accounts["fx-in-year"].value, 0)
        self.assertAlmostEqual(accounts["cash-at-end-of-year"].value, plain["bank"].value)
        self.assertAlmostEqual(tax["ct-trading-profits-raw"].value, trade["ct-trading-profits-raw"].value)

    def test_foreign_income_only_rejected_when_posted_by_cutoff(self):
        self.add_fx(cash=True)
        with piecash.open_book(str(self.path), readonly=False, do_backup=False) as book:
            usd = book.commodities(mnemonic="USD")
            income = piecash.Account("USD sales", "INCOME", usd, parent=book.accounts(name="Income"))
            piecash.Transaction(usd, post_date=date(2020, 12, 31), splits=[
                piecash.Split(book.accounts(name="Dollars"), 10), piecash.Split(income, -10),
            ])
            book.save()
        for config in self.configs[1::2]:
            self.assert_rejected(config, "USD sales")
        self.render(self.prior_accounts())

    def prior_accounts(self):
        report = copy.deepcopy(self.configs[-1])
        metadata = report["metadata"]
        metadata["accounting"]["periods"] = [
            {"name": str(y), "start": f"{y}-01-01", "end": f"{y}-12-31"} for y in (2019, 2018)
        ]
        metadata["accounting"]["balance-sheet-date"] = "2019-12-31"
        # This shared metadata is not used by the accounts.
        metadata["tax"] = {"period": {"name": "2020", "start": "2020-01-01", "end": "2020-12-31"}}
        return report

    def test_transaction_price_only_needed_for_the_cash_flow_statement(self):
        self.add_fx(cash=False)
        with piecash.open_book(str(self.path), readonly=False, do_backup=False) as book:
            usd = book.commodities(mnemonic="USD")
            # Piecash added a transaction price when the invoice was posted.
            for quote in book.prices:
                if quote.commodity == usd and quote.date < date(2019, 12, 31):
                    book.delete(quote)
            bank = piecash.Account("USD bank", "BANK", usd, parent=book.accounts(name="Bank Accounts"))
            piecash.Transaction(usd, post_date=date(2019, 6, 2), splits=[
                piecash.Split(book.accounts(name="Dollars"), -100), piecash.Split(bank, 100),
            ])
            book.save()
        # The first quote is at year-end. It suffices for the balance
        # sheet, but cannot value the earlier cash receipt at settlement.
        self.assert_rejected(self.configs[1], "Missing USD/GBP price for cash flow")
        micro = self.render(self.configs[-1])
        assets = micro.findall(".//*[@name='uk-core:NetAssetsLiabilities']")
        equity = micro.findall(".//*[@name='uk-core:Equity']")
        self.assertEqual(len(assets), 2)
        self.assertEqual([f.text for f in assets], [f.text for f in equity])
        tax = self.render(self.configs[3])
        amounts = tax.findall(".//*[@name='dpl:OtherForeignExchangeLossGain']")
        self.assertEqual([Decimal(f.get("sign", "") + f.text) for f in amounts], [-7, 5])

    def test_share_purchase_rejected_before_rendering(self):
        self.add_fx(cash=True)
        with piecash.open_book(str(self.path), readonly=False, do_backup=False) as book:
            gbp = book.default_currency
            shares = piecash.Commodity("LSE", "TEST", "Test shares", book=book)
            stock = piecash.Account("Shares", "STOCK", shares, parent=book.accounts(name="Assets"))
            piecash.Transaction(gbp, post_date=date(2020, 6, 1), splits=[
                piecash.Split(book.accounts(name="Current Account"), -1000),
                piecash.Split(stock, 1000, quantity=10),
            ])
            book.save()
        for report in self.configs[1::2]:
            self.assert_rejected(report, "Securities transaction")
        # The 2020 tax period must not extend the 2019 balance-sheet cutoff.
        self.render(self.prior_accounts())
        # Conversely, a return which actually evaluates 2020 facts must
        # still check 2020 transactions, even with a 2019 accounts cutoff.
        tax = copy.deepcopy(self.configs[3])
        tax["metadata"]["accounting"] = self.prior_accounts()["metadata"]["accounting"]
        tax["report"]["elements"][0]["elements"].append({
            "kind": "facttable", "title": "Return",
            "facts": [{"kind": "computation", "computation": "ct-turnover",
                       "period-config": "metadata.tax.period"}],
        })
        self.assert_rejected(tax, "Securities transaction")


if __name__ == "__main__":
    unittest.main()
