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
            { element: "profits" },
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


def csv_book(folder, entries, report=REPORT):
    path = Path(folder) / "ledger.csv"
    with path.open("w", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(["Date", "Transaction ID", "Description", "Full Account Name", "Amount Num."])
        for n, (account, receipt) in enumerate(entries):
            writer.writerow(["01/06/20", n, "Receipt", account, -Decimal(receipt)])
            writer.writerow(["", "", "", "Bank", receipt])
    return report + 'config.with_accounts_kind("csv").with_accounts_file(' + json.dumps(str(path)) + ')'


def override(row, changes):
    return ''' + { report +: { computations: [
        if row.id == "%s" then row + %s else row
        for row in super.computations
    ] } }''' % (row, changes)


def amounts(report, tag):
    return [Decimal(f.get("sign", "") + f.text.replace(",", ""))
            for f in report.findall(f".//*[@name='{tag}']")]


def by_period(report, tag):
    values = []
    for fact in report.findall(f".//*[@name='{tag}']"):
        ctx = report.find(f".//{{*}}context[@id='{fact.get('contextRef')}']")
        period = ctx.find("{*}period")
        values.append((period.findtext("{*}startDate"), period.findtext("{*}endDate"),
                       Decimal(fact.get("sign", "") + fact.text.replace(",", ""))))
    return values


def without_fy2(expr):
    return '(' + expr + ''' + { report +: { computations: [
        if row.id == "ct-tax-total" then row + {inputs: ["ct-tax-fy1"]}
        else if row.id == "ct-profit-before-tax-total" then row + {inputs: ["ct-profit-before-tax-fy1"]}
        else row
        for row in super.computations if !std.member([
            "ct-profit-before-tax-fy2-raw", "ct-profit-before-tax-fy2", "ct-tax-fy2",
        ], row.id)
    ] } })'''


class NonTradingInterest(unittest.TestCase):
    def assert_rejected(self, expr, message):
        result = generate(expr)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(message, result.stderr)

    def test_interest_does_not_change_the_trading_subtotal(self):
        # Calculate the trade independently even when AIA leaves a small
        # balance, or interest is much larger than the trade.
        cases = [
            (1000, "24.06", 0), (1000, "24.07", 0), (16777216, "0.06", 0),
            (1000, "24.07", 990), (100, "412.03", 0), (1500, "569.57", 0),
        ]
        with tempfile.TemporaryDirectory() as temp:
            for sales, interest, aia in cases:
                with self.subTest(sales=sales, interest=interest, aia=aia):
                    entries = [("Income:Sales", sales), ("Income:Interest", interest)]
                    if aia:
                        entries.append(("Assets:Capital Equipment:Computer Equipment", -aia))
                    report = render(csv_book(temp, entries) + INTEREST)
                    self.assertEqual(amounts(report, CREDIT), [Decimal(interest)])
                    self.assertEqual(amounts(report, ADJUSTMENT)[0], -Decimal(interest))
                    self.assertEqual(amounts(report, "ct-comp:ProfitLossPerAccounts")[0],
                                     sales + Decimal(interest))
                    trade = sales - aia
                    taxable = trade + int(Decimal(interest))
                    self.assertEqual(amounts(report, "ct-comp:NetTradingProfits")[0], trade)
                    self.assertEqual(amounts(report, "ct-comp:TotalProfitsChargeableToCorporationTax")[0], taxable)
                    self.assertEqual(amounts(report, "ct-comp:CorporationTaxChargeable")[0],
                                     taxable * Decimal("0.19"))

    def test_allowance_cannot_be_dropped_before_the_comparisons(self):
        # A custom step between the taxable profit group and either sign
        # comparison must not be silently replaced by the interest helper.
        with tempfile.TemporaryDirectory() as temp:
            for allowance, profit, loss, tax in [
                (250, 750, 0, "161.12"),
                (1250, 0, 250, "18.62"),
            ]:
                with self.subTest(allowance=allowance):
                    base = csv_book(temp, [("Income:Sales", 1000), ("Income:Interest", 98),
                                           ("Assets:Capital Equipment:Computer Equipment", -allowance)])
                    # The standard mapping puts the allowance in the group itself.
                    report = render(base + INTEREST)
                    self.assertEqual(amounts(report, "ct-comp:NetTradingProfits")[0], profit)
                    self.assertEqual(amounts(report, "ct-comp:TradingLossesOfThisOrLaterAP")[0], loss)
                    self.assertEqual(amounts(report, "ct-comp:CorporationTaxChargeable")[0], Decimal(tax))

                    before = override("ct-trading-profits-raw", '{inputs: ["profit-loss-per-accounts"]}')
                    step = '''{input: {kind: "sum",
                        inputs: ["ct-trading-profits-raw", "ct-annual-investment-allowance"]}}'''
                    definition, expr = base.rsplit(";", 1)
                    for suffix in ("pos", "neg"):
                        changed = before + override("ct-trading-profits-if-" + suffix, step)
                        self.assert_rejected(definition + "; (" + expr + changed + ")" + INTEREST,
                                             "must use ct-trading-profits-raw directly")

    def test_late_balancing_charge_cannot_leave_the_subtotal_stale(self):
        charge = '''{inputs +: [{
            kind: "constant", description: "Balancing charge",
            values: {"2020-12-31": 100, "2019-12-31": 0},
        }]}'''
        edit = override("ct-trading-profits-raw", charge)
        with tempfile.TemporaryDirectory() as temp:
            base = csv_book(temp, [("Income:Sales", 1000), ("Income:Interest", 98),
                                   ("Assets:Capital Equipment:Computer Equipment", -250)])
            self.assert_rejected(base + INTEREST + edit, "Trading inputs changed")
            definition, expr = base.rsplit(";", 1)
            report = render(definition + "; (" + expr + edit + ")" + INTEREST)
            self.assertEqual(amounts(report, "ct-comp:NetTradingProfits")[0], 850)
            self.assertEqual(amounts(report, "ct-comp:TotalProfitsChargeableToCorporationTax")[0], 948)

    def test_fractional_rnd_is_not_rounded_to_pennies(self):
        report = REPORT.replace("accounts +: {", '''
            accounts +: { compound_inputs +: { "rnd-qualifying-expenditure": ["salaries"] },
        ''')
        with tempfile.TemporaryDirectory() as temp:
            for interest in ("0", "24.07"):
                with self.subTest(interest=interest):
                    base = csv_book(temp, [("Income:Sales", "1000"),
                                           ("Expenses:Emoluments:Employees", "-100.87"),
                                           ("Income:Interest", interest)], report)
                    enabled = render(base + INTEREST)
                    self.assertEqual(amounts(enabled, "ct-comp:NetTradingProfits")[0], 767)
                    self.assertEqual(amounts(enabled, "ct-comp:CorporationTaxChargeable")[0],
                                     Decimal("145.73") if interest == "0" else Decimal("150.29"))
                    if interest == "0":
                        plain = render(base)
                        for tag in ("ct-comp:NetTradingProfits", "ct-comp:CorporationTaxChargeable"):
                            self.assertEqual(amounts(enabled, tag), amounts(plain, tag))

    def test_cancelling_pence_are_not_a_deficit(self):
        with tempfile.TemporaryDirectory() as temp:
            base = csv_book(temp, [("Income:Sales", "1000"), ("Income:Interest", "0.30"),
                                   ("Income:Interest", "-0.10"), ("Income:Interest", "-0.20")])
            report = render(base + INTEREST)
            self.assertEqual(amounts(report, CREDIT), [0])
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
            ("net-non-trading-interest", '{ inputs: ["bank-interest-received", "bank-interest-received"] }'),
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

    def test_deferred_csv_accounts_use_final_paths_and_backend(self):
        with tempfile.TemporaryDirectory() as temp:
            base = csv_book(temp, [("Income:Sales", 1000), ("Income:Interest", 20),
                                   ("Income:Interest HMRC", 10)])
            fields = ''' + { source: {
                backend: "csv", paths: ["Income:Interest", "Income:Interest HMRC"],
            } }'''
            for args in [
                'bank=["//ref source.paths.0"], non_bank=["//ref source.paths.1"]',
                'bank="//ref source.paths"',
                'bank=["Income:Interest"], non_bank=["Income:Interest HMRC"]',
            ]:
                with self.subTest(args=args):
                    self.assert_rejected(
                        base + '.with_non_trading_interest(' + args + ')'
                        '.with_accounts_kind("//ref source.backend")' + fields, "interest accounts"
                    )
            # One CSV prefix already includes both receipts.
            report = render(base + '.with_non_trading_interest(bank=["//ref source.paths.0"])'
                            '.with_accounts_kind("//ref source.backend")' + fields)
            self.assertEqual(amounts(report, CREDIT), [30])
            self.assertEqual(amounts(report, "ct-comp:TotalProfitsChargeableToCorporationTax")[0], 1030)
            self.assertEqual(amounts(report, "ct-comp:CorporationTaxChargeable")[0], Decimal("195.70"))

    def test_deferred_trading_account_must_not_include_interest(self):
        expr = REPORT.replace('income: ["Income:Sales"]', 'income: ["//ref sales"]')
        self.assert_rejected(expr + 'config' + INTEREST + ' + {sales: "Income"}', "interest accounts")

    def test_income_sum_cannot_hide_interest_behind_stale_accounts(self):
        # The original income line still has accounts: ["Income:Sales"].
        # A sum uses its inputs instead, including the second, overlapping line.
        edit = override("income", '''{kind: "sum", inputs: [
            {kind: "line", period: "in-year", accounts: ["Income:Sales"]},
            {kind: "line", period: "in-year", accounts: ["Income:Interest"]},
        ]}''')
        for backend in ("csv", "gnucash", "piecash"):
            with self.subTest(backend=backend):
                base = 'config.with_accounts_kind("' + backend + '")'
                self.assert_rejected(REPORT + '(' + base + edit + ')' + INTEREST, "interest accounts")

    def test_only_active_inputs_are_checked(self):
        with tempfile.TemporaryDirectory() as temp:
            base = csv_book(temp, [("Income:Sales", 1000), ("Income:Interest", 98)])
            edit = override("income", '''{
                kind: "factor", factor: 1,
                accounts: ["Income"], inputs: ["bank-interest-received"],
                input: {kind: "line", period: "in-year", accounts: ["Income:Sales"]},
            }''')
            report = render(base + INTEREST + edit)
            self.assertEqual(amounts(report, "ct-comp:NetTradingProfits")[0], 1000)
            self.assertEqual(amounts(report, CREDIT), [98])
            self.assertEqual(amounts(report, "ct-comp:TotalProfitsChargeableToCorporationTax")[0], 1098)
            self.assertEqual(amounts(report, "ct-comp:CorporationTaxChargeable")[0], Decimal("208.62"))

    def test_rejects_unverifiable_interest_sources(self):
        for options in ['.with_non_trading_interest(bank=["//import account.yaml"])',
                        INTEREST + '.with_accounts_kind("//import kind.yaml")']:
            with self.subTest(options=options):
                self.assert_rejected(REPORT + "config" + options, "locally resolvable")

    def test_rejects_deficit_with_published_cli(self):
        with tempfile.TemporaryDirectory() as temp:
            for bank, other in [("-10", "0"), ("2", "-12")]:
                with self.subTest(bank=bank, other=other):
                    base = csv_book(temp, [("Income:Sales", "1000"), ("Income:Interest", bank),
                                           ("Income:Refund", other)])
                    config = generate(base + '.with_non_trading_interest('
                                      'bank=["Income:Interest"], non_bank=["Income:Refund"])')
                    config.check_returncode()
                    path = Path(temp) / "report.json"
                    path.write_text(config.stdout)
                    result = subprocess.run(["ixbrl-reporter", path, "report", "ixbrl"],
                                            capture_output=True, text=True)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual(result.stdout, "")
                    self.assertRegex(result.stderr, "NaN|below the minimum")

    def test_comparative_credit_does_not_replace_return_credit(self):
        with tempfile.TemporaryDirectory() as temp:
            base = csv_book(temp, [("Income:Sales", 1000), ("Income:Interest", 98)])
            with (Path(temp) / "ledger.csv").open("a", newline="") as stream:
                csv.writer(stream).writerows([
                    ["01/06/19", 3, "Prior interest", "Income:Interest", -42],
                    ["", "", "", "Bank", 42],
                ])
            comparison = '''
                local pages = config.report.elements[0].elements;
                local prior = (import "lib/uk-corptax/profits.libsonnet").creditPage;
                local table = prior.elements[0];
                local row = table.facts[0] + { "period-config": "metadata.accounting.periods.1" };
                local extra = {kind: "page", elements: [table + {facts: [row]}]};
                local main = lib.components.composite(c).with_id("report");
            '''
            definition, expr = base.rsplit(";", 1)
            report = render(definition + ";" + comparison + expr +
                            ".with_elements([main.with_elements(pages + [extra])])" + INTEREST)
            self.assertCountEqual(by_period(report, CREDIT), [
                ("2019-01-01", "2019-12-31", 42),
                ("2020-01-01", "2020-12-31", 98),
            ])
            for concept, value in [("NetTradingProfits", 1000),
                                   ("ProfitsBeforeOtherDeductionsAndReliefs", 1098),
                                   ("TotalProfitsChargeableToCorporationTax", 1098)]:
                self.assertEqual(amounts(report, "ct-comp:" + concept)[0], value)

    def test_only_computed_return_credits_count(self):
        base = REPORT + '''
            local pages = config.report.elements[0].elements;
            local main = lib.components.composite(c).with_id("report");
            local table = (import "lib/uk-corptax/profits.libsonnet").creditPage.elements[0];
            local row = table.facts[0] + { "period-config": "metadata.accounting.periods.0" };
        '''
        for kind in ["computation", "money"]:
            with self.subTest(kind=kind):
                report = render(base + '''
                    local extra = {kind: "page", elements: [table + {
                        facts: [row + {kind: "%s", id: "illustration", value: 42}],
                    }]};
                    config.with_elements([main.with_elements(pages + [extra])])
                ''' % kind + INTEREST)
                self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])

    def test_equivalent_dates_do_not_duplicate_the_return_credit(self):
        template = REPORT + '''
            local pages = config.report.elements[0].elements;
            local main = lib.components.composite(c).with_id("report");
            local table = (import "lib/uk-corptax/profits.libsonnet").creditPage.elements[0];
            local extra = {kind: "page", elements: [table + {
                facts: [table.facts[0] + {"period-config": "alternate"}],
            }]};
            config.with_elements([main.with_elements(pages + [extra])])
                .with_non_trading_interest(bank=["Income:Interest"]) + {
                    alternate: {name: "Same dates", start: "%s", end: "%s"},
                }
        '''
        for start, end in [("2020-01-01T00:00:00", "2020-12-31T00:00:00"),
                           ("20200101", "20201231")]:
            with self.subTest(start=start, end=end):
                report = render(template % (start, end))
                self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])
        self.assert_rejected(template % ("2020-W01-3", "2020-W53-4"), "ISO calendar dates")

    def test_box_235_breakdown_does_not_retag_the_credit(self):
        worksheet = '''.replace_worksheet("tax-calculation", {
            id: "tax-calculation", kind: "simple",
            computations: ["ct-trading-profits-raw", "profits-before-other-deductions-and-reliefs"],
        })'''
        for order in (worksheet + INTEREST, INTEREST + worksheet):
            with self.subTest(order=order):
                report = render(REPORT + "config" + order)
                self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])
                self.assertEqual("".join(report.itertext()).count("Non-trading interest income"), 1)

    def test_credit_uses_return_period_with_or_without_tax_worksheet(self):
        # The book has £142 in August 2019 and £98 in August 2020.
        base = REPORT.replace('import "test-examples/metadata-ct.jsonnet"', '''
            (import "test-examples/metadata-ct.jsonnet") + {accounting +: {periods: [
                {name: "18 months", start: "2019-07-01", end: "2020-12-31"}
            ]}}
        ''')
        for page in ("both", "profits", "worksheet"):
            with self.subTest(pages=page):
                template = base
                if page == "profits":
                    template = template.replace('{ element: "tax-calculation" },', '')
                if page == "worksheet":
                    template = template.replace('{ element: "profits" },', '')
                report = render(template + "config" + INTEREST)
                self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])
                self.assertEqual(by_period(report, BANK), [("2019-07-01", "2020-12-31", 240)])
                self.assertEqual(amounts(report, ADJUSTMENT), [] if page == "profits" else [-240])

    def test_profit_facts_are_editable_without_opting_in(self):
        report = render(REPORT + '''
            local profits = lib.components.profits(c);
            local table = profits.elements[0];
            local edited = table + { facts: [
                if f.field == "165" then f + {description: "Trading subtotal"} else f
                for f in table.facts
            ] };
            config.with_elements([lib.components.composite(c).with_id("report")
                .with_elements([profits + {elements: [edited]}])])
        ''')
        self.assertIn("Trading subtotal", "".join(report.itertext()))
        self.assertEqual(amounts(report, CREDIT), [])

    def test_direct_profits_and_named_worksheet_composites(self):
        base = REPORT + '''
            local pages = config.report.elements[0].elements;
            local section = lib.components.composite(c).with_id("worksheets")
                .with_elements(pages[1:]);
            local direct = (import "lib/uk-corptax/profits.libsonnet").element(c);
            local main = lib.components.composite(c).with_id("report");
        '''
        for layout in [
            '[main.with_elements([direct] + pages[1:])]',
            '[main.with_elements([pages[0], "worksheets"]), section]',
            '[section, main.with_elements([direct, "worksheets"])]',
            '[main.with_elements(["worksheets"]), section]',
        ]:
            with self.subTest(layout=layout):
                report = render(base + "config.with_elements(" + layout + ")" + INTEREST)
                self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])
                self.assertEqual(amounts(report, ADJUSTMENT), [-98, -142])

    def test_replacing_pages_after_interest_keeps_one_credit(self):
        base = REPORT + '''
            local enabled = config.with_non_trading_interest(bank=["Income:Interest"]);
            local report = lib.components.composite(c).with_id("report");
            local short = enabled.with_elements([report.with_elements(config.report.elements[0].elements[1:])]);
            local profits = config.report.elements[0].elements[0];
            local previous = short.report.elements[0].elements;
        '''
        for expr in ["enabled.with_elements(e=config.report.elements)",
                     "enabled.with_elements(enabled.report.elements)",
                     "short.with_elements(short.report.elements)",
                     "short.with_elements([report.with_elements([profits] + previous)])",
                     "short.with_elements([report.with_elements(previous + [profits])])"]:
            with self.subTest(expr=expr):
                report = render(base + expr)
                self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])
                self.assertEqual(amounts(report, ADJUSTMENT), [-98, -142])

    def test_reusing_edited_fallback_preserves_comparative_and_financial_year(self):
        report = render(REPORT + '''
            local pages = config.report.elements[0].elements;
            local main = lib.components.composite(c).with_id("report");
            local enabled = config.with_elements([main.with_elements(pages[1:])])
                .with_non_trading_interest(bank=["Income:Interest"]);
            local items = enabled.report.elements[0].elements;
            local fallback = items[std.length(items) - 1];
            local table = fallback.elements[0];
            local prior = table.facts[0] + {"period-config": "metadata.accounting.periods.1"};
            local year = lib.components["tax-chargeable"](c).elements[0].facts[0];
            local edited = fallback + {elements: [table + {facts: [prior, year]}]};
            enabled.with_elements([main.with_elements(pages + [edited])])
        ''')
        self.assertCountEqual(by_period(report, CREDIT), [
            ("2019-01-01", "2019-12-31", 142),
            ("2020-01-01", "2020-12-31", 98),
        ])
        self.assertEqual(amounts(report, "ct-comp:FinancialYear1CoveredByTheReturn"), [2019])

    def test_deferred_entry_with_and_without_named_siblings(self):
        base = REPORT + '''
            local pages = config.report.elements[0].elements;
            local composite = lib.components.composite(c);
            local entry = composite.with_id("report");
        '''
        for expr in [
            'config.with_elements(["//ref layout.entry"])' + INTEREST + '''
                + {layout: {entry: entry.with_elements(pages)}}''',
            'config' + INTEREST + '''.with_elements(["//ref layout.section", "//ref layout.entry"])
                + {layout: {
                    entry: entry.with_elements([pages[0], "sheets"]),
                    section: composite.with_id("sheets").with_elements(pages[1:]),
                }}''',
        ]:
            with self.subTest(expr=expr):
                report = render(base + expr)
                self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])
                self.assertEqual(amounts(report, ADJUSTMENT), [-98, -142])

    def test_deferred_entry_list_retains_named_sections(self):
        report = render(REPORT + '''
            local pages = config.report.elements[0].elements;
            local group = lib.components.composite(c);
            config.with_elements("//ref layout.pages")
                .with_non_trading_interest(bank=["Income:Interest"]) + {
                    layout: { pages: [
                        group.with_id("report").with_elements([pages[0], "worksheets"]),
                        group.with_id("worksheets").with_elements(pages[1:]),
                    ] },
                }
        ''')
        self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])
        self.assertEqual(amounts(report, ADJUSTMENT), [-98, -142])

    def test_nested_and_deferred_profit_facts(self):
        base = REPORT + '''
            local pages = config.report.elements[0].elements;
            local chapter = lib.components.composite(c).with_id("report");
            local group = lib.components.composite(c).with_elements([pages[0]]);
        '''
        for layout in ["[group, pages[1], pages[2]]", "['//ref saved.0', pages[1], pages[2]]", "'//ref saved'"]:
            with self.subTest(layout=layout):
                expr = "config.with_elements([chapter.with_elements(" + layout + ")])" + INTEREST
                report = render(base + expr + " + { saved: pages }")
                self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])
                self.assertEqual(len(amounts(report, "ct-comp:AdjustedTradingProfitOfThisPeriod")), 1)

    def test_reused_pages_keep_one_credit(self):
        base = REPORT + '''
            local enabled = config.with_non_trading_interest(bank=["Income:Interest"]);
            local pages = enabled.report.elements[0].elements;
            local main = lib.components.composite(c).with_id("report");
            local group = lib.components.composite(c).with_elements(pages);
        '''
        for layout in ["[group]", '"//ref saved"', '["//ref saved.0", pages[1], pages[2]]']:
            with self.subTest(layout=layout):
                report = render(base + "enabled.with_elements([main.with_elements(" + layout + ")])"
                                " + { saved: pages }")
                self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])
                self.assertEqual(amounts(report, ADJUSTMENT), [-98, -142])

    def test_chained_refs_do_not_hide_an_existing_credit(self):
        base = REPORT + '''
            local enabled = config.with_non_trading_interest(bank=["Income:Interest"]);
            local main = lib.components.composite(c).with_id("report");
            local saved = enabled.report.elements[0].elements;
        '''
        for path in ("alias", "section.0"):
            with self.subTest(path=path):
                self.assert_rejected(base + '''
                    enabled.with_elements([main.with_elements(["//ref %s"])]) + {
                        alias: "//ref saved.0", section: "//ref saved", saved: saved,
                    }
                ''' % path, "Chained //ref")

    def test_deferred_return_period(self):
        report = render(REPORT + 'config' + INTEREST + '''
            + {metadata +: {tax +: {period: "//ref metadata.accounting.periods.0"}}}
        ''')
        self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])

    def test_deferred_profit_tables_preserve_custom_labels(self):
        base = REPORT + '''
            local page = lib.components.profits(c);
            local table = page.elements[0];
            local main = lib.components.composite(c).with_id("report");
            local custom = table + { facts: [
                if row.field == "165" then row + {description: "Custom net trade"} else row
                for row in table.facts
            ] };
        '''
        for elements in ['[table + {facts: "//ref saved.facts"}]', '["//ref saved.table"]',
                         '"//ref saved.elements"', '"//ref saved.indirect"']:
            with self.subTest(elements=elements):
                report = render(base + '''
                    local deferred = page + {elements: %s};
                    config.with_elements([main.with_elements([deferred])])
                        .with_non_trading_interest(bank=["Income:Interest"]) + {
                            saved: {
                                table: custom, elements: [custom], indirect: ["//ref saved.table"],
                                facts: custom.facts,
                            },
                        }
                ''' % elements)
                self.assertIn("Custom net trade", "".join(report.itertext()))
                self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])

    def test_single_financial_year_does_not_require_fy2(self):
        template = REPORT.replace('import "test-examples/metadata-ct.jsonnet"', '''
            local ap = {name: "2020/21", start: "2020-04-01", end: "2021-03-31"};
            (import "test-examples/metadata-ct.jsonnet") + {
                accounting +: {periods: [ap]},
                tax: {period: ap, fy1: ap + {year: "2020"}},
            }
        ''')
        with tempfile.TemporaryDirectory() as temp:
            base = csv_book(temp, [("Income:Sales", "1000"), ("Income:Interest", "24.07")], template)
            settings, expr = base.rsplit(";", 1)
            report = render(settings + ";" + without_fy2(expr) + INTEREST)
            self.assertEqual(by_period(report, CREDIT), [("2020-04-01", "2021-03-31", Decimal("24.07"))])
            self.assertEqual(amounts(report, "ct-comp:CorporationTaxChargeable"), [Decimal("194.56")])
            self.assertEqual(amounts(report, "ct-comp:FY2TaxAtFirstRate"), [])

    def test_split_financial_year_still_requires_fy2(self):
        self.assert_rejected(REPORT + without_fy2("config") + INTEREST, "profit computations")

    def test_bank_interest_and_comparative(self):
        report = render('import "example-ct/example-ct.jsonnet"')
        self.assertEqual(set(amounts(report, "uk-core:TurnoverRevenue")),
                         {Decimal("11520.12"), Decimal("6824.00")})
        self.assertEqual(amounts(report, BANK), [98, 142])
        self.assertEqual(amounts(report, OTHER), [])
        self.assertEqual(amounts(report, ADJUSTMENT), [-98, -142])
        self.assertEqual(by_period(report, CREDIT), [("2020-01-01", "2020-12-31", 98)])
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
        self.assertEqual(amounts(empty, CREDIT), [0])
        for tag in (OTHER, BANK, ADJUSTMENT):
            self.assertEqual(amounts(empty, tag), [])
        self.assertEqual(amounts(report, OTHER), [98, 142])
        self.assertEqual(amounts(report, CREDIT), [98])
        for tag in ("uk-core:TurnoverRevenue", "ct-comp:NetTradingProfits"):
            self.assertEqual(amounts(report, tag), amounts(empty, tag))
        for tag in ("uk-core:ProfitLossBeforeTax", "ct-comp:ProfitLossPerAccounts",
                    "ct-comp:TotalProfitsChargeableToCorporationTax"):
            current = by_period(report, tag)
            baseline = by_period(empty, tag)
            self.assertEqual([(a, b) for a, b, _ in current], [(a, b) for a, b, _ in baseline])
            self.assertEqual({(start, value - old) for (start, _, value), (_, _, old)
                              in zip(current, baseline)}, {("2020-01-01", 98), ("2019-01-01", 142)})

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
