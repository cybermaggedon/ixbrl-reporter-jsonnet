// Add interest receivable to the DPL, remove it from the trade and bring it
// into company profits once. Apply after the company's own mapping changes.
function(lib, config, bank, non_bank)
if bank == [] && non_bank == [] then config else
local adjustment = "adjustments-non-trading-loan-relationship-credits-per-accounts";
local credit = "profits-and-gains-from-non-trading-loan-relationships";
local net = "net-non-trading-interest";
local summary = "non-trading-interest-subtotal";
local computations = config.report.computations;
local pbt = "profit-before-tax";
local perAccounts = "profit-loss-per-accounts";
local trade = "ct-trading-profits-raw";
local subtotal = "ct-trading-subtotal";
local profits = "profits-before-other-deductions-and-reliefs";
local ttp = "total-profits-chargeable-to-corporation-tax";

// Normalise receipts to pennies. Do not round profit to pennies: other
// adjustments, notably R&D, can legitimately contain fractions of a penny.
local money(input) = {
    kind: "factor", factor: 0.01,
    input: {
        kind: "round", direction: "nearest",
        input: { kind: "factor", factor: 100, input: input },
    },
};
local wholePounds = {
    "ct-trading-profits": "ct-trading-profits-if-pos",
    [ttp]: ttp + "-raw",
};

// The renderer resolves references in place. If a path crosses another
// reference its result can depend on key order, so require a direct path.
local isRef(value) = std.isString(value) && std.startsWith(value, "//ref ");
local child(obj, key) =
    if std.isArray(obj) then
        local i = std.parseInt(key);
        obj[if i < 0 then std.length(obj) + i else i]
    else obj[key];
local step(obj, key) =
    local target = child(obj, key);
    assert !isRef(target) : "Chained //ref is ambiguous; reference the final value directly";
    target;
local resolve(config, value) =
    if isRef(value) then std.foldl(step, std.split(value[6:], "."), config)
    else value;

// Check the same account names that the renderer will use. Renderer-only
// imports and unresolved aliases cannot establish that two sources are disjoint.
local literal(config, value) =
    local result = resolve(config, value);
    assert std.isString(result) && !std.startsWith(result, "//import ") :
        "Non-trading interest requires locally resolvable account paths and accounts.kind";
    result;
local pathsFor(config, source) =
    local paths = resolve(config, source);
    assert std.isArray(paths) : "Non-trading interest requires a local list of account paths";
    [literal(config, path) for path in paths];
local accounts(config, rows, source) =
    local row = resolve(config, source);
    // An override can leave fields from the old kind on the row. Follow
    // only the inputs the renderer reads for the final computation kind.
    local kind = resolve(config, row.kind);
    if std.isString(row) then accounts(config, rows, rows[row])
    else if kind == "line" then pathsFor(config, row.accounts)
    else if kind == "sum" || kind == "group" then
        std.flatMap(function(input) accounts(config, rows, input), resolve(config, row.inputs))
    else if kind == "constant" then []
    else accounts(config, rows, row.input);

// CSV matches any prefix. GnuCash and Piecash only descend at ':' boundaries.
local overlap(a, b, csv) =
    local sep = if csv then "" else ":";
    std.startsWith(a + sep, b + sep) || std.startsWith(b + sep, a + sep);

// Normalise each source total too, so cancelling credits and reversals
// cannot leave a tiny negative balance in the credit-only sum.
local interest(id, label, paths) =
    if paths == [] then [] else [
        lib.computation(id, label).in_year().suppress_if_zero()
        + money({ kind: "line", period: "in-year", accounts: paths }),
    ];
local lines =
    interest("bank-interest-received", "Bank interest receivable", bank)
    + interest("non-bank-interest-received", "Non-bank interest receivable", non_bank);
local ids = [row.id for row in lines];

