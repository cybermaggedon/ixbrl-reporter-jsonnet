// Unaudited micro-entity accounts use the FRS 102 taxonomy and components.
local frs102 = import "frs102.libsonnet";

frs102 + {
    accounts +: {
        compound_inputs +: {
            "other-operating-income" +: ["interest-received"],
            "other-charges" +: ["interest-paid"],
            "profit-before-tax": super.profit,
            profit: ["profit-before-tax", "tax"],

            // Interest is already signed in the P&L. Exclude it from operations:
            // investing and financing report it separately, and tax is applied
            // once in the operating cash flow, not in its starting profit.
            "operating-profit": [
                "profit-before-tax",
                { kind: "factor", input: "interest-received", factor: -1 },
                { kind: "factor", input: "interest-paid", factor: -1 },
            ],
            "cash-inflow": ["operating-profit"],
            "net-cash-from-operating-activities": [
                if id == "profit" then "operating-profit" else id
                for id in super["net-cash-from-operating-activities"]
            ],
        },
    },

    // Select the pages and the accounts-type tag together. The latter also
    // controls redaction of metadata in the Companies House copy.
    unaudited_accounts(c, filleted, accounts_file, accounts_kind, notes="simple-notes", computations=[])::
        local definition = {
            element: "frs102",
            accounting_standards: "micro-entities",
            accounts_status: "audit-exempt-no-accountants-report",
            accounts_type: if filleted then "filleted-accounts" else "full-accounts",
            title: "Unaudited Micro-Entity Accounts",
            accounts_file: accounts_file,
            accounts_kind: accounts_kind,
            elements: [{
                element: "composite",
                id: "report",
                elements: [
                    { element: "title-page", logo: "logo" },
                    { element: "company-info" },
                ] + (if filleted then [] else [{ element: "profit-and-loss" }]) + [
                    { element: "balance-sheet-unaudited-micro", signature: "signature" },
                    { element: notes },
                ],
            }],
        };
        // Show the statutory categories, not the underlying detailed expenses.
        local statement = [
            self.sum("turnover", "Turnover").in_year().suppress_if_zero(),
            self.sum("other-operating-income", "Other income").in_year().suppress_if_zero(),
            self.sum("raw-materials-consumables", "Cost of raw materials and consumables").in_year().suppress_if_zero(),
            self.sum("staff-costs", "Staff costs").in_year().suppress_if_zero(),
            self.line("depreciation", "Depreciation and other amounts written off assets").in_year().suppress_if_zero(),
            self.sum("other-charges", "Other charges").in_year().suppress_if_zero(),
            self.sum("profit-before-tax", "Profit or loss before tax").in_year(),
            self.line("tax", "Corporation tax").in_year().suppress_if_zero(),
            self.sum("profit", "Profit or loss for the period").in_year(),
        ];
        // Resolve overrides before sorting: a category may depend on a new line.
        local customIds = [row.id for row in computations];
        local rows = statement + [self.sum("operating-profit", "Operating profit").in_year()];
        local defaults = [row for row in rows if !std.member(customIds, row.id)];
        self.from_element_def(definition, c)
            .with_metadata(c.metadata)
            .include_computations(defaults + computations)
            .replace_worksheet("profit-and-loss", {
                id: "profit-and-loss",
                kind: "simple",
                description: "Profit and loss account",
                computations: [row.id for row in statement],
            })
            .include_tags({
                "operating-profit": "uk-core:OperatingProfitLoss",
                "profit-before-tax": "uk-core:ProfitLossOnOrdinaryActivitiesBeforeTax",
            })
            .include_sign_reverse({
                "raw-materials-consumables": true,
                tax: true,
                // The cash-flow add-back is already positive. It shares the
                // P&L depreciation concept and must carry the same iXBRL sign.
                "depreciation-adjustment": false,
            }),
}
