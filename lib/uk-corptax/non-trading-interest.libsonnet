// Add interest receivable to the DPL, remove it from the trade and bring it
// into company profits once. Apply after the company's own mapping changes.
function(lib, config, bank, non_bank)
if bank == [] && non_bank == [] then config else
local adjustment = "adjustments-non-trading-loan-relationship-credits-per-accounts";
local credit = "profits-and-gains-from-non-trading-loan-relationships";
local computations = config.report.computations;
local pbt = "profit-before-tax";
local trade = "ct-trading-profits-raw";
local profits = "profits-before-other-deductions-and-reliefs";
local ttp = "total-profits-chargeable-to-corporation-tax";

// The reporter uses floats and truncates towards zero. Restore penny precision
// *before* truncation: (1000 + 24.07) - 24.07 can be 999.9999999999999.
local money(input) = {
    kind: "factor", factor: 0.01,
    input: {
        kind: "round", direction: "nearest",
        input: { kind: "factor", factor: 100, input: input },
    },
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
        + money({ kind: "line", period: "in-year", accounts: paths }),
    ];
local lines =
    interest("bank-interest-received", "Bank interest receivable", bank)
    + interest("non-bank-interest-received", "Non-bank interest receivable", non_bank);
local ids = [row.id for row in lines];

// These rows depend only on one another. Prepend them in dependency order
// without re-sorting or replacing the caller's other computations.
local extra = lines + [
    lib.sum(credit, "Non-trading interest income").in_year().suppress_if_zero()
        .segment("business-type", "company") + { inputs: ids, minimum: 0 },
    lib.factor(adjustment, "Less: non-trading interest receivable")
        .with_factor(-1).in_year().suppress_if_zero()
        .segment("business-name", "metadata.business.company-name")
        .segment("business-type", "trade")
        .segment("loss-reform", "post-loss-reform")
        .segment("territory", "uk") + { input: credit },
];
assert [row.id for row in computations if std.member(ids + [credit, adjustment], row.id)] == [] :
    "Non-trading loan relationship credits are already configured";
local additions = {
    [pbt]: ids,
    [trade]: [adjustment],
    [profits]: [credit],
};
// Follow the split through the trade and company totals. Additional expenses,
// adjustments and reliefs are allowed, but must not re-use the interest.
local required = {
    [pbt]: ids,
    "profit-after-tax": [pbt],
    "profit-loss-per-accounts": [pbt],
    [trade]: ["profit-loss-per-accounts", adjustment],
    "ct-net-trading-profits": ["ct-trading-profits"],
    [profits]: ["ct-net-trading-profits", credit],
    "profits-before-charges-and-group-relief": [profits],
    [ttp + "-raw"]: ["profits-before-charges-and-group-relief"],
    "ct-profit-before-tax-total": ["ct-profit-before-tax-fy1", "ct-profit-before-tax-fy2"],
    "ct-tax-total": ["ct-tax-fy1", "ct-tax-fy2"],
};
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

local sheets = [s for s in config.report.worksheets if s.id == "tax-calculation"];
assert std.length(sheets) == 1 : "Expected one tax-calculation worksheet";
local tax = sheets[0];
local pos = std.find("ct-profit-before-tax-total", tax.computations);
local split = if pos == [] then std.length(tax.computations) else pos[0];

config
.replace_worksheet("tax-calculation", tax + {
    computations: super.computations[:split] + [credit] + super.computations[split:],
})
.include_tags({
    "bank-interest-received": "dpl:BankInterestSimilarIncomeReceivable",
    "non-bank-interest-received": "dpl:Non-bankInterestSimilarIncomeReceivable",
}) + {
    local csv = "accounts" in self && "kind" in self.accounts && self.accounts.kind == "csv",
    report +: {
        local rows = { [row.id]: row for row in self.computations },
        local broken = [id for id in std.objectFields(required)
                        if !(id in rows) || !linked(rows[id], required[id])],
        local other = [
            input for id in std.objectFields(required) for input in rows[id].inputs
            if !std.member(required[id], input)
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
                   rows[id].input != money(wholePounds[id])] == [] :
            "Non-trading interest requires penny precision before whole-pound truncation",
        assert [fy for fy in ["fy1", "fy2"]
                if rows["ct-profit-before-tax-" + fy + "-raw"].input != ttp ||
                   rows["ct-profit-before-tax-" + fy].input != "ct-profit-before-tax-" + fy + "-raw" ||
                   rows["ct-tax-" + fy].input != "ct-profit-before-tax-" + fy] == [] :
            "Apportion total chargeable profits including non-trading interest",
        assert [row.id for row in extra if rows[row.id] + { description: row.description } != row] == [] :
            "Do not override the non-trading interest lines, credit or adjustment",
        assert displays(self.worksheets, "tax-calculation", [trade, credit]) && breakdown(rows[trade]) :
            "The tax-calculation worksheet must show the trading profit breakdown and interest credit",
        assert displays(self.worksheets, "detailed-profit-and-loss", [pbt]) && breakdown(rows[pbt]) :
            "The detailed-profit-and-loss worksheet must show the profit-before-tax breakdown",
        assert [a for a in bank + non_bank
                if std.length([b for b in paths if overlap(a, b, csv)]) != 1] == [] :
            "Exclude overlapping interest accounts from turnover and other profit lines",

        computations: extra + [
            if row.id in additions then row + { inputs +: additions[row.id] }
            else if row.id in wholePounds then row + { input: money(super.input) }
            else row
            for row in computations
        ],
    },
}
