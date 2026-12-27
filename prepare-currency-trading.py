"""Complete a with_currency_trading() report using the read-only GnuCash book."""

import json
import sys
from datetime import date, datetime, timedelta
from functools import lru_cache
from math import fsum
from typing import NamedTuple

from ixbrl_reporter import accounts


class Leg(NamedTuple):
    account: str
    trading: bool
    is_currency: bool
    currency: str
    quantity: float
    value: float


class Piecash:
    children = staticmethod(lambda account: account.children)
    guid = staticmethod(lambda obj: obj.guid)
    transactions = staticmethod(lambda account: (s.transaction for s in account.splits))
    posted = staticmethod(lambda tx: tx.post_date)
    currency = staticmethod(lambda tx: tx.currency.mnemonic)

    @staticmethod
    def splits(tx):
        for s in tx.splits:
            a = s.account
            yield Leg(a.guid, a.type == "TRADING", a.commodity.namespace == "CURRENCY",
                      a.commodity.mnemonic, float(s.quantity), float(s.value))

    @staticmethod
    def rate(reader, currency, day):
        prices = (p for p in reader.book.prices if p.commodity.mnemonic == currency
                  and p.currency.mnemonic == reader.currency and p.date <= day)
        last = max(prices, key=lambda p: p.date, default=None)
        return float(last.value) if last else None


class Gnucash:
    children = staticmethod(lambda account: account.get_children())
    guid = staticmethod(lambda obj: obj.GetGUID().to_string())
    transactions = staticmethod(lambda account: (s.parent for s in account.GetSplitList()))
    posted = staticmethod(lambda tx: tx.GetDate().date())
    currency = staticmethod(lambda tx: tx.GetCurrency().get_mnemonic())

    @staticmethod
    def splits(tx):
        import gnucash

        for s in tx.GetSplitList():
            a = s.GetAccount()
            commodity = a.GetCommodity()
            yield Leg(Gnucash.guid(a), a.GetType() == gnucash.ACCT_TYPE_TRADING,
                      commodity.is_currency(), commodity.get_mnemonic(),
                      s.GetAmount().to_double(), s.GetValue().to_double())

    @staticmethod
    def rate(reader, currency, day):
        import gnucash

        table = reader.book.get_table()
        prices = reader.book.get_price_db().get_prices(
            table.lookup("CURRENCY", currency), table.lookup("CURRENCY", reader.currency)
        )
        last = max((p for p in prices if p.get_time64().date() <= day),
                   key=lambda p: p.get_time64(), default=None)
        return gnucash.GncNumeric(instance=last.get_value()).to_double() if last else None


def prepare(config, reader):
    """Check both legs of trading transactions and value cash flows at transaction dates."""
    api = {"piecash": Piecash, "gnucash": Gnucash}[config["accounts"]["kind"]]
    settings = config["currency-trading"]
    trading = reader.get_account(None, settings["account"])
    rows = {row["id"]: row for row in config["report"]["computations"]}

    def dates(period):
        return tuple(datetime.fromisoformat(period[key]).date() for key in ("start", "end"))

    metadata = config["metadata"]
    periods = [dates(p) for p in metadata["accounting"]["periods"]]
    last = max(end for _, end in periods)
    if "tax" in metadata and "period" in metadata["tax"]:
        last = max(last, dates(metadata["tax"]["period"])[1])

    def tree(account):
        yield account
        for child in api.children(account):
            yield from tree(child)

    def transactions(nodes):
        seen = set()
        for node in nodes:
            for tx in api.transactions(node):
                key = api.guid(tx)
                if key not in seen and api.posted(tx) <= last:
                    seen.add(key)
                    yield tx

    # A share purchase also posts an ordinary-looking GBP trading split.
    # The security leg need not be under Trading:CURRENCY. Include history:
    # an older purchase would otherwise contaminate the opening reserve.
    for tx in transactions(tree(trading)):
        if any(not s.is_currency for s in api.splits(tx)):
            raise ValueError(f"Securities transaction on {api.posted(tx)} affects {settings['account']}; "
                             "currency trading requires currency-only transactions")
    config["accounts"]["file"] = settings.pop("file")
    if "fx-on-cash" not in rows:
        return

    roots = [reader.get_account(None, name) for name in rows["cash-at-start-of-year"]["accounts"]]
    cash = {api.guid(a): a for root in roots for a in tree(root)}

    @lru_cache(maxsize=None)
    def price(currency, day):
        rate = api.rate(reader, currency, day)
        if not rate:
            raise ValueError(f"Missing {currency}/{reader.currency} price for cash flow on {day}")
        return rate

    def balance(day):
        return fsum(s["amount"] for root in roots
                    for s in reader.get_splits(root, date(1970, 1, 1), day))

    def cash_flow(tx):
        # Internal currency transfers have no external cash flow. Prefer
        # the actual reporting-currency leg over a database quotation.
        legs = [s for s in api.splits(tx) if not s.trading]
        inside = [s for s in legs if s.account in cash]
        outside = [s for s in legs if s.account not in cash]
        if all(s.currency == reader.currency for s in outside):
            return -fsum(s.quantity for s in outside)
        if all(s.currency == reader.currency for s in inside):
            return fsum(s.quantity for s in inside)
        amount = fsum(s.value for s in inside)
        currency = api.currency(tx)
        if not amount or currency == reader.currency:
            return amount
        return amount * price(currency, api.posted(tx))

    flows = {end: [] for _, end in periods}
    for tx in transactions(cash.values()):
        day = api.posted(tx)
        for start, end in periods:
            if start <= day <= end:
                flows[end].append(cash_flow(tx))
    settings["cash-effects"] = {
        str(end): round(balance(end) - balance(start - timedelta(days=1)) - fsum(flows[end]), 2)
        for start, end in periods
    }


def main():
    config = json.load(sys.stdin)
    if "currency-trading" in config:
        kind = config["accounts"]["kind"]
        if kind not in ("gnucash", "piecash"):
            sys.exit("Currency trading requires the gnucash or piecash backend")
        # The native and Piecash backends in 1.3.x use opposite rw flags.
        reader = accounts.get_class(kind)(config["currency-trading"]["file"],
                                          config["metadata"]["accounting"]["currency"],
                                          rw=kind == "gnucash")
        try:
            prepare(config, reader)
        except ValueError as error:
            sys.exit(str(error))
    json.dump(config, sys.stdout, indent=2)
    print()


if __name__ == "__main__":
    main()
