// Replace the gross VAT inputs in the standard balance sheet and cash flows.
function(lib, rows, config)
local control = lib.line("vat-control", "Net VAT control balance").at_end();
local paths = control.accounts;
// The CSV backend matches raw prefixes; GnuCash descends at ':' boundaries.
local backend = if "accounts" in config && "kind" in config.accounts then config.accounts.kind else "";
local sep = if backend == "csv" then "" else ":";
local under(path, parent) = std.startsWith(path + sep, parent + sep);
local covered(path, roots) = std.length([p for p in roots if under(path, p)]) > 0;
assert std.isArray(paths) && [p for p in paths if !std.isString(p) || p == "" || std.startsWith(p, "//")] == []
       && !std.startsWith(backend, "//") : "Use explicit account paths and backend for VAT control";
assert [p for p in paths if std.length([q for q in paths if under(p, q)]) != 1] == [] :
    "Do not map overlapping VAT control accounts";
local other(id, exclude=paths) =
    local accounts = lib.line_inputs(id);
    assert std.isArray(accounts) && [p for p in accounts if std.startsWith(p, "//")] == [] :
        "Use explicit account paths for " + id + " with VAT control";
    local keep = [p for p in accounts if !covered(p, exclude)];
    assert [p for p in exclude if covered(p, keep)] == [] :
        "Remove the parent of a VAT control or refund account from " + id;
    keep;
local refunds = other("vat-refund-due");
// A settled control can leave floating-point dust. The renderer tests
// suppressed rows for exact zero; don't create a debtor or creditor for it.
local epsilon = 1e-6;
local debit = lib.compare("vat-receivable", "VAT receivable").at_end().greater()
              + { input: control.id, value: epsilon };
local credit = lib.compare("vat-payable", "VAT payable").at_end().less()
               + { input: control.id, value: -epsilon };
local balance(row, accounts, side) = lib.sum(row.id, row.description).at_end() + {
    inputs: [side.id] + (if accounts == [] then [] else [{ kind: "line", accounts: accounts, period: "at-end" }]),
};

// A change of sign can affect both working-capital rows in the same year.
// Value the other accounts at each date too, as they may be foreign currency.
local movement(row, side, mapped) =
    // A separate refund account might already sit under a mapped debtor.
    local all = std.set(mapped);
    local accounts = [p for p in all if [q for q in all if p != q && under(p, q)] == []];
    lib.sum(row.id, row.description).in_year() + {
        inputs: [
            { kind: "line", accounts: accounts, period: "at-start" },
            { kind: "line", accounts: accounts, period: "at-end", "reverse-sign": true },
            side + { id:: null, period: "at-start",
                     input: { kind: "line", accounts: paths, period: "at-start" } },
            { kind: "factor", factor: -1, input: side.id },
        ],
    };
[control, debit, credit] + [
    if row.id == "debtors" || row.id == "trade-creditors" then row + { accounts: other(row.id) }
    else if row.id == "vat-refund-due" then balance(row, refunds, debit)
    else if row.id == "other-creditors" then balance(row, other(row.id), credit)
    // Separate refunds belong to receivables, never to both movements.
    else if row.id == "trade-and-other-receivables" then movement(row, debit, other(row.id) + refunds)
    else if row.id == "trade-payables" then movement(row, credit, other(row.id, paths + refunds))
    else row
    for row in rows
]
