
local base = import "base.libsonnet";

// Only a layout made entirely of worksheets can infer its period. In
// particular, a return page nested in a composite still needs explicit dates.
local worksheetsOnly(elements) =
    local worksheet(e) =
        std.isObject(e) && "kind" in e && (
            e.kind == "worksheet" ||
            ((e.kind == "page" || e.kind == "composite") && worksheetsOnly(e.elements))
        );
    std.isArray(elements) && std.length(elements) > 0 &&
    [e for e in elements if !worksheet(e)] == [];

local automatic(tax) =
    "fy1" in tax && "rate" in tax.fy1 && tax.fy1.rate == "auto";

local validReturn(m) =
    assert std.isObject(m) && "tax" in m && std.isObject(m.tax) :
        "Supply tax metadata in Jsonnet for a corporation tax return";
    local tax = m.tax;
    // The automatic preparer checks dates and adds a missing return column.
    if automatic(tax) then true else
        local periods = m.accounting.periods;
        local period = if !("period" in tax) then null
                       else if tax.period == "//ref metadata.accounting.periods.0" then periods[0]
                       else tax.period;
        assert std.isObject(period) && "start" in period && "end" in period :
            "Set metadata.tax.period explicitly for a corporation tax return";
        local day(s) = std.parseInt(std.strReplace(s, "-", ""));
        local end = day(period.end);
        // Box 145 comes from the latest DPL period, not the return fact table.
        assert std.length(periods) > 0 && day(periods[0].start) == day(period.start) &&
            day(periods[0].end) == end :
            "The first worksheet period must match metadata.tax.period for a manual return";
        assert [p for p in periods[1:] if day(p.end) >= end] == [] :
            "Comparative worksheets must end before the tax return";
        true;

base + {

    components:: {

	corptax(c)::
	    $.config() +
	    {

		// Check the final metadata and layout, not the arguments to a
		// builder call that may have been superseded by a later override.
		assert !("metadata" in self) || !("elements" in self.report) ||
		    worksheetsOnly(self.report.elements) || validReturn(self.metadata),

		report +: {
		    local comps = import "uk-corptax/ct-computations.jsonnet",
		    local ws = import "uk-corptax/ct-worksheets.jsonnet",
		    "computations": comps(
			$,
			if std.objectHas(c, "metadata") then c.metadata else {}
		    ),
		    "worksheets": ws
		},

		with_non_trading_interest(bank=[], non_bank=[])::
		    (import "uk-corptax/non-trading-interest.libsonnet")($, self, bank, non_bank),

		with_accounting_standards(val):: self + {
		    report +: { "accounting-standards": val }
		},

		with_metadata(m):: self + {
		    local tax = if std.isObject(m) && "tax" in m then m.tax else null,
		    metadata: if std.isObject(tax) && !("period" in tax) && !automatic(tax) &&
		        "elements" in self.report && worksheetsOnly(self.report.elements)
		        then m + { tax +: { period: "//ref metadata.accounting.periods.0" } }
		        else m,
		},

		with_accounts_status(val):: self + {
		    report +: { "accounts-status": val }
		},

		with_accounts_type(val):: self + {
		    report +: { "accounts-type": val }
		},

		with_currency_trading(account="Trading:CURRENCY")::
		    (import "gnucash-trading.libsonnet")($, self, account, dpl=true),

		with_title(val):: self + {
		    report +: { "title": val }
		}

	    } +
	    $.taxonomy("ct-dpl"),

	composite(c)::
	    local obj = import "generic/composite.libsonnet";
	    obj.element(c),

	page(c)::
	    local obj = import "generic/page.libsonnet";
	    obj.element(c),

	facttable(c)::
	    local obj = import "generic/facttable.libsonnet";
	    obj.element(c),

	worksheet(c)::
	    local obj = import "generic/worksheet.libsonnet";
	    obj.element(c),

	"front-page"(c)::
	    local obj = import "uk-corptax/front-page.libsonnet";
	    obj.element(c),

	"capital-allowances"(c)::
	    local obj = import "uk-corptax/capital-allowances.libsonnet";
	    obj.element(c),

	"profits"(c)::
	    local obj = import "uk-corptax/profits.libsonnet";
	    obj.element(c),

	"losses"(c)::
	    local obj = import "uk-corptax/losses.libsonnet";
	    obj.element(c),

	"tax-chargeable"(c)::
	    local obj = import "uk-corptax/tax-chargeable.libsonnet";
	    obj.element(c),

	"research-dev-enhanced-expenditure"(c)::
	    local obj =
	        import "uk-corptax/research-dev-enhanced-expenditure.libsonnet";
	    obj.element(c),

	"research-dev"(c)::
	    local obj = import "uk-corptax/research-dev.libsonnet";
	    obj.element(c),

	"tax-calculation"(c)::
	    local obj = import "uk-corptax/tax-calculation.libsonnet";
	    obj.element(c),

	"detailed-profit-and-loss"(c)::
	    local obj = import "uk-corptax/detailed-profit-and-loss.libsonnet";
	    obj.element(c),

    },

    taxonomy(t):: {
	report +: {
	    taxonomy: {
		"ct-dpl": import "taxonomy/ct-dpl.jsonnet"
	    }[t]
	}
    },

}

