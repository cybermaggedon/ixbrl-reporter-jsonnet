// Bind the balance sheet to the final report, not to the metadata used when
// the pages were constructed. Leave unrelated resources for the YAML renderer.
function(config, pages)
local note = config.directorLoans.note;
local required = note != [] || config.hadDirectorLoans;

// Reading config.report.elements here would re-enter this binding pass.
local source = config + { report +: { elements: pages } };

// Match the renderer's dotted //ref paths, including list indices.
local lookup(value, key) =
    if std.isObject(value) && std.objectHasAll(value, key) then value[key]
    else if std.isArray(value) then value[std.parseInt(key)]
    else null;

// A null result means this subtree can keep its original representation.
local bind(value, seen=[]) =
    if std.isString(value) && std.startsWith(value, "//ref ") then
        assert !std.member(seen, value) : "Circular page reference: " + value;
        local target = std.foldl(lookup, std.split(value[6:], "."), source);
        bind(target, seen + [value])
    else if std.isArray(value) then
        local children = [bind(child, seen) for child in value];
        if std.length([true for child in children if child != null]) == 0 then null
        else std.makeArray(std.length(value), function(i)
            if children[i] == null then value[i] else children[i])
    else if !std.isObject(value) then null
    else if std.objectHasAll(value, "directorLoanNote") then
        if required || value.directorLoanNote != [] then value + { directorLoanNote:: note }
        else null
    else if std.objectHasAll(value, "kind") && value.kind == "composite" then
        local children = bind(value.elements, seen);
        if children == null then null else value + { elements: children }
    else null;

local bound = bind(pages);
assert !required || bound != null :
    "Director loan disclosures require a local Jsonnet balance sheet. " +
    "Use a Jsonnet import or a local //ref instead of externally loaded pages.";
if bound == null then pages else bound