// These rows depend only on one another. Prepend them in dependency order
// without re-sorting or replacing the caller's other computations.
local extra = lines + [
    lib.sum(net, "Net non-trading interest").in_year() + { inputs: ids, minimum: 0 },
    // In 1.3.1 compare accepts a floating-point alternative but sum does
    // not enforce minimum. A deficit has no valid box 170 value: propagate
    // an undefined amount to the integer-pence conversion, which rejects it
    // before the renderer can emit a negative credit or reduce box 315.
    lib.computation(credit, "Non-trading interest income").in_year()
        .segment("business-type", "company") + money({
            kind: "compare", comparison: "greater-or-equal", value: 0,
            "if-false": "NaN",
            input: net,
        }),
    // The worksheet is a breakdown of the accounts, not the return. Only
    // the profits table should emit the tax-period tag for box 170.
    lib.sum(summary, "Non-trading interest income").in_year().suppress_if_zero()
        + { inputs: [credit] },
    lib.factor(adjustment, "Less: non-trading interest receivable")
        .with_factor(-1).in_year().suppress_if_zero()
        .segment("business-name", "metadata.business.company-name")
        .segment("business-type", "trade")
        .segment("loss-reform", "post-loss-reform")
        .segment("territory", "uk") + { input: credit },
];
local interestRows = [row.id for row in extra] + [subtotal];
assert [row.id for row in computations if std.member(interestRows, row.id)] == [] :
    "Non-trading loan relationship credits are already configured";
local additions = {
    [pbt]: ids,
    // A worksheet breaks box 235 down into its inputs. Use the untagged
    // subtotal there, leaving the credit fact to the return-period table.
    [profits]: [summary],
};

// The worksheet reconciles accounting profit to trading profit by deducting
// interest. Do not use that subtraction to calculate tax: cancellation can
// lose a whole pound at truncation. Replay just the original three sums in
// the same order, sharing the underlying sales, costs and adjustment rows.
local tradingInputs(rows) =
    local tradingPbt = { kind: "sum", inputs: [
        item for item in rows[pbt].inputs if !std.member(ids, item)
    ] };
    local tradingAccounts = { kind: "sum", inputs: [
        if item == pbt then tradingPbt else item for item in rows[perAccounts].inputs
    ] };
    [
        if item == perAccounts then tradingAccounts else item
        for item in rows[trade].inputs if item != adjustment
    ];
local base = { [row.id]: row for row in computations };
local tradingSubtotal(rows) = lib.sum(subtotal, "Trading result excluding interest").in_year()
    + { inputs: tradingInputs(rows) };
local comparisons = ["ct-trading-profits-if-pos", "ct-trading-profits-if-neg"];
// Redirect only the standard comparison inputs. An intervening computation
// could contain allowances or other adjustments not present in the worksheet.
assert [id for id in comparisons if base[id].input != trade] == [] :
    "Both trading comparisons must use ct-trading-profits-raw directly; " +
    "apply custom trading adjustments to ct-trading-profits-raw before enabling interest";
local extend(row) =
    if row.id == trade then [row + { inputs +: [adjustment] }, tradingSubtotal(base)]
    else if row.id in additions then [row + { inputs +: additions[row.id] }]
    else if std.member(comparisons, row.id) then [row + { input: subtotal }]
    else [row];

// Follow the split through the trade and company totals. Additional expenses,
// adjustments and reliefs are allowed, but must not re-use the interest.
local requiredInputs(years) = {
    [pbt]: ids,
    "profit-after-tax": [pbt],
    [perAccounts]: [pbt],
    [trade]: [perAccounts, adjustment],
    "ct-net-trading-profits": ["ct-trading-profits"],
    [profits]: ["ct-net-trading-profits", summary],
    "profits-before-charges-and-group-relief": [profits],
    [ttp + "-raw"]: ["profits-before-charges-and-group-relief"],
    "ct-profit-before-tax-total": ["ct-profit-before-tax-" + fy for fy in years],
    "ct-tax-total": ["ct-tax-" + fy for fy in years],
};
// Period.load takes the calendar date without converting the time zone.
// Compare both ISO calendar spellings as YYYYMMDD, including timestamps.
local calendarDate(value) =
    local day = if value[4:5] == "-" then std.strReplace(value[:10], "-", "") else value[:8];
    assert std.length(day) == 8 && [c for c in std.stringChars(day) if c < "0" || c > "9"] == [] :
        "Use ISO calendar dates (YYYY-MM-DD or YYYYMMDD) for interest periods";
    day;
local financialYear(value) =
    local day = calendarDate(value);
    std.parseInt(day[:4]) - (if day[4:] < "0401" then 1 else 0);
local financialYears(config, tax) =
    local period = if "period" in tax then resolve(config, tax.period) else null;
    if std.isObject(period) &&
       financialYear(resolve(config, period.start)) == financialYear(resolve(config, period.end))
    then ["fy1"] else ["fy1", "fy2"];

