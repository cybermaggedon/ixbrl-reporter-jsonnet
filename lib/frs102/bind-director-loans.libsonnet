// Bind the balance sheet to the final report, not to the metadata used when
// the pages were constructed. Leave unrelated resources for the YAML renderer.
function(config, pages)
local note = config.directorLoans.note;
local required = note != [] || config.hadDirectorLoans;

// Match the renderer's dotted //ref paths, including list indices.
local lookup(value, key) =
    if std.isObject(value) && std.objectHasAll(value, key) then value[key]
    else if std.isArray(value) then
        local index = std.parseInt(key);
        value[if index < 0 then std.length(value) + index else index]
    else null;
local dereference(value) =
    if std.isString(value) && std.startsWith(value, "//ref ") then
        std.foldl(lookup, std.split(value[6:], "."), config)
    else value;

// Like the renderer, look up a plain ID in the final top-level list, not
// the original pages argument or the current composite. First match wins.
local elements = dereference(config.report.elements);
local byId(id, i=0) =
    if !std.isArray(elements) || i == std.length(elements) then null
    else
        local page = dereference(elements[i]);
        if std.isObject(page) && std.objectHas(page, "id") && dereference(page.id) == id then page
        else byId(id, i + 1) tailstrict;

// A null result means this subtree can keep its original representation.
local bind(value, seen=[], layout=false) =
    local child(key, isLayout) =
        local result = bind(value[key], seen, isLayout);
        if result == null then null else value + { [key]: result };
    // Strings in HTML content are text, except in explicit element slots.
    if std.isString(value) && !std.startsWith(value, "//import ") &&
       (!layout || std.startsWith(value, "//ref ")) then
        assert !std.member(seen, value) : "Circular page reference: " + value;
        local target = if std.startsWith(value, "//ref ") then dereference(value) else byId(value);
        bind(target, seen + [value], layout)
    else if std.isArray(value) then
        local children = [bind(child, seen, layout) for child in value];
        if std.length([true for child in children if child != null]) == 0 then null
        else std.makeArray(std.length(value), function(i)
            if children[i] == null then value[i] else children[i])
    else if !std.isObject(value) then null
    else if layout then
        if std.objectHas(value, "element") then child("element", false)
        else if std.objectHas(value, "content") then child("content", true)
        else null
    else if std.objectHasAll(value, "directorLoanNote") then
        if required || value.directorLoanNote != [] then value + { directorLoanNote:: note }
        else null
    else if !std.objectHasAll(value, "kind") then null
    else
        local kind = dereference(value.kind);
        if std.member(["composite", "page"], kind) then child("elements", false)
        else if kind == "html" then child("root", true)
        else null;

local bound = bind(pages);
assert !required || bound != null :
    "Director loan disclosures require a local Jsonnet balance sheet. " +
    "Use a Jsonnet import or a local //ref instead of externally loaded pages.";
if bound == null then pages else bound
