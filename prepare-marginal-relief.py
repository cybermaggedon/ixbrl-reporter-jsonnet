"""Prepare standard UK corporation tax rates and marginal relief for ixbrl-reporter."""

import json
import sys
from datetime import date, timedelta
from fractions import Fraction

from ixbrl_reporter import accounts
from ixbrl_reporter.computation import ResultSet
from ixbrl_reporter.config import Config
from ixbrl_reporter.data_source import DataSource
from ixbrl_reporter.period import Period


PROFITS = "total-profits-chargeable-to-corporation-tax"
RELIEF = "marginal-rate-relief-for-ring-fence-trades-payable"


def financial_year(day):
    return day.year if day.month >= 4 else day.year - 1


def calculate(start, end, profits, associated, distributions):
    """Return the FY1 share, two rates (%) and positive relief in pence."""
    # The day after a full year starting on 29 February is 1 March.
    anniversary = date(start.year + 1, start.month, 1) + timedelta(days=start.day - 1)
    if not start <= end < anniversary:
        raise ValueError("The tax period must be positive and no longer than twelve months")
    year = financial_year(start)
    if year < 2017 or financial_year(end) > 2027:
        raise ValueError("Automatic rates cover financial years 2017 to 2027 only")
    if type(associated) is not int or associated < 0:
        raise ValueError("associated-companies must be a non-negative integer excluding this company")
    if type(distributions) not in (int, float) or distributions < 0:
        raise ValueError("exempt-distributions must be a non-negative amount")
    if profits < 0 or profits != int(profits):
        raise ValueError("Taxable total profits must be a non-negative whole-pound amount")

    days = (end - start).days + 1
    boundary = date(year + 1, 4, 1)
    first = min((boundary - start).days, days)
    share = Fraction(first, days)
    profits = int(profits)
    augmented = profits + Fraction(str(distributions))

    def portion(fy, count):
        if not count or fy < 2023:
            return 19, 0
        # HMRC apportions profits by accounting days, but the limits by
        # financial-year days (at least the length of the accounting period).
        fy_days = (date(fy + 1, 4, 1) - date(fy, 4, 1)).days
        lower = Fraction(50000 * count, max(fy_days, days) * (associated + 1))
        upper = 5 * lower
        part = augmented * Fraction(count, days)
        if part <= lower:
            return 19, 0
        if part >= upper:
            return 25, 0
        # The taxable/augmented ratio is unchanged by apportionment.
        # Round each year's relief to pence, half up, before summing.
        relief = Fraction(3, 200) * (upper - part) * profits / augmented
        return 25, int(relief * 100 + Fraction(1, 2))

    rate1, pence1 = portion(year, first)
    rate2, pence2 = portion(year + 1, days - first)
    return share, rate1, rate2, pence1 + pence2


