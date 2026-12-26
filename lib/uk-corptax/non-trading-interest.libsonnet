// Add interest receivable to the DPL, remove it from the trade and bring it
// into company profits once. Apply after the company's own mapping changes.
function(lib, config, bank, non_bank)
if bank == [] && non_bank == [] then config else
local adjustment = "adjustments-non-trading-loan-relationship-credits-per-accounts";
local credit = "profits-and-gains-from-non-trading-loan-relationships";
local net = "net-non-trading-interest";
local summary = "non-trading-interest-subtotal";
local computations = config.report.computations;
local pbt = "profit-before-tax";
local trade = "ct-trading-profits-raw";
local profits = "profits-before-other-deductions-and-reliefs";
local ttp = "total-profits-chargeable-to-corporation-tax";

// Normalise receipts to pennies. Do not round profit to pennies: other
// adjustments, notably R&D, can legitimately contain fractions of a penny.
local nearest(input, scale) = {
    kind: "factor", factor: 1 / scale,
    input: {
        kind: "round", direction: "nearest",
        input: { kind: "factor", factor: scale, input: input },
    },
};
// (1000 + 24.07) - 24.07 lands one float below 1000. Allow one
// binary64 relative rounding step before truncation, not a fixed currency
// increment: the gap between adjacent floats grows with the amount.
local beforeTruncation(input) = {
    kind: "factor", factor: 1 + std.pow(2, -52), input: input,
};
local wholePounds = {
    "ct-trading-profits": "ct-trading-profits-if-pos",
    [ttp]: ttp + "-raw",
};

local accounts(rows, row) =
    if std.isString(row) then accounts(rows, rows[row])
    else if "accounts" in row then row.accounts
    else if "inputs" in row then std.flatMap(function(input) accounts(rows, input), row.inputs)
    else if "input" in row then accounts(rows, row.input)
    else [];

// CSV matches any prefix. GnuCash and Piecash only descend at ':' boundaries.
local overlap(a, b, csv) =
    local sep = if csv then "" else ":";
    std.startsWith(a + sep, b + sep) || std.startsWith(b + sep, a + sep);

// Normalise each source total too, so cancelling credits and reversals
// cannot leave a tiny negative balance in the credit-only sum.
local interest(id, label, paths) =
    if paths == [] then [] else [
        lib.computation(id, label).in_year().suppress_if_zero()
        + nearest({ kind: "line", period: "in-year", accounts: paths }, 100),
    ];
local lines =
    interest("bank-interest-received", "Bank interest receivable", bank)
    + interest("non-bank-interest-received", "Non-bank interest receivable", non_bank);
local ids = [row.id for row in lines];

// These rows depend only on one another. Prepend them in dependency order
// without re-sorting or replacing the caller's other computations.
local extra = lines + [
    lib.sum(net, "Net non-trading interest").in_year() + { inputs: ids, minimum: 0 },
    // In 1.3.1 compare accepts a floating-point alternative but sum does
    // not enforce minimum. A deficit has no valid box 170 value: propagate
    // an undefined amount to the integer-pence conversion, which rejects it
    // before the renderer can emit a negative credit or reduce box 315.
    lib.computation(credit, "Non-trading interest income").in_year()
        .segment("business-type", "company") + nearest({
            kind: "compare", comparison: "greater-or-equal", value: 0,
            "if-false": "NaN",
            input: net,
        }, 100),
    // The worksheet is a breakdown of the accounts, not the return. Only
    // the profits table should emit the tax-period tag for box 170.
    lib.sum(summary, "Non-trading interest income").in_year().suppress_if_zero()
        + { inputs: [credit] },
    lib.factor(adjustment, "Less: non-trading interest receivable")
        .with_factor(-1).in_year().suppress_if_zero()
        .segment("business-name", "metadata.business.company-name")
        .segment("business-type", "trade")
        .segment("loss-reform", "post-loss-reform")
        .segment("territory", "uk") + { input: credit },
];
local interestRows = [row.id for row in extra];
assert [row.id for row in computations if std.member(interestRows, row.id)] == [] :
    "Non-trading loan relationship credits are already configured";
local additions = {
    [pbt]: ids,
    [trade]: [adjustment],
    [profits]: [credit],
};
// Follow the split through the trade and company totals. Additional expenses,
// adjustments and reliefs are allowed, but must not re-use the interest.
local requiredInputs(years) = {
    [pbt]: ids,
    "profit-after-tax": [pbt],
    "profit-loss-per-accounts": [pbt],
    [trade]: ["profit-loss-per-accounts", adjustment],
    "ct-net-trading-profits": ["ct-trading-profits"],
    [profits]: ["ct-net-trading-profits", credit],
    "profits-before-charges-and-group-relief": [profits],
    [ttp + "-raw"]: ["profits-before-charges-and-group-relief"],
    "ct-profit-before-tax-total": ["ct-profit-before-tax-" + fy for fy in years],
    "ct-tax-total": ["ct-tax-" + fy for fy in years],
};
local financialYear(date) =
    std.parseInt(date[:4]) - (if date[5:10] < "04-01" then 1 else 0);
local financialYears(tax) =
    if "period" in tax && financialYear(tax.period.start) == financialYear(tax.period.end)
    then ["fy1"] else ["fy1", "fy2"];

