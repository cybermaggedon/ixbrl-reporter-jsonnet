// Unaudited micro-entity accounts use the FRS 102 taxonomy and components.
local frs102 = import "frs102.libsonnet";

frs102 + {
    accounts +: {
        compound_inputs +: {
            "other-operating-income" +: ["interest-received"],
            "other-charges" +: ["interest-paid"],
            "profit-before-tax": super.profit,
            profit: ["profit-before-tax", "tax"],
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
        local defaults = [row for row in statement if !std.member(customIds, row.id)];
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
                "profit-before-tax": "uk-core:ProfitLossOnOrdinaryActivitiesBeforeTax",
            })
            .include_sign_reverse({ "raw-materials-consumables": true, tax: true }),
}
