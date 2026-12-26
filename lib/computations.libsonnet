
{

    input:: function(comp)
	if std.isString(comp)
	then
	    [ comp ]
	else
	    $.inputs(comp),

    inputs:: function(comp)
	if std.objectHas(comp, "inputs")
	then
	    std.flattenArrays([ $.input(v) for v in comp.inputs ])
	else
	    if std.objectHas(comp, "input")
	    then
		std.flattenArrays([ $.input(comp.input) ])
	    else
		[],

    comp_deps:: function(comps)
        [
	    { id: comp.id, inputs: $.inputs(comp) }
	    for comp in comps
	],

    is_met:: function(inputs, base)
       local known(id) = if std.isArray(base) then std.member(base, id) else std.objectHas(base, id);
       std.length([id for id in inputs if !known(id)]) == 0,

    met:: function(comps, base)
       [
           v for v in comps
	   if self.is_met(v.inputs, base)
       ],

    not_met:: function(comps, base)
       [
           v for v in comps
	   if !self.is_met(v.inputs, base)
       ],

    divide::function(comps, base, strict=true)

       // Index once per dependency level, not once per row in each pass.
       local available = { [id]: true for id in base };
       local m = $.met(comps, available);
       local nm = $.not_met(comps, available);

       local new_base = base + [v.id for v in m];

       // Keep the normal dependency order for every reachable row. If a
       // later batch can still supply inputs, retain the blocked tail as-is.
       if m == [] then
           assert !strict || comps == [] : "Dependency error A";
           comps
       else if nm == []
       then
           m
       else
           m + self.divide(nm, new_base, strict),

    dep_order_ids:: function(comps, strict=true)
       local dep_map = $.comp_deps(comps);
       local ord_map = self.divide(dep_map, [], strict);
       [v.id for v in ord_map],

    by_id:: function(comps)
        { [v.id]: v for v in comps },

    order_by_id:: function(map, comps=[map[id] for id in std.objectFields(map)], strict=true)
        [map[id] for id in self.dep_order_ids(comps, strict)],

    order:: function(comps)
        self.order_by_id(self.by_id(comps), comps),

    update:: function(base, updates, strict=true)
        self.order_by_id(self.by_id(base) + self.by_id(updates), strict=strict),

}

