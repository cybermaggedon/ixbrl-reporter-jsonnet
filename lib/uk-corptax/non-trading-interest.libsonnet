// Add interest receivable to the DPL, remove it from the trade and bring it
// into company profits once. Apply after the company's own mapping changes.
function(lib, config, bank, non_bank)
if bank == [] && non_bank == [] then config else
local adjustment = "adjustments-non-trading-loan-relationship-credits-per-accounts";
local credit = "profits-and-gains-from-non-trading-loan-relationships";
local computations = config.report.computations;

// A parent account includes all descendants, so check the actual P&L
// sources rather than just comparing the names of the summary lines.
local accounts(rows, row) =
    if std.isString(row) then accounts(rows, rows[row])
    else if "accounts" in row then row.accounts
    else if "inputs" in row then std.flatMap(function(input) accounts(rows, input), row.inputs)
    else if "input" in row then accounts(rows, row.input)
    else [];
local overlap(a, b) = std.startsWith(a + ":", b + ":") || std.startsWith(b + ":", a + ":");

local interest(id, label, paths) =
    lib.line(id, label).in_year().suppress_if_zero() + { accounts: paths };
local lines = [row for row in [
    interest("bank-interest-received", "Bank interest receivable", bank),
    interest("non-bank-interest-received", "Non-bank interest receivable", non_bank),
] if row.accounts != []];
local ids = [row.id for row in lines];

// These rows depend only on one another. Prepend them in dependency order
// without re-sorting or replacing the caller's other computations.
local extra = lines + [
    lib.sum(credit, "Non-trading interest income").in_year().suppress_if_zero()
        .segment("business-type", "company") + { inputs: ids },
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
    "profit-before-tax": ids,
    "ct-trading-profits-raw": [adjustment],
    "profits-before-other-deductions-and-reliefs": [credit],
};
local tax = [s for s in config.report.worksheets if s.id == "tax-calculation"][0];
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
    report +: {
        // A later replacement must not leave just one side of the transfer.
        local rows = { [row.id]: row for row in self.computations },
        local income = accounts(rows, "profit-before-tax"),
        local sheets = [s for s in self.worksheets if s.id == "tax-calculation"],
        assert [id for group in std.objectFields(additions) for id in additions[group]
                if std.length(std.find(id, rows[group].inputs)) != 1] == [] :
            "Apply with_non_trading_interest after replacing profit computations",
        assert std.length(sheets) == 1 && std.length(std.find(credit, sheets[0].computations)) == 1 :
            "Apply with_non_trading_interest after replacing the tax-calculation worksheet",
        assert [a for a in accounts(rows, credit)
                if std.length([b for b in income if overlap(a, b)]) != 1] == [] :
            "Exclude non-trading interest accounts from turnover and other profit lines",

        computations: extra + [
            if row.id in additions then row + { inputs +: additions[row.id] } else row
            for row in computations
        ],
    },
}
