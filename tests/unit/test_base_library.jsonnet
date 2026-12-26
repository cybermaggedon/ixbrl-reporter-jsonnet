// Phase 1 Example: Unit test for lib/base.libsonnet
local test = import "jsonnetunit/test.libsonnet";
local base = import "lib/base.libsonnet";

test.suite({
    testBaseLibraryLoads: {
        actual: std.type(base),
        expect: "object"
    },

    testHasConfigFunction: {
        actual: std.objectHasAll(base, 'config'),
        expect: true
    },

    testConfigIsFunction: {
        actual: std.type(base.config),
        expect: "function"
    },

    // Test config function returns object
    testConfigReturnsObject: {
        local result = base.config(),
        actual: std.type(result),
        expect: "object"
    },

    // Test config has required methods
    testConfigHasMethods: {
        local config = base.config(),
        actual: std.objectHasAll(config, 'with_accounts_file') &&
                std.objectHasAll(config, 'with_accounts_kind'),
        expect: true
    },

    // Test methods are functions
    testMethodsAreFunctions: {
        local config = base.config(),
        actual: std.type(config.with_accounts_file) == "function" &&
                std.type(config.with_accounts_kind) == "function",
        expect: true
    },

    testDeleteWorksheetReturnsRemainingWorksheets: {
        local config = base.config() + {
            report +: { worksheets: [{ id: "summary" }, { id: "detail" }] },
        },
        actual: config.delete_worksheet("detail").report.worksheets,
        expect: [{ id: "summary" }],
    },

    testWorksheetEditsUseFinalMetadata: {
        local config = base.config() + {
            local cfg = self,
            report +: { worksheets: [{ id: "summary" }, { id: cfg.metadata.period }] },
        },
        local edited = config.with_metadata({ period: "prior" })
            .insert_worksheet("summary", { id: "breakdown" })
            .replace_worksheet("summary", { id: "revised" })
            .delete_worksheet("prior")
            .with_metadata({ period: "current" }),
        actual: [sheet.id for sheet in edited.report.worksheets],
        expect: ["revised", "breakdown", "current"],
    }
})