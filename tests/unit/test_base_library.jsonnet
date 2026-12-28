// Phase 1 Example: Unit test for lib/base.libsonnet
local test = import "jsonnetunit/test.libsonnet";
local base = import "lib/base.libsonnet";

test.suite({
    testUpdatesUseFinalMetadata: {
        local report = base.config() + {
            local cfg = self,
            report +: { computations: [{ id: "charge", value: cfg.metadata.charge }] },
        },
        local result = report.with_metadata({ charge: 100 })
            .include_computations([{ id: "total", input: "charge" }])
            .with_metadata({ charge: 200 }),
        actual: result.report.computations,
        expect: [{ id: "charge", value: 200 }, { id: "total", input: "charge" }],
    },

    testDependencyCanBeAddedLater: {
        local config = base.config() + { report +: { computations: [] } },
        local total = { id: "total", input: "amount" },
        local amount = { id: "amount", value: 100 },
        local result = config.include_computations([total]).include_computations([amount]),
        actual: result.report.computations,
        expect: [amount, total],
    },

    testLaterUpdatesPreservePositionalEdits: {
        local config = base.config() + { report +: { computations: [
            { id: "assets", input: "loan" },
            { id: "loan", value: 100 },
        ] } },
        local first = config.include_computations([]),
        local index = std.find("loan", [row.id for row in first.report.computations])[0],
        local corrected = first + { report +: {
            computations: std.makeArray(std.length(super.computations), function(i)
                super.computations[i] + (if i == index then { value: 200 } else {})),
        } },
        local loan(updates) =
            [r.value for r in corrected.include_computations(updates).report.computations if r.id == "loan"][0],
        actual: [loan([]), loan([{ id: "fee", value: 12 }])],
        expect: [200, 200],
    },

    testOnlyBlockedRowsWaitForALaterUpdate: {
        local config = base.config() + { report +: { computations: [
            { id: "assets", input: "loan" },
            { id: "blocked", input: "later" },
            { id: "loan", value: 100 },
        ] } },
        local first = config.include_computations([]),
        local corrected = first + { report +: {
            computations: [super.computations[0] + { value: 200 }] + super.computations[1:],
        } },
        local final = corrected.include_computations([{ id: "later" }]),
        actual: [row.value for row in final.report.computations if row.id == "loan"],
        expect: [200],
    },

    testEditsBetweenUpdatesStayInTheDependencyGraph: {
        local start = base.config() + { report +: { computations: [{ id: "old" }] } },
        local first = start.include_computations([{ id: "total", input: "missing" }]),
        local corrected = first + {
            report +: {
                computations: [row + { input: "corrected" } for row in super.computations if row.id == "total"],
            },
        },
        local final = corrected.include_computations([{ id: "corrected" }]),
        actual: final.report.computations,
        expect: [{ id: "corrected" }, { id: "total", input: "corrected" }],
    },

    testChainedUpdatesUseTheFinalDefinition: {
        local config = base.config() + { report +: { computations: [{ id: "original" }] } },
        local result = config
            .include_computations([{ id: "result", input: "superseded" }])
            .include_computations([{ id: "result", input: "original" }]),
        actual: result.report.computations,
        expect: [{ id: "original" }, { id: "result", input: "original" }],
    },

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