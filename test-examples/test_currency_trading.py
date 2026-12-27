"""Exercise currency revaluation on a private copy of the sample GnuCash book."""

import json
import shutil
import subprocess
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
    local accounts = import "test-examples/unaud-micro.jsonnet";
    local ct = import "lib/uk-corptax.libsonnet";
    local c = { metadata: import "test-examples/metadata-ct.jsonnet" };
    local tax = ct.from_element_def({
        element: "corptax", title: "FX", accounts_file: "book.gnucash", accounts_kind: "piecash",
        elements: [{element: "composite", id: "report", elements: [
            {element: "detailed-profit-and-loss"}, {element: "tax-calculation"},
        ]}],
    }, c).with_metadata(c.metadata);
    [accounts, accounts.with_currency_trading(), tax, tax.with_currency_trading()]
'''


class CurrencyTrading(unittest.TestCase):
    def test_revalue_carried_balance_without_new_splits(self):
        configs = json.loads(subprocess.check_output(["jsonnet", "-J", ".", "-e", REPORTS]))
        with tempfile.TemporaryDirectory() as tmp:
            path = shutil.copyfile("example2.gnucash", Path(tmp) / "book.gnucash")
            with piecash.open_book(str(path), readonly=False, do_backup=False) as book:
                book.use_trading_accounts = True
                gbp = book.default_currency
                usd = piecash.Commodity("CURRENCY", "USD", "US Dollar", book=book)
                bank = book.accounts(name="Bank Accounts")
                dollars = piecash.Account("Dollars", "BANK", usd, parent=bank)
                piecash.Transaction(gbp, post_date=date(2019, 6, 1), splits=[
                    piecash.Split(bank.children(name="Current Account"), -80),
                    piecash.Split(dollars, 80, quantity=100),
                ])
                for year, rate in [(2019, "0.75"), (2020, "0.82"), (2021, "0.90")]:
                    book.add(piecash.Price(usd, gbp, date(year, 12, 31), Decimal(rate)))
                book.save()

            ledger = Accounts(str(path), "GBP")
            with ledger.book:
                sources = [DataSource(Config.makevalue(config), ledger) for config in configs]
                # $100 bought for £80 is worth £75, then £82: a £5 loss,
                # then a £7 gain with no new USD activity (£2 cumulative).
                for period in sources[0].get_periods():
                    change, cumulative = {2019: (-5, -5), 2020: (7, 2)}[period.end.year]
                    plain, accounts, trade, tax = [s.perform_computations(period) for s in sources]
                    self.assertAlmostEqual(accounts["profit"].value - plain["profit"].value, change)
                    self.assertAlmostEqual(accounts["fx-gain"].value, max(0, change))
                    self.assertAlmostEqual(accounts["fx-loss"].value, min(0, change))
                    self.assertAlmostEqual(
                        accounts["total-capital-and-reserves"].value -
                        plain["total-capital-and-reserves"].value, cumulative
                    )
                    self.assertAlmostEqual(
                        accounts["net-assets"].value, accounts["total-capital-and-reserves"].value
                    )
                    self.assertEqual(tax["ct-turnover"].value, trade["ct-turnover"].value)
                    self.assertAlmostEqual(
                        tax["profit-before-tax"].value - trade["profit-before-tax"].value, change
                    )
                    self.assertAlmostEqual(
                        tax["ct-trading-profits-raw"].value - trade["ct-trading-profits-raw"].value, change
                    )

            (Path(tmp) / "tax.json").write_text(json.dumps(configs[-1]))
            xml = subprocess.check_output(["ixbrl-reporter", "tax.json", "report", "ixbrl"], cwd=tmp)
            facts = ElementTree.fromstring(xml).findall(".//*[@name='dpl:OtherForeignExchangeLossGain']")
            self.assertEqual([Decimal(f.get("sign", "") + f.text) for f in facts], [-7, 5])


if __name__ == "__main__":
    unittest.main()