def prepare(config):
    metadata = config["metadata"]
    tax = metadata["tax"]
    if metadata["accounting"]["currency"] != "GBP":
        raise ValueError("Automatic UK marginal relief requires GBP amounts")
    # Resolve the return dates before parsing them. Report computations
    # still refer to the rates and relief this step is about to calculate.
    Config.resolve_refs(tax, Config(config))
    period = Period.load(tax["period"])
    years = [str(financial_year(period.start)), str(financial_year(period.end))]
    if years[0] == years[1]:
        years[1] = ""
    if [tax.get(key, {}).get("year", "") for key in ("fy1", "fy2")] != years:
        raise ValueError("fy1.year and fy2.year must match the financial years of tax.period")
    for key, year in zip(("fy1", "fy2"), years):
        if year and tax[key].get("rate") != "auto":
            raise ValueError(f"Set {key}.rate to auto for automatic marginal relief")

    # The renderer keys constants and factors by end date. Never reuse the
    # return's relief for a longer statutory period ending on the same day.
    worksheets = metadata["accounting"]["periods"]
    periods = {period.end: period}
    has_return = False
    for item in worksheets:
        p = Period.load(item)
        if p.end > period.end:
            raise ValueError(f"Worksheet period ending {p.end} is later than the tax return ending {period.end}")
        if periods.setdefault(p.end, p).start != p.start:
            raise ValueError("Periods with the same end must have the same start; use accounting.statutory-period")
        if p.end == period.end:
            has_return = True

    # ct600 selects turnover by latest end date, not column position.
    # Append so references to the original accounts period keep their dates.
    if not has_return:
        worksheets.append(tax["period"])

    # The preparer fills the Jsonnet references, not the user's computations.
    # Mixing a manual box 435 override with automatic rates is ambiguous.
    rows = {row["id"]: row for row in config["report"]["computations"]}
    ref = "//ref metadata.tax.marginal-relief."
    if rows[RELIEF].get("values") != ref + "amounts":
        raise ValueError("Use the standard marginal relief computation, not a manual override")
    options = tax["marginal-relief"] = {}
    amounts = options["amounts"] = {}
    for key in ("fy1", "fy2"):
        if (rows["ct-tax-" + key].get("factor") != ref + key + ".factors" or
                rows["ct-profit-before-tax-" + key].get("values") != ref + key + ".profits"):
            raise ValueError("Do not override the financial year computations with automatic rates")
        options[key] = {"shares": {}, "profits": {}, "factors": {}, "description": key.upper()}

    if not years[1]:
        # The renderer tags whole worksheet rows. A split comparative can
        # keep FY2 visible, but its zero return cell must not seed a second
        # financial year in the CT600. Keep the figures in both totals.
        for name in ("ct-profit-before-tax-fy2", "ct-tax-fy2"):
            rows[name]["suppress-if-zero"] = True
            config["report"]["taxonomy"]["tags"].pop(name, None)

    # Evaluate box 315 through the final computation graph, including all
    # user adjustments. The rates on the reference page are not inputs.
    cfg = Config.makevalue(config)
    Config.resolve_refs(cfg, cfg)
    kind = cfg.get("accounts.kind")
    reader = accounts.get_class(kind)
    args = (cfg.get("accounts.file"), cfg.get("metadata.accounting.currency"))
    # Native GnuCash and Piecash 1.3.x have opposite rw conventions.
    ledger = reader(*args, rw=True) if kind == "gnucash" else reader(*args)
    source = DataSource(cfg, ledger)
    taxable = source.get_computation(PROFITS)

    def setting(name, end):
        if name not in tax:
            raise ValueError(f"Set tax.{name} (0 if none)")
        value = tax[name]
        if not isinstance(value, dict):
            return value
        if end not in value:
            raise ValueError(f"tax.{name} has no value for the period ending {end}")
        return value[end]

    rates = {"fy1": set(), "fy2": set()}
    for p in periods.values():
        end = str(p.end)
        total = taxable.compute(ledger, p.start, p.end, ResultSet())
        share, rate1, rate2, pence = calculate(
            p.start, p.end, total, setting("associated-companies", end), setting("exempt-distributions", end)
        )
        amounts[end] = pence / 100
        # Round the first share to pounds, then use the remainder. Two
        # independently rounded halves need not add up to the box 315 fact.
        total = int(total)
        first = int(total * share + Fraction(1, 2))
        for key, part, value, rate in [
            ("fy1", share, first, rate1),
            ("fy2", 1 - share, total - first, rate2),
        ]:
            column = options[key]
            column["shares"][end] = float(part)
            column["profits"][end] = value
            column["factors"][end] = -rate / 100
            if part:
                rates[key].add(rate)
                if p is period:
                    tax[key]["rate"] = rate

    # A single rate in a worksheet heading must apply to every displayed year.
    for key, active in rates.items():
        if len(active) <= 1:
            options[key]["description"] += f" ({next(iter(active), 19)}%)"


if __name__ == "__main__":
    config = json.load(sys.stdin)
    try:
        prepare(config)
    except (KeyError, ValueError) as error:
        sys.exit(f"Cannot prepare marginal relief: {error}")
    json.dump(config, sys.stdout, indent=2)
    print()
