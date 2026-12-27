local test = import "jsonnetunit/test.libsonnet";
local ct = import "lib/uk-corptax.libsonnet";
local frs = import "lib/frs102.libsonnet";
local rows(cfg) = { [r.id]: r for r in cfg.report.computations };

test.suite({
    testCustomCurrencySubtreeAtBothDates: {
        local prices = rows(frs.components.frs102({}).with_currency_trading(account="Handel:Währung")),
        local end = prices["fx-closing"],
        local start = prices["fx-in-year"].inputs[1],
        actual: [start.accounts, end.accounts],
        expect: [["Handel:Währung"], ["Handel:Währung"]],
    },
    testCustomCostsInEitherOrder: {
        local base = ct.components.corptax({}) + { report +: { computations: [] } },
        local updates = [
            ct.line("fees", "Fees").in_year() + { accounts: ["Expenses:Fees"] },
            ct.group("total-costs", "My costs").in_year() + { inputs: ["fees"] },
        ],
        local costs(cfg) = rows(cfg)["total-costs"].inputs,
        actual: [
            costs(base.with_currency_trading().include_computations(updates)),
            costs(base.include_computations(updates).with_currency_trading()),
        ],
        expect: [["fees", "fx-in-year"], ["fees", "fx-in-year"]],
    },
    testLineOverridesKeepTheUnderlyingAmount: {
        local combined(base, id) =
            local custom = frs.line(id, "Custom line").in_year().reverse_sign() + { accounts: ["Custom"] };
            local amounts(cfg) =
                local row = rows(cfg)[id];
                [row.kind, row.inputs[0].accounts, row.inputs[0]["reverse-sign"], row.inputs[1]];
            [
                amounts(base.with_currency_trading().include_computations([custom])),
                amounts(base.include_computations([custom]).with_currency_trading()),
            ],
        local accounts = frs.components.frs102({}) + { report +: { computations: [] } },
        local tax = ct.components.corptax({}) + { report +: { computations: [] } },
        actual: combined(accounts, "other-operating-income") + combined(tax, "total-costs"),
        expect: [
            ["sum", ["Custom"], true, "fx-gain"],
            ["sum", ["Custom"], true, "fx-gain"],
            ["sum", ["Custom"], true, "fx-in-year"],
            ["sum", ["Custom"], true, "fx-in-year"],
        ],
    },
})
