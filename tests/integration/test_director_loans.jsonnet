local test = import "jsonnetunit/test.libsonnet";
local lib = import "lib/frs102.libsonnet";
local metadata = import "test-examples/metadata.jsonnet";
local loans = {
    advances: { "2020-12-31": 300, "2019-12-31": 200 },
    repayments: { "2020-12-31": 500, "2019-12-31": 0 },
    outstanding: { "2020-12-31": 0, "2019-12-31": 200 },
    terms: "Unsecured, repayable on demand at 3% interest.",
};
local config(sheet, initial) =
    local c = { metadata:: initial, resource(name):: import "test-examples/detail/signature.jsonnet" };
    lib.from_element_def({
        element: "frs102",
        elements: [{
            element: "composite",
            elements: [{ element: sheet, signature: "signature" }],
        }],
    }, c);
local withLoans = metadata + { directors +: { loans: loans } };
local micro = "balance-sheet-unaudited-micro";
local pages = [micro, "balance-sheet-audited-micro", "balance-sheet"];
local body(r) = r.elements[0].elements[0].elements[0].root.content;
local note(r) =
    local items = body(r);
    local table = [i for i in std.range(0, std.length(items) - 1)
                   if std.objectHas(items[i], "worksheet") && items[i].worksheet == "balance-sheet"][0];
    items[table + 1].content;
local loanFacts(r) =
    local ws = [w for w in r.worksheets if w.id == "director-loan"][0];
    local rows = { [c.id]: c for c in r.computations };
    {
        [r.taxonomy.tags[id]]: [rows[id].period, rows[id].values]
        for id in ws.computations
    };
local original = config(micro, withLoans);
local customised = original.with_metadata(withLoans)
    .include_computations([lib.line("fees", "Fees").in_year() + { accounts: ["Income:Fees"] }])
    .replace_worksheet("profit-and-loss", { id: "profit-and-loss", computations: ["fees"] });
local plain = config(micro, metadata);
local sheet = plain.report.elements[0].elements[0];
local chapter = lib.components.composite({}).with_id("report").with_elements(["//ref report.elements.1"]);
local siblings = plain.with_elements([chapter, sheet]);
local namedChapter = chapter.with_elements(["balance-sheet-page"]);
local approvedSheet = sheet.with_id("balance-sheet-page") + { signature: "approved.png" };
local draftSheet = approvedSheet + { signature: "draft.png" };
local disclosureAndSignature(report) =
    local items = body(report);
    local approval = items[std.length(items) - 1].element.root.content;
    [note(report)[2].content.content, [item.attributes.src for item in approval if item.tag == "img"]];