local once(items, id) = std.length(std.find(id, items)) == 1;
local linked(row, inputs) =
    std.member(["group", "sum"], row.kind) &&
    !("zero-if" in row) &&
    [id for id in inputs if !once(row.inputs, id)] == [];
local breakdown(row) =
    row.kind == "group" && !("hide-breakdown" in row && row["hide-breakdown"]) &&
    !("suppress-if-zero" in row && row["suppress-if-zero"]);
local sheetRows(sheet) = [if std.isString(item) then item else item.id for item in sheet.computations];
local displays(worksheets, name, requiredRows) =
    local matches = [s for s in worksheets if s.id == name];
    std.length(matches) == 1 && "kind" in matches[0] && matches[0].kind == "simple" &&
    [id for id in requiredRows if !once(sheetRows(matches[0]), id)] == [];

local addSummary(sheet, group) =
    local items = sheetRows(sheet);
    if std.member(items, summary) || (std.member(items, profits) && breakdown(group)) then sheet
    else
        local pos = std.find("ct-profit-before-tax-total", items);
        local split = if pos == [] then std.length(items) else pos[0];
        sheet + { computations: super.computations[:split] + [summary] + super.computations[split:] };

// Only the entry point owns box 170. Other top-level elements can be
// referenced by name from it; never inject a second credit into them.
local profitPage = import "profits.libsonnet";
local withCredit(context, entries, entry) =
    local read(value) = resolve(context, value);
    // Computation facts take their dates from period-config, not from the
    // table's context. Different paths can describe the same return dates.
    local dates(path) =
        local period = std.foldl(function(obj, key) read(child(obj, key)),
                                 std.split(path, "."), context);
        [calendarDate(read(period.start)), calendarDate(read(period.end))];
    local returnDates = dates("metadata.tax.period");
    local isReturnCredit(f) =
        read(f.kind) == "computation" && read(f.computation) == credit &&
        dates(read(f["period-config"])) == returnDates;
    // A reused section can already contain a return-period credit. Inspect
    // only pages reachable from this entry, not unused top-level definitions.
    local count(value, seen=[]) =
        local node = read(value);
        if std.isArray(node) then
            std.foldl(function(n, item) n + count(item, seen), node, 0)
        else if std.isString(node) then
            assert !std.startsWith(node, "//import ") :
                "Box 170 requires locally resolvable pages";
            assert !std.member(seen, node) : "Circular report reference: " + node;
            local named = [e for e in entries if std.isObject(e) && "id" in e && read(e.id) == node];
            if named == [] then 0 else count(named[0], seen + [node])
        else if !std.isObject(node) then 0
        else if "elements" in node then count(node.elements, seen)
        else if "facts" in node then
            local facts = read(node.facts);
            assert std.isArray(facts) : "Box 170 requires locally resolvable profit facts";
            std.length(std.filter(isReturnCredit, std.map(read, facts)))
        else 0;
    local children = read(entry.elements);
    assert std.isArray(children) : "Box 170 requires a locally resolvable page list";
    // Jsonnet overlays inherit the hidden marker. Keep any edited content,
    // including comparative credits or unrelated facts on the same page.
    local pages = [
        page for page in children
        if !(std.isObject(page) && std.objectHasAll(page, "interestFallback") &&
             page == profitPage.creditPage)
    ];
    local existing = count(pages);
    assert existing <= 1 : "Multiple non-trading interest facts for box 170";
    local direct = [
        i for i in std.range(0, std.length(pages) - 1)
        if std.isObject(pages[i]) && std.objectHasAll(pages[i], "withInterest")
    ];
    if existing == 1 then entry + { elements: pages }
    else if direct != [] then
        local i = direct[0];
        entry + { elements: pages[:i] + [pages[i].withInterest(read)] + pages[i+1:] }
    else
        // Leave nested sections intact and add only the missing return fact.
        entry + { elements: pages + [profitPage.creditPage] };
// Resolve only the entry point. Leave references to named sibling sections
// in place so the renderer can still find them by ID.
local attach(config, source) =
    local elements = resolve(config, source);
    assert std.isArray(elements) :
        "Box 170 requires a local report entry point; defer the composite's pages instead";
    local context = config + { report +: { elements: elements } };
    local entries = [resolve(context, e) for e in elements];
    local roots = [
        i for i in std.range(0, std.length(entries) - 1)
        if std.isObject(entries[i]) && "id" in entries[i] && resolve(context, entries[i].id) == "report"
    ];
    assert std.length(roots) == 1 || std.length(entries) == 1 :
        "Non-trading interest requires a single report entry point";
    local index = if roots == [] then 0 else roots[0];
    assert std.isObject(entries[index]) && "elements" in entries[index] :
        "Box 170 requires a local report entry point; defer the composite's pages instead";
    elements[:index] + [withCredit(context, entries, entries[index])] + elements[index+1:];

