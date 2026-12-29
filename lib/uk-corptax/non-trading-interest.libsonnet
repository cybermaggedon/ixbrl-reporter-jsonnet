// Use the same signed net amount for the trade reconciliation and box 170.
function(lib, config, bank, non_bank)
assert std.isArray(bank) && std.isArray(non_bank) : "Supply lists of non-trading interest accounts";
if bank == [] && non_bank == [] then config else
local net = "net-non-trading-interest";
local credit = "profits-and-gains-from-non-trading-loan-relationships";
local deduct = "adjustments-non-trading-loan-relationship-credits-per-accounts";
local addBack = "adjustments-non-trading-loan-relationship-debits-per-accounts";

local interest(id, label, paths) =
    if paths == [] then [] else [lib.line(id, label).in_year().suppress_if_zero() + { accounts: paths }];
local lines = interest("bank-interest-received", "Bank interest receivable", bank)
            + interest("non-bank-interest-received", "Non-bank interest receivable", non_bank);
local ids = [line.id for line in lines];
local adjustment(id, label) = lib.sum(id, label).in_year().suppress_if_zero()
    .segment("business-name", "metadata.business.company-name")
    .segment("business-type", "trade")
    .segment("loss-reform", "post-loss-reform")
    .segment("territory", "uk") + { inputs: [{ kind: "factor", factor: -1, input: net }] };
local extra = lines + [
    lib.sum(net, "Net non-trading interest").in_year() + { inputs: ids },
    adjustment(deduct, "Less: non-trading interest credits").zero_if_greater_than_zero(),
    adjustment(addBack, "Add: non-trading interest debits").zero_if_less_than_zero(),
    // Do not claim relief for a deficit automatically.
    lib.sum(credit, "Non-trading interest profits (box 170)").in_year()
        .segment("business-type", "company").zero_if_less_than_zero() + { inputs: [net] },
];
local additions = {
    "profit-before-tax": ids,
    "ct-trading-profits-raw": [deduct, addBack],
    "profits-before-other-deductions-and-reliefs": [credit],
};
local extend(row) =
    if row.id in additions then row + {
        inputs +: [id for id in additions[row.id] if !std.member(row.inputs, id)],
    } else row;
local showCredit(sheet) =
    if sheet.id != "tax-calculation" || !std.objectHas(sheet, "computations") then sheet
    else if std.member(sheet.computations, credit) then sheet
    else
        local pos = std.find("ct-profit-before-tax-total", sheet.computations);
        local i = if pos == [] then std.length(sheet.computations) else pos[0];
        sheet + { computations: super.computations[:i] + [credit] + super.computations[i:] };

// Compare active account paths, not every line in the library. The CSV
// reader matches raw prefixes; GnuCash readers descend at ':' boundaries.
local checkAccounts(rows, backend) =
    local paths(item) =
        if std.isString(item) then
            assert item in rows : "Define " + item + " before checking the interest mapping";
            paths(rows[item])
        else if item.kind == "line" then
            assert std.isArray(item.accounts) : "Use explicit account paths for non-trading interest";
            item.accounts
        else if item.kind == "group" || item.kind == "sum" then std.flatMap(paths, item.inputs)
        else if item.kind == "constant" then []
        else paths(item.input);
    local sep = if backend == "csv" then "" else ":";
    local under(a, b) = std.startsWith(a + sep, b + sep);
    local income = paths("profit-before-tax");
    assert [a for a in income if std.startsWith(a, "//")] == [] && !std.startsWith(backend, "//") :
        "Use explicit account paths and backend for non-trading interest";
    [a for a in bank + non_bank if std.length([b for b in income if under(a, b) || under(b, a)]) != 1] == [];

config
.include_tags({
    "bank-interest-received": "dpl:BankInterestSimilarIncomeReceivable",
    "non-bank-interest-received": "dpl:Non-bankInterestSimilarIncomeReceivable",
})
.include_sign_reverse({ [deduct]: true }) + {
    local final = self,
    with_non_trading_interest(bank=[], non_bank=[])::
        error "Supply bank and non_bank together in one with_non_trading_interest call",
    include_computations(updates):: super.include_computations(std.map(extend, updates)),
    replace_worksheet(id, val):: super.replace_worksheet(id, showCredit(val)),
    report +: {
        computations: extra + std.map(extend, super.computations),
        // Check the finished mappings, not a partial computation update.
        worksheets:
            local rows = { [row.id]: row for row in self.computations };
            local backend = if "accounts" in final && "kind" in final.accounts then final.accounts.kind else "";
            assert checkAccounts(rows, backend) :
                "Exclude interest accounts from trading income and avoid overlapping interest accounts";
            std.map(showCredit, super.worksheets),
    },
}
