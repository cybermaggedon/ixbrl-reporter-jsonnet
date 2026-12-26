local test = import "jsonnetunit/test.libsonnet";
local lib = (import "lib/uk-corptax.libsonnet") + {
    accounts +: { line_inputs +: { income: ["Income:Sales"] } },
};
local base = lib.components.corptax({});
local bank = "bank-interest-received";
local other = "non-bank-interest-received";
local credit = "profits-and-gains-from-non-trading-loan-relationships";
local interest(cfg) = cfg.with_non_trading_interest(bank=["Income:Bank"], non_bank=["Income:HMRC"]);
local rows(cfg) = { [row.id]: row for row in cfg.report.computations };
local result = interest(base);
local computed = rows(result);

test.suite({
    testInterestOutsideTurnover: {
        actual: [computed.income.accounts, computed[bank].accounts, computed[other].accounts,
                 computed["profit-before-tax"].inputs],
        expect: [["Income:Sales"], ["Income:Bank"], ["Income:HMRC"],
                 rows(base)["profit-before-tax"].inputs + [bank, other]],
    },
    testTaxableTradeUsesWorksheetResult: {
        actual: [computed["ct-trading-profits-if-pos"].input, computed["ct-trading-profits-if-neg"].input],
        expect: ["ct-trading-profits-raw", "ct-trading-profits-raw"],
    },
    testCreditEntersCompanyProfitsOnce: {
        actual: computed["profits-before-other-deductions-and-reliefs"].inputs,
        expect: ["ct-net-trading-profits", credit],
    },
    testCustomAdjustmentInEitherOrder: {
        // A company mapping can name an adjustment before its computation
        // has been added. Exercise just that dependency, not the entire book.
        local trade = lib.group("ct-trading-profits-raw", "My trade").in_year()
                      + { inputs: ["adjustment"] },
        local custom = base + { report +: { computations: [trade] } },
        local changes = [
            lib.line("adjustment", "Balancing charge").in_year() + { accounts: ["Adjustments:Charge"] },
            trade,
        ],
        local inputs(cfg) = rows(cfg)["ct-trading-profits-raw"].inputs,
        local expected = [
            "adjustment",
            "adjustments-non-trading-loan-relationship-credits-per-accounts",
            "adjustments-non-trading-loan-relationship-debits-per-accounts",
        ],
        actual: [inputs(interest(custom.include_computations(changes))),
                 inputs(interest(custom).include_computations(changes))],
        expect: [expected, expected],
    },
    testMixedInterestFeedsOneNetBalance: {
        actual: computed["net-non-trading-interest"].inputs,
        expect: [bank, other],
    },
    testSingleBankAccountNeedsNoNonBankMapping: {
        local bankOnly = rows(base.with_non_trading_interest(bank=["Income:Bank"])),
        actual: bankOnly["net-non-trading-interest"].inputs,
        expect: [bank],
    },
})