local once(items, id) = std.length(std.find(id, items)) == 1;
local linked(row, inputs) =
    std.member(["group", "sum"], row.kind) &&
    !("zero-if" in row) &&
    [id for id in inputs if !once(row.inputs, id)] == [];
local breakdown(row) =
    row.kind == "group" && !("hide-breakdown" in row && row["hide-breakdown"]) &&
    !("suppress-if-zero" in row && row["suppress-if-zero"]);
local displays(worksheets, name, requiredRows) =
    local matches = [s for s in worksheets if s.id == name];
    local items = [if std.isString(item) then item else item.id for item in matches[0].computations];
    std.length(matches) == 1 && "kind" in matches[0] && matches[0].kind == "simple" &&
    [id for id in requiredRows if !once(items, id)] == [];

local addSummary(sheet) =
    local pos = std.find("ct-profit-before-tax-total", sheet.computations);
    local split = if pos == [] then std.length(sheet.computations) else pos[0];
    sheet + { computations: super.computations[:split] + [summary] + super.computations[split:] };

// The short form has only worksheet pages. Add a profits page there,
// but never infer that a referenced or nested page is missing.
local worksheetPage(page) =
    std.isObject(page) && "kind" in page && page.kind == "page" &&
    std.isArray(page.elements) && std.length(page.elements) == 1 &&
    std.isObject(page.elements[0]) && page.elements[0].kind == "worksheet";
local withProfits(element) =
    if std.isObject(element) && "kind" in element && element.kind == "composite" &&
       std.isArray(element.elements) && element.elements != [] &&
       std.length(std.filter(worksheetPage, element.elements)) == std.length(element.elements)
    then element + { elements: [lib.components.profits({})] + super.elements }
    else element;

config
.include_tags({
    "bank-interest-received": "dpl:BankInterestSimilarIncomeReceivable",
    "non-bank-interest-received": "dpl:Non-bankInterestSimilarIncomeReceivable",
}) + {
    local csv = "accounts" in self && "kind" in self.accounts && self.accounts.kind == "csv",
    local tax = if "metadata" in self && std.isObject(self.metadata) && "tax" in self.metadata
                then self.metadata.tax else {},
    local years = financialYears(tax),
    report +: {
        local required = requiredInputs(years),
        // A legacy single-FY report may retain a zero-length FY2. Its
        // apportioned totals are not new accounts contributing to profit.
        local allocations = requiredInputs(["fy1", "fy2"]),
        local rows = { [row.id]: row for row in self.computations },
        local broken = [id for id in std.objectFields(required)
                        if !(id in rows) || !linked(rows[id], required[id])],
        local other = [
            input for id in std.objectFields(required) for input in rows[id].inputs
            if !std.member(allocations[id], input)
        ],
        local paths = bank + non_bank + std.flatMap(function(input) accounts(rows, input), other),
        // These checks see the final definitions, even after further updates.
        assert broken == [] :
            "Non-trading interest: check inputs to profit computations: " + std.join(", ", broken),
        assert rows["ct-trading-profits-if-pos"].kind == "compare" &&
               rows["ct-trading-profits-if-pos"].comparison == "greater" &&
               rows["ct-trading-profits-if-pos"].input == trade :
            "Trading profit must use the adjusted trade result",
        assert [id for id in std.objectFields(wholePounds)
                if rows[id].kind != "round" || rows[id].direction != "down" ||
                   rows[id].input != beforeTruncation(wholePounds[id])] == [] :
            "Non-trading interest requires noise correction before whole-pound truncation",
        assert [fy for fy in years
                if rows["ct-profit-before-tax-" + fy + "-raw"].input != ttp ||
                   rows["ct-profit-before-tax-" + fy].input != "ct-profit-before-tax-" + fy + "-raw" ||
                   rows["ct-tax-" + fy].input != "ct-profit-before-tax-" + fy] == [] :
            "Apportion total chargeable profits including non-trading interest",
        assert [row.id for row in extra if rows[row.id] + { description: row.description } != row] == [] :
            "Do not override the non-trading interest lines, credit or adjustment",
        assert (std.length([s for s in self.worksheets if s.id == "tax-calculation"]) == 0 ||
                displays(self.worksheets, "tax-calculation", [trade, summary])) && breakdown(rows[trade]) :
            "The tax-calculation worksheet must show the trading profit breakdown and interest subtotal",
        assert displays(self.worksheets, "detailed-profit-and-loss", [pbt]) && breakdown(rows[pbt]) :
            "The detailed-profit-and-loss worksheet must show the profit-before-tax breakdown",
        assert [a for a in bank + non_bank
                if std.length([b for b in paths if overlap(a, b, csv)]) != 1] == [] :
            "Exclude overlapping interest accounts from turnover and other profit lines",

        "profit-facts": (import "profits.libsonnet").facts(includeInterest=true),
        elements: if std.isArray(super.elements) then std.map(withProfits, super.elements)
                  else super.elements,
        worksheets: [
            if sheet.id == "tax-calculation" then addSummary(sheet) else sheet
            for sheet in super.worksheets
        ],
        computations: extra + [
            if row.id in additions then row + { inputs +: additions[row.id] }
            else if row.id in wholePounds then row + { input: beforeTruncation(super.input) }
            else row
            for row in computations
        ],
    },
}
