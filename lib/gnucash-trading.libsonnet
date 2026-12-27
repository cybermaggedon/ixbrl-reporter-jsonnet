// GnuCash balances each currency under Trading, outside Income and Expenses.
// A credit is a gain, but the reporter does not reverse TRADING accounts.
function(lib, config, account, dpl)
assert std.isString(account) && account != "" : "Supply the GnuCash currency trading account path";
local closing = lib.line("fx-closing", "Cumulative foreign exchange gain (loss)")
    .at_end().reverse_sign() + { accounts: [account] };

// Revalue the two balances at their own dates. In-year splits alone miss
// exchange movements on balances carried forward from the previous year.
local movement = lib.sum("fx-in-year", "Foreign exchange losses (gains)").in_year() + {
    inputs: [closing.id, { kind: "line", period: "at-start", accounts: [account] }],
};
local rows = if dpl then [
    closing,
    movement.segment("expense-type", "administrative-expenses").suppress_if_zero(),
] else [
    closing, movement,
    lib.sum("fx-gain", "Foreign exchange gain").in_year().zero_if_less_than_zero()
        + { inputs: [movement.id] },
    lib.sum("fx-loss", "Foreign exchange loss").in_year().zero_if_greater_than_zero()
        + { inputs: [movement.id] },
];
local additions = if dpl then {
    "total-costs": movement.id,
} else {
    "other-operating-income": "fx-gain",
    "other-charges": "fx-loss",
    "capital-and-reserves": closing.id,
};
local extend(row) =
    if row.id in additions && !std.member(row.inputs, additions[row.id]) then
        row + { inputs +: [additions[row.id]] }
    else row;
local report = if dpl then config
    .include_tags({ [movement.id]: "dpl:OtherForeignExchangeLossGain" })
    .include_sign_reverse({ [movement.id]: true })
    else config;
report + {
    with_currency_trading(account="Trading:CURRENCY"):: error "Currency trading already configured",
    include_computations(updates):: super.include_computations(std.map(extend, updates)),
    report +: { computations: rows + std.map(extend, super.computations) },
}
