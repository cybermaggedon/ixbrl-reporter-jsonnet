local test = import "jsonnetunit/test.libsonnet";
local lib = import "lib/frs102.libsonnet";
local metadata = import "test-examples/metadata.jsonnet";
local loans = {
    advances: { "2020-12-31": 300, "2019-12-31": 200 },
    repayments: { "2020-12-31": 500, "2019-12-31": 0 },
    outstanding: { "2020-12-31": 0, "2019-12-31": 200 },
    terms: "Unsecured, repayable on demand at 3% interest.",
};
local withLoans = metadata + { directors +: { loans: loans } };
local initial = lib.components.frs102({ metadata:: withLoans });
local facts(report) =
    local sheet = [w for w in report.worksheets if w.id == "director-loan"][0];
    local rows = { [c.id]: c for c in report.computations };
    {
        [report.taxonomy.tags[id]]: [rows[id].period, rows[id].values]
        for id in sheet.computations
    };

test.suite({
    testRepaidLoanAndComparatives: {
        local report = lib.components.frs102({}).with_metadata(withLoans).report,
        actual: facts(report),
        expect: {
            "uk-direp:AdvancesCreditsMadeInPeriodDirectors": ["in-year", loans.advances],
            "uk-direp:AdvancesCreditsRepaidInPeriodDirectors": ["in-year", loans.repayments],
            "uk-direp:AdvancesCreditsDirectors": ["at-end", loans.outstanding],
        },
    },
    testRemovalClearsAllLoanData: {
        local omitted(md) =
            local r = initial.with_metadata(md).report;
            r["director-loan-note"] == [] &&
            [w.id for w in r.worksheets if w.id == "director-loan"] == [] &&
            [c.id for c in r.computations if std.startsWith(c.id, "director-loan-")] == [],
        actual: [omitted(metadata), omitted("//import test/metadata.yaml")],
        expect: [true, true],
    },
    testOutstandingBalanceUsesExistingComputation: {
        local md = withLoans + { directors +: { loans +: { outstanding: "receivable" } } },
        local due = lib.line("receivable", "Due from directors").at_end() + { accounts: ["Assets:Loan"] },
        local report = initial.with_metadata(md).include_computations([due]).report,
        local balance = [r for r in report.computations if r.id == "director-loan-outstanding"][0],
        actual: [report.taxonomy.tags[balance.id], balance.period, balance.inputs],
        expect: ["uk-direp:AdvancesCreditsDirectors", "at-end", ["receivable"]],
    },
})
