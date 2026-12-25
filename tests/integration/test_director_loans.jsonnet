local test = import "jsonnetunit/test.libsonnet";
local lib = import "lib/frs102.libsonnet";
local metadata = import "test-examples/metadata.jsonnet";
local loans = {
    advances: { "2020-12-31": 300, "2019-12-31": 200 },
    repayments: { "2020-12-31": 500, "2019-12-31": 0 },
    outstanding: { "2020-12-31": 0, "2019-12-31": 200 },
    terms: "Unsecured, repayable on demand at 3% interest.",
};
local report(sheet, md) =
    local c = { metadata: md, resource(name):: import "test-examples/detail/signature.jsonnet" };
    lib.from_element_def({
        element: "frs102",
        elements: [{ element: sheet, signature: "signature" }],
    }, c).with_metadata(md).report;
local withLoans = metadata + { directors +: { loans: loans } };
local micro = report("balance-sheet-unaudited-micro", withLoans);
local body(r) = r.elements[0].elements[0].root.content;

test.suite({
    testNoNoteWithoutLoans: {
        local plain = report("balance-sheet-unaudited-micro", metadata),
        actual: [w.id for w in plain.worksheets if w.id == "director-loan"],
        expect: [],
    },
    testRepaidLoanRemainsBelowBalanceSheet: {
        local disclosure(sheet) =
            local r = report(sheet, withLoans);
            local items = body(r);
            local table = std.find("balance-sheet", [std.get(e, "worksheet") for e in items])[0];
            local note = items[table + 1].content;
            local terms = note[2].content;
            [note[1].worksheet, r.taxonomy.tags[terms.fact], terms.context, terms.content],
        actual: std.all([
            disclosure(sheet) == [
                "director-loan",
                "uk-direp:GeneralDescriptionAdvancesCreditsToDirectorsIncludingTermsInterestRates",
                "report-period",
                loans.terms,
            ]
            for sheet in ["balance-sheet", "balance-sheet-audited-micro", "balance-sheet-unaudited-micro"]
        ]),
        expect: true,
    },
    testLoanFactsRetainComparativesAndZeroBalance: {
        local ws = [w for w in micro.worksheets if w.id == "director-loan"][0],
        local rows = { [c.id]: c for c in micro.computations },
        actual: {
            [micro.taxonomy.tags[id]]: [rows[id].period, rows[id].values]
            for id in ws.computations
        },
        expect: {
            "uk-direp:AdvancesCreditsMadeInPeriodDirectors": ["in-year", loans.advances],
            "uk-direp:AdvancesCreditsRepaidInPeriodDirectors": ["in-year", loans.repayments],
            "uk-direp:AdvancesCreditsDirectors": ["at-end", loans.outstanding],
        },
    },
})
