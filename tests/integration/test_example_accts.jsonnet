local test = import "jsonnetunit/test.libsonnet";
local config = import "example-accts/example-accts.jsonnet";
local full = import "example-accts/example-accts-full.jsonnet";

local pages(copy) = copy.report.elements[0].elements;
local incomeStatement(page) =
    std.any([std.get(item, "worksheet") == "profit-and-loss" for item in page.elements]);
local accountsType(copy) =
    copy.report.taxonomy.segment["accounts-type"].map[copy.report["accounts-type"]];

test.suite({
    testFilingCopies: {
        actual: [
            [accountsType(copy), std.length(std.filter(incomeStatement, pages(copy)))]
            for copy in [full, config]
        ],
        expect: [["uk-bus:FullAccounts", 1], ["uk-bus:FilletedAccounts", 0]],
    },

    testOnlyIncomeStatementIsOmitted: {
        actual: [page for page in pages(full) if !incomeStatement(page)] == pages(config),
        expect: true,
    },

    testPrivateCopyKeepsCompanyMetadata: {
        actual: full.metadata,
        expect: import "example-accts/metadata.jsonnet",
    },

    testCustomTurnoverCanDependOnANewLine: {
        local lib = import "lib/frs105.libsonnet",
        local company = { metadata: full.metadata },
        local accounts = lib.unaudited_accounts(
            company, false, full.accounts.file, full.accounts.kind,
            computations=[
                lib.sum("turnover", "Fees").in_year() + { inputs: ["fees"] },
                lib.line("fees", "Consulting fees").in_year() + { accounts: ["Income:Fees"] },
            ],
        ),
        local rows = accounts.report.computations,
        actual: [row.description for row in rows if row.id == "turnover" || row.id == "fees"],
        expect: ["Consulting fees", "Fees"],
    },

    // Test that the configuration generates successfully
    testConfigIsObject: {
        actual: std.type(config),
        expect: "object"
    },

    // Test that required top-level fields exist
    testHasMetadata: {
        actual: std.objectHas(config, 'metadata'),
        expect: true
    },

    testHasReport: {
        actual: std.objectHas(config, 'report'),
        expect: true
    },

    testHasAccounts: {
        actual: std.objectHas(config, 'accounts'),
        expect: true
    },

    // Test metadata structure
    testCompanyName: {
        actual: config.metadata.business["company-name"],
        expect: "Example Biz Ltd."
    },

    testCompanyNumber: {
        actual: config.metadata.business["company-number"],
        expect: "12345678"
    },

    // Test accounting dates are logical
    testAccountingDatesValid: {
        local balance_date = config.metadata.accounting["balance-sheet-date"],
        local auth_date = config.metadata.accounting["authorised-date"],
        actual: balance_date <= auth_date,
        expect: true
    },

    // Test that we have accounting periods
    testHasAccountingPeriods: {
        actual: std.length(config.metadata.accounting.periods) > 0,
        expect: true
    },

    // Test that the report has computations
    testReportHasComputations: {
        actual: std.objectHas(config.report, 'computations'),
        expect: true
    },

    testComputationsNotEmpty: {
        actual: std.length(config.report.computations) > 0,
        expect: true
    },

    // Test accounts configuration
    testAccountsFile: {
        actual: config.accounts.file,
        expect: "example2.gnucash"
    },

    testAccountsKind: {
        actual: config.accounts.kind,
        expect: "piecash"
    }
})