// The initial layout and every later with_elements() call use the same
// attachment step, with references resolved against the final configuration.
local creditLayout = {
    local final = self,
    report +: { elements: attach(final, super.elements) },
};

config
.include_tags({
    "bank-interest-received": "dpl:BankInterestSimilarIncomeReceivable",
    "non-bank-interest-received": "dpl:Non-bankInterestSimilarIncomeReceivable",
}) + {
    with_elements(e):: super.with_elements(e) + creditLayout,
    local final = self,
    local backend = if "accounts" in self then resolve(self, self.accounts) else {},
    local csv =
        assert std.isObject(backend) : "Non-trading interest requires a local accounts.kind";
        "kind" in backend && literal(self, backend.kind) == "csv",
    local metadata = if "metadata" in self then resolve(self, self.metadata) else {},
    local tax = if std.isObject(metadata) && "tax" in metadata then resolve(self, metadata.tax) else {},
    local years = financialYears(self, tax),
    report +: {
        local required = requiredInputs(years),
        // A legacy single-FY report may retain a zero-length FY2. Its
        // apportioned totals are not new accounts contributing to profit.
        local allocations = requiredInputs(["fy1", "fy2"]),
        local rows = { [row.id]: row for row in self.computations },
        local broken = [id for id in std.objectFields(required)
                        if !(id in rows) || !linked(rows[id], required[id])],
        local other = [
            input for id in std.objectFields(required) for input in rows[id].inputs
            if !std.member(allocations[id], input)
        ],
        local sources = pathsFor(final, bank) + pathsFor(final, non_bank),
        local paths = sources + std.flatMap(function(input) accounts(final, rows, input), other),
        // These checks see the final definitions, even after further updates.
        assert broken == [] :
            "Non-trading interest: check inputs to profit computations: " + std.join(", ", broken),
        assert rows[subtotal] == tradingSubtotal(rows) :
            "Trading inputs changed after enabling non-trading interest; apply the adjustments first",
        assert [id for id in comparisons if rows[id].kind != "compare" || rows[id].input != subtotal] == [] &&
               rows["ct-trading-profits-if-pos"].comparison == "greater" &&
               rows["ct-trading-profits-if-neg"].comparison == "less" :
            "Trading profits and losses must use the interest-free subtotal",
        assert [id for id in std.objectFields(wholePounds)
                if rows[id].kind != "round" || rows[id].direction != "down" ||
                   rows[id].input != wholePounds[id]] == [] :
            "Truncate trading and chargeable profits to whole pounds",
        assert [fy for fy in years
                if rows["ct-profit-before-tax-" + fy + "-raw"].input != ttp ||
                   rows["ct-profit-before-tax-" + fy].input != "ct-profit-before-tax-" + fy + "-raw" ||
                   rows["ct-tax-" + fy].input != "ct-profit-before-tax-" + fy] == [] :
            "Apportion total chargeable profits including non-trading interest",
        assert [row.id for row in extra if rows[row.id] + { description: row.description } != row] == [] :
            "Do not override the non-trading interest lines, credit or adjustment",
        assert (std.length([s for s in self.worksheets if s.id == "tax-calculation"]) == 0 ||
                displays(self.worksheets, "tax-calculation", [trade, summary]) ||
                (breakdown(rows[profits]) && displays(self.worksheets, "tax-calculation", [trade, profits]))) &&
               breakdown(rows[trade]) :
            "The tax-calculation worksheet must show the trading profit breakdown and interest subtotal",
        assert displays(self.worksheets, "detailed-profit-and-loss", [pbt]) && breakdown(rows[pbt]) :
            "The detailed-profit-and-loss worksheet must show the profit-before-tax breakdown",
        assert [a for a in sources
                if std.length([b for b in paths if overlap(a, b, csv)]) != 1] == [] :
            "Exclude overlapping interest accounts from turnover and other profit lines",

        worksheets: [
            if sheet.id == "tax-calculation" then addSummary(sheet, rows[profits]) else sheet
            for sheet in super.worksheets
        ],
        computations: extra + std.flatMap(extend, computations),
    },
} + creditLayout
