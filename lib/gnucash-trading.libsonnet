// Currency trading splits sit outside Income and Expenses. A credit is a gain.
function(lib, config, account, dpl)
assert std.isString(account) && account != "" : "Supply the GnuCash currency trading account path";
local closing = lib.line("fx-closing", "Cumulative foreign exchange gain (loss)")
    .at_end().reverse_sign() + { accounts: [account] };
local movement = lib.sum("fx-in-year", "Foreign exchange losses (gains)").in_year() + {
    inputs: [closing.id, { kind: "line", period: "at-start", accounts: [account] }],
};
local cash = "fx-on-cash";
local exclude = "fx-cash-adjustment";
local rows = if dpl then [
    closing,
    movement.segment("expense-type", "administrative-expenses").suppress_if_zero(),
] else [
    closing, movement,
    lib.sum("fx-gain", "Foreign exchange gain").in_year().zero_if_less_than_zero()
        + { inputs: [movement.id] },
    lib.sum("fx-loss", "Foreign exchange loss").in_year().zero_if_greater_than_zero()
        + { inputs: [movement.id] },
    lib.computation(cash, "Exchange rate effects on cash and cash equivalents")
        .in_year().suppress_if_zero() + { kind: "constant", values: "//ref currency-trading.cash-effects" },
    lib.factor(exclude, "Remove exchange gains (losses) on cash")
        .in_year().suppress_if_zero().with_factor(-1) + { input: cash },
];
local additions = if dpl then {
    "total-costs": movement.id,
} else {
    "other-operating-income": "fx-gain",
    "other-charges": "fx-loss",
    "capital-and-reserves": closing.id,
    "cash-from-operations": exclude,
    "net-cash-from-operating-activities": exclude,
    "cash-at-end-of-year": cash,
};

// Changes in working capital must include revaluation of opening balances.
// Otherwise a debtor appreciating by £7 looks like a £7 cash receipt.
local workingCapital = ["trade-and-other-receivables", "trade-payables", "inventories"];
local extend(row) =
    if !dpl && row.kind == "line" && std.member(workingCapital, row.id) then
        row + {
            kind: "sum",
            inputs: [
                row + { id:: null, period: "at-end" },
                { kind: "factor", factor: -1, input: row + { id:: null, period: "at-start" } },
            ],
        }
    else if !(row.id in additions) then row
    else if row.kind == "sum" || row.kind == "group" then
        if std.member(row.inputs, additions[row.id]) then row
        else row + { inputs +: [additions[row.id]] }
    else
        // Keep the caller's calculation intact under the original public ID.
        row + { kind: "sum", inputs: [row + { id:: null }, additions[row.id]] };

local report = if dpl then config
    .include_tags({ [movement.id]: "dpl:OtherForeignExchangeLossGain" })
    .include_sign_reverse({ [movement.id]: true })
    else config.include_tags({
        [cash]: "uk-core:IncreaseDecreaseInCashCashEquivalentsFromForeignExchangeDifferences",
        [exclude]: "uk-core:GainLossOnCashCashEquivalentsFromForeignExchangeDifferences",
    }).include_sign_reverse({ [exclude]: true });
report + {
    // The renderer must not read an unchecked book: the currency side
    // of a securities trade looks just like any other trading split.
    "currency-trading": { account: account, file: config.accounts.file },
    accounts +: { file: "//ref currency-trading.checked-file" },
    with_accounts_file(file):: self + { "currency-trading" +: { file: file } },
    with_currency_trading(account="Trading:CURRENCY"):: error "Currency trading already configured",
    include_computations(updates):: super.include_computations(std.map(extend, updates)),
    report +: { computations: rows + std.map(extend, super.computations) },
}