test.suite({
    testLoanOnBalanceSheetReferencedById: {
        local base = plain.with_elements([namedChapter, approvedSheet]),
        actual: disclosureAndSignature(base.with_metadata(withLoans).report),
        expect: [loans.terms, ["approved.png"]],
    },
    testReplacedBalanceSheetReferencedById: {
        local initial = plain.with_elements([namedChapter, draftSheet]),
        local final = initial + { report +: { elements: [super.elements[0], approvedSheet] } },
        actual: disclosureAndSignature(final.with_metadata(withLoans).report),
        expect: [loans.terms, ["approved.png"]],
    },
    testAppendedBalanceSheetReferencedById: {
        local initial = plain.with_elements([namedChapter]).with_metadata(withLoans),
        local final = initial + { report +: { elements +: [approvedSheet] } },
        actual: disclosureAndSignature(final.report),
        expect: [loans.terms, ["approved.png"]],
    },
    testFirstMatchingElementIdWins: {
        local initial = plain.with_elements([namedChapter, approvedSheet, draftSheet]),
        actual: disclosureAndSignature(initial.with_metadata(withLoans).report),
        expect: [loans.terms, ["approved.png"]],
    },
    testReplacementWithReferencedId: {
        local initial = plain.with_elements([namedChapter, draftSheet]),
        local final = initial + {
            sheetName: approvedSheet.id,
            report +: { elements: [super.elements[0], approvedSheet.with_id("//ref sheetName")] },
        },
        actual: disclosureAndSignature(final.with_metadata(withLoans).report),
        expect: [loans.terms, ["approved.png"]],
    },
    testResolvedIdWinsBeforeLiteralDuplicate: {
        local first = approvedSheet.with_id("//ref sheetName"),
        local final = plain.with_elements([namedChapter, first, draftSheet]) + { sheetName: approvedSheet.id },
        actual: disclosureAndSignature(final.with_metadata(withLoans).report),
        expect: [loans.terms, ["approved.png"]],
    },
    testReferencedContainerKind: {
        local entry = namedChapter + { kind: "//ref container.kind" },
        local initial = plain.with_elements([entry, draftSheet]),
        local final = initial + {
            container: { kind: "composite" },
            report +: { elements: [super.elements[0], approvedSheet] },
        },
        actual: disclosureAndSignature(final.with_metadata(withLoans).report),
        expect: [loans.terms, ["approved.png"]],
    },
    testHtmlBindsElementIdsButNotMatchingText: {
        local html = {
            id: "report", kind: "html",
            root: { tag: "div", content: [
                "balance-sheet-page",
                { tag: "section", content: { element: "balance-sheet-page" } },
            ] },
        },
        local initial = plain.with_elements([html, draftSheet]),
        local final = initial + { report +: { elements: [super.elements[0], approvedSheet] } },
        local items = final.with_metadata(withLoans).report.elements[0].root.content,
        local embedded = items[1].content.element,
        actual: [items[0], disclosureAndSignature({ elements: [chapter.with_elements([embedded])] })],
        expect: ["balance-sheet-page", [loans.terms, ["approved.png"]]],
    },
    testNegativeIndexWithoutLoans: {
        local ref = "//ref report.elements.-1",
        local report = plain.with_elements([chapter.with_elements([ref]), sheet]).report,
        actual: report.elements[0].elements,
        expect: [ref],
    },
    testNegativeIndexIncludesAppendedPages: {
        local entry = chapter.with_elements(["//ref report.elements.-1"]),
        local initial = plain.with_elements([entry, draftSheet]),
        local final = initial + { report +: { elements +: [approvedSheet] } },
        actual: disclosureAndSignature(final.with_metadata(withLoans).report),
        expect: [loans.terms, ["approved.png"]],
    },
    testSiblingReferenceWithoutLoans: {
        actual: siblings.report.elements[0].elements,
        expect: ["//ref report.elements.1"],
    },
    testSiblingBalanceSheetUsesFinalLoanMetadata: {
        actual: body(siblings.with_metadata(withLoans).report),
        expect: body(original.report),
    },
    testSiblingReferenceUsesApprovedSignature: {
        local initial = plain.with_elements([chapter, draftSheet]),
        local final = initial + { report +: {
            elements: [super.elements[0], super.elements[1] + { signature: "approved.png" }],
        } },
        actual: disclosureAndSignature(final.with_metadata(withLoans).report),
        expect: [loans.terms, ["approved.png"]],
    },
    testSiblingReferenceToAppendedBalanceSheet: {
        local draft = plain.with_elements([chapter]),
        local appended = draft + { report +: { elements +: [sheet] } },
        actual: body(appended.with_metadata(withLoans).report),
        expect: body(original.report),
    },
    testNamedElementsArgument: {
        local final = plain.with_elements(e=[chapter, sheet]).with_metadata(withLoans),
        actual: body(final.report),
        expect: body(original.report),
    },
    testWholePageListsCanBeDeferred: {
        local refs = ["//ref pages", "//import test/pages.yaml"],
        local composite = lib.components.composite({}),
        actual: [
            [
                plain.with_elements(ref).report.elements,
                plain.with_elements([composite.with_elements(ref)]).report.elements[0].elements,
            ]
            for ref in refs
        ],
        expect: [[ref, ref] for ref in refs],
    },
    testReferencedPagesUseTheFinalLoanTerms: {
        local updated = withLoans + { directors +: { loans +: { terms: "Interest at 5%." } } },
        local referenced = original.with_elements("//ref pages") + { pages: original.report.elements },
        local final = referenced.with_metadata(updated).report,
        actual: note(final)[2].content.content,
        expect: "Interest at 5%.",
    },
    testAddLoansToReferencedPages: {
        local ref = plain.with_elements("//ref pages").with_metadata(withLoans)
                    + { pages: plain.report.elements },
        actual: body(ref.report),
        expect: body(original.report),
    },
    testRemoveLoansFromNestedReference: {
        local ref = original.with_elements([{
            kind: "composite", elements: "//ref saved.children",
        }]) + { saved: { children: original.report.elements[0].elements } },
        actual: body(ref.with_metadata(metadata).report),
        expect: body(config(micro, metadata).report),
    },
    testReferencedIndividualBalanceSheet: {
        local ref = plain.with_elements([{
            kind: "composite", elements: ["//ref saved.0"],
        }]) + { saved: plain.report.elements[0].elements },
        actual: body(ref.with_metadata(withLoans).report),
        expect: body(original.report),
    },
    testCorrectedBalancesSurviveFurtherUpdates: {
        local balance(id) = lib.computation(id, id).at_end() + {
            kind: "constant", values: { "2020-12-31": 100, "2019-12-31": 0 },
        },
        local md = withLoans + { directors +: { loans +: { outstanding: "receivable" } } },
        local initial = original.with_metadata(md).include_computations([
            balance("bank"), balance("receivable"),
        ]),
        local corrected = initial + {
            report +: {
                computations: [
                    if row.id == "bank" || row.id == "receivable"
                    then row + { values +: { "2020-12-31": 200 } }
                    else row
                    for row in super.computations
                ],
            },
        },
        local balances(updates) =
            local rows = corrected.include_computations(updates).report.computations;
            local byId = { [row.id]: row for row in rows };
            [byId[id].values["2020-12-31"] for id in ["bank", "receivable"]],
        actual: [balances([]), balances([balance("fee")])],
        expect: [[200, 200], [200, 200]],
    },
    testYamlReferencesPassThroughAlongsideLoans: {
        local report = original.with_elements([{
            kind: "composite",
            elements: ["//ref directors-report", original.report.elements[0], "//ref notes"],
        }]).with_metadata(withLoans).report,
        local pages = report.elements[0].elements,
        actual: [pages[0], note({ elements: [pages[1]] })[2].content.content, pages[2]],
        expect: ["//ref directors-report", loans.terms, "//ref notes"],
    },
    testExternalMetadataDoesNotIncludePreviousLoans: {
        local external = customised.with_metadata("//import test/metadata.yaml"),
        actual: {
            metadata: external.metadata,
            page: body(external.report),
            worksheets: [w for w in external.report.worksheets if w.id == "director-loan"],
            rows: [c for c in external.report.computations if std.startsWith(c.id, "director-loan-")],
        },
        expect: {
            metadata: "//import test/metadata.yaml",
            page: body(config(micro, metadata).report),
            worksheets: [],
            rows: [],
        },
    },
    testLoanCanUseALaterComputation: {
        local md = withLoans + { directors +: { loans +: { outstanding: "receivable" } } },
        local due = lib.sum("receivable", "Due from director").at_end() + { inputs: ["advance"] },
        local advance = lib.line("advance", "Advance").at_end() + { accounts: ["Assets:Loan"] },
        local final = config(micro, md).with_metadata(md)
            .include_computations([advance])
            .include_computations([due]).report,
        actual: [
            row.id for row in final.computations
            if std.member(["advance", "receivable", "director-loan-outstanding"], row.id)
        ],
        expect: ["advance", "receivable", "director-loan-outstanding"],
    },
    testAddLoansAfterCustomisingWorksheets: {
        local final = config(micro, metadata)
            .insert_worksheet("balance-sheet", { id: "extra", computations: ["turnover"] })
            .delete_worksheet("cash-flows")
            .with_metadata(withLoans).report,
        actual: [
            w.id for w in final.worksheets
            if std.member(["extra", "director-loan", "cash-flows"], w.id)
        ],
        expect: ["extra", "director-loan"],
    },
    testRemovingLoansLeavesNoStaleDisclosure: {
        local removed = customised.with_metadata(metadata).report,
        local plain = config(micro, metadata).report,
        actual: {
            page: body(removed),
            worksheets: [w for w in removed.worksheets if w.id == "director-loan"],
            rows: [c for c in removed.computations if std.startsWith(c.id, "director-loan-")],
        },
        expect: { page: body(plain), worksheets: [], rows: [] },
    },
    testReplacingTermsAndAmounts: {
        local updated = withLoans + { directors +: { loans +: {
            terms: "Repaid with interest at 4%.",
            advances: { "2020-12-31": 100, "2019-12-31": 200 },
            repayments: { "2020-12-31": 300, "2019-12-31": 0 },
        } } },
        local final = customised.with_metadata(updated).report,
        local rows = loanFacts(final),
        actual: [
            note(final)[2].content.content,
            rows["uk-direp:AdvancesCreditsMadeInPeriodDirectors"][1],
            rows["uk-direp:AdvancesCreditsRepaidInPeriodDirectors"][1],
        ],
        expect: [updated.directors.loans.terms, updated.directors.loans.advances, updated.directors.loans.repayments],
    },
    testRepaidLoanRemainsBelowBalanceSheet: {
        local disclosure(sheet) =
            local r = config(sheet, metadata).with_metadata(withLoans).report;
            local contents = note(r);
            local terms = contents[2].content;
            [contents[1].worksheet, r.taxonomy.tags[terms.fact], terms.context, terms.content],
        actual: std.map(disclosure, pages),
        expect: [
            [
                "director-loan",
                "uk-direp:GeneralDescriptionAdvancesCreditsToDirectorsIncludingTermsInterestRates",
                "report-period",
                loans.terms,
            ]
            for sheet in pages
        ],
    },
    testLoanFactsRetainComparativesAndZeroBalance: {
        actual: loanFacts(config(micro, metadata).with_metadata(withLoans).report),
        expect: {
            "uk-direp:AdvancesCreditsMadeInPeriodDirectors": ["in-year", loans.advances],
            "uk-direp:AdvancesCreditsRepaidInPeriodDirectors": ["in-year", loans.repayments],
            "uk-direp:AdvancesCreditsDirectors": ["at-end", loans.outstanding],
        },
    },
})
