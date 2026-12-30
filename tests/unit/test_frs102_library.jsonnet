// Phase 1: Unit test for lib/frs102.libsonnet
local test = import "jsonnetunit/test.libsonnet";
local frs102 = import "lib/frs102.libsonnet";

local employeeFacts(report) =
    local tx = report.taxonomy;
    {
        periods: [ctx.period for ctx in tx.contexts if std.objectHas(ctx, "period")],
        employees: [m.context for m in tx.metadata if std.startsWith(m.id, "average-employees-")],
        hidden: [id for id in tx["document-metadata"] if std.startsWith(id, "average-employees-")],
    };

test.suite({
    testFirstAccountsOmitComparatives: {
        local metadata = import "test-examples/metadata.jsonnet",
        local first = metadata + { accounting +: { periods: super.periods[:1] } },
        local config = frs102.components.frs102({ metadata: metadata }).with_metadata(first),
        actual: employeeFacts(config.report),
        expect: {
            periods: ["metadata.accounting.periods.0"],
            employees: ["report-period"],
            hidden: ["average-employees-this"],
        },
    },

    testComparativeAccountsKeepBothPeriods: {
        local metadata = import "test-examples/metadata.jsonnet",
        local config = frs102.components.frs102({}).with_metadata(metadata),
        actual: employeeFacts(config.report),
        expect: {
            periods: ["metadata.accounting.periods.0", "metadata.accounting.periods.1"],
            employees: ["report-period", "previous-period"],
            hidden: ["average-employees-this", "average-employees-previous"],
        },
    },

    testExternalMetadataKeepsComparativeContexts: {
        local first = { accounting: { periods: [{ end: "2020-12-31" }] } },
        local external = frs102.components.frs102({ metadata: first })
            .with_metadata("//import test/metadata.yaml"),
        actual: employeeFacts(external.report).periods,
        expect: ["metadata.accounting.periods.0", "metadata.accounting.periods.1"],
    },

    testFrs102LibraryLoads: {
        actual: std.type(frs102),
        expect: "object"
    },

    testInheritsFromBase: {
        actual: std.objectHasAll(frs102, 'config'),
        expect: true
    },

    testHasComponents: {
        actual: std.objectHasAll(frs102, 'components'),
        expect: true
    },

    testComponentsHasFrs102: {
        actual: std.objectHasAll(frs102.components, 'frs102'),
        expect: true
    },

    testFrs102ComponentIsFunction: {
        actual: std.type(frs102.components.frs102),
        expect: "function"
    },

    // Test FRS102 component basic functionality
    testFrs102ComponentBasic: {
        local mock_context = {
            line(id, desc): { id: id, description: desc, kind: "line" },
            sum(id, desc): { id: id, description: desc, kind: "sum" },
            group(id, desc): { id: id, description: desc, kind: "group" }
        },
        local result = frs102.components.frs102(mock_context),
        actual: std.type(result) == "object" &&
                std.objectHas(result, 'report'),
        expect: true
    },

    // Test that FRS102 component has required report fields
    testFrs102ReportStructure: {
        local mock_context = {
            line(id, desc): { id: id, description: desc, kind: "line" }
        },
        local result = frs102.components.frs102(mock_context),
        actual: std.objectHas(result.report, 'accounting-standards') &&
                std.objectHas(result.report, 'accounts-status') &&
                std.objectHas(result.report, 'accounts-type') &&
                std.objectHas(result.report, 'title'),
        expect: true
    },

    // Test that FRS102 component has computations
    testFrs102HasComputations: {
        local mock_context = {
            line(id, desc): { id: id, description: desc, kind: "line" }
        },
        local result = frs102.components.frs102(mock_context),
        actual: std.objectHas(result.report, 'computations') &&
                std.type(result.report.computations) == "array",
        expect: true
    },

    testVatControlAccountBoundaries: {
        local lib = frs102 + { accounts +: { line_inputs +: {
            "vat-control": ["VAT"],
            debtors: ["VAT:Input", "VAT fees", "Trade"],
        } } },
        local debtors(kind) = [
            row.accounts for row in lib.components.frs102({}).with_accounts_kind(kind).report.computations
            if row.id == "debtors"
        ][0],
        actual: [debtors("gnucash"), debtors("piecash"), debtors("csv")],
        expect: [["VAT fees", "Trade"], ["VAT fees", "Trade"], ["Trade"]],
    },

    // Test that FRS102 component has worksheets
    testFrs102HasWorksheets: {
        local mock_context = {
            line(id, desc): { id: id, description: desc, kind: "line" }
        },
        local result = frs102.components.frs102(mock_context),
        actual: std.objectHas(result.report, 'worksheets'),
        expect: true
    },

    // Test FRS102 component has builder methods
    testFrs102HasBuilderMethods: {
        local mock_context = {
            line(id, desc): { id: id, description: desc, kind: "line" }
        },
        local result = frs102.components.frs102(mock_context),
        actual: std.objectHasAll(result, 'with_accounting_standards') &&
                std.objectHasAll(result, 'with_accounts_status') &&
                std.objectHasAll(result, 'with_accounts_type'),
        expect: true
    },

    // Test builder methods are functions
    testBuilderMethodsAreFunctions: {
        local mock_context = {
            line(id, desc): { id: id, description: desc, kind: "line" }
        },
        local result = frs102.components.frs102(mock_context),
        actual: std.type(result.with_accounting_standards) == "function" &&
                std.type(result.with_accounts_status) == "function" &&
                std.type(result.with_accounts_type) == "function",
        expect: true
    }
})