// Aggregate advances to directors. This note discloses existing balances;
// it does not add them to debtors or change the balance sheet totals.
function(c)
// An external "//import ..." is resolved by the renderer, not by Jsonnet.
local field(obj, name) =
    if std.isObject(obj) && std.objectHasAll(obj, name) then obj[name] else null;
local metadata = field(c, "metadata");
local loans = field(field(metadata, "directors"), "loans");
if loans == null then { computations: [], worksheets: [], note: [] } else
assert std.isString(loans.terms) && loans.terms != "" : "Provide the terms of the director loans";

// Use a separate row ID so a ledger computation keeps its own tag and sign.
local amount(id, description, period, source) =
    { id: id, description: description, period: period } +
    if std.isString(source) then { kind: "sum", inputs: [source] } else {
        kind: "constant",
        values: { [p.end]: source[p.end] for p in metadata.accounting.periods },
    };
local rows = [
    amount("director-loan-advances", "Advances and credits made", "in-year", loans.advances),
    amount("director-loan-repayments", "Amounts repaid", "in-year", loans.repayments),
    amount("director-loan-outstanding", "Due from director at period end", "at-end", loans.outstanding),
];
{
    computations: rows,
    worksheets: [{
        id: "director-loan",
        kind: "simple",
        computations: [row.id for row in rows],
    }],
    // A loan repaid during the year still requires disclosure.
    note: [{
        tag: "div",
        content: [
            { element: { kind: "noteheading", title: "Advances to directors", level: 1 } },
            { worksheet: "director-loan" },
            {
                tag: "p",
                content: {
                    fact: "director-loan-terms",
                    context: "report-period",
                    content: loans.terms,
                },
            },
        ],
    }],
}
