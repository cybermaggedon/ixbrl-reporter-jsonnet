// The renderer resolves the slot from the final report. Do not capture the
// page's construction context: it may predate a metadata or signature change.
local field(obj, name) =
    if std.isObject(obj) && std.objectHasAll(obj, name) then obj[name] else null;

{
    // An empty array loads neither a worksheet nor a numbered heading. The
    // renderer loads the contents of an ifdef before testing its condition.
    slot:: {
        ifdef: "report.director-loan-note.0",
        content: { tag: "div", content: "//ref report.director-loan-note" },
    },

    disclosure(c)::
        local metadata = field(c, "metadata");
        local loans = field(field(metadata, "directors"), "loans");
        if loans == null then { computations: [], worksheets: [], content: [] } else
        assert std.isString(loans.terms) && loans.terms != "" : "Provide the terms of the director loans";

        // A separate row ID preserves the source computation's own tag and sign.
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
            content: [
                { element: { kind: "noteheading", title: "Advances to directors", level: 1 } },
                { worksheet: "director-loan" },
                { tag: "p", content: {
                    fact: "director-loan-terms",
                    context: "report-period",
                    content: loans.terms,
                } },
            ],
        },
}
