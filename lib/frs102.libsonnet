
local base = import "base.libsonnet";

// A filleted copy is public. Keep the registered office, not the
// correspondence details or any tax data shared with another report.
local filletedMetadata(m) =
    local contact = if std.objectHasAll(m.business, "contact") then m.business.contact else {};
    m + {
        tax:: null,
        business +: {
            "vat-registration":: null,
            website:: null,
            contact: {
                [key]: contact[key]
                for key in ["address", "location", "postcode", "country"]
                if std.objectHas(contact, key)
            },
        },
    };

// Report-only templates can load their metadata separately at render time.
// Do not ask the renderer to emit private facts even if it has the values.
local filletedTaxonomy(tx) =
    local private = [
        "vat-registration", "contact-name", "contact-county", "contact-email",
        "contact-phone-country", "contact-phone-area", "contact-phone-number",
        "website-url", "website-description",
    ];
    tx + {
        "document-metadata": [id for id in tx["document-metadata"] if !std.member(private, id)],
        metadata: [fact for fact in tx.metadata if !std.member(private, fact.id)],
        contexts: [ctx for ctx in tx.contexts if ctx.id != "phone" && ctx.id != "website"],
    };

base + {

    components:: {

	frs102(c)::
	    $.config() +
	    {
		// Build the note once from the final metadata. Balance-sheet pages
		// refer to it by name, even if they were built before with_metadata().
		local loans = (import "frs102/director-loans.libsonnet").disclosure(
		    if std.objectHasAll(self, "metadata") then self else c
		),

		report +: {
		    "accounting-standards": "none",
		    "accounts-status": "none",
		    "accounts-type": "none",
		    "title": "none",
		    local comps = import "frs102/frc102-computations.jsonnet",
		    local ws = import "frs102/frc102-worksheets.jsonnet",
		    "computations": comps($) + loans.computations,
		    "worksheets": ws + loans.worksheets,
		    "director-loan-note": loans.content,
		},

		with_metadata(m):: self + {
		    metadata: if std.isObject(m) && self.report["accounts-type"] == "filleted-accounts"
			then filletedMetadata(m) else m,
		},

		with_accounting_standards(val):: self + {
		    report +: { "accounting-standards": val }
		},

		with_accounts_status(val):: self + {
		    report +: { "accounts-status": val }
		},

		with_accounts_type(val):: self + {
		    report +: { "accounts-type": val }
		},

		with_currency_trading(account="Trading:CURRENCY")::
		    (import "gnucash-trading.libsonnet")($, self, account, dpl=false),

		with_title(val):: self + {
		    report +: { "title": val }
		}

	    } +
	    $.taxonomy("frs102") + {
		// Use the final metadata, including any supplied by with_metadata.
		// Report-only templates do not yet know their reporting periods.
		local source = if std.objectHasAll(self, "metadata") then self else c,
		local meta = if std.objectHasAll(source, "metadata") then source.metadata else {},
		local periods = if std.isObject(meta) && std.objectHasAll(meta, "accounting") &&
		    std.isObject(meta.accounting) &&
		    std.objectHasAll(meta.accounting, "periods") then meta.accounting.periods else [],
		report +: {
		    taxonomy +: if std.length(periods) == 1 then {
			local prior = [m.id for m in super.metadata if m.context == "previous-period"],
			contexts: [ctx for ctx in super.contexts if ctx.id != "previous-period"],
			metadata: [m for m in super.metadata if m.context != "previous-period"],
			"document-metadata": [
			    id for id in super["document-metadata"] if !std.member(prior, id)
			],
		    } else {},
		},
	    },

	"title-page"(c)::
	    local obj = import "frs102/title-page.libsonnet";
	    obj.element(c),

	"company-info"(c)::
	    local obj = import "frs102/company-info.libsonnet";
	    obj.element(c),

	"micro-entity-report"(c)::
	    local obj = import "frs102/micro-entity-report.libsonnet";
	    obj.element(c),

	consent(c)::
	    local obj = import "frs102/consent.libsonnet";
	    obj.element(c),

	"balance-sheet-unaudited-micro"(c)::
	    local obj = import "frs102/balance-sheet-unaudited-micro.libsonnet";
	    obj.element(c),

	"balance-sheet-audited-micro"(c)::
	    local obj = import "frs102/balance-sheet-audited-micro.libsonnet";
	    obj.element(c),

	composite(c)::
	    local obj = import "frs102/composite.libsonnet";
	    obj.element(c),

	"simple-notes"(c)::
	    local obj = import "frs102/simple-notes.libsonnet";
	    obj.element(c),

	"revision-info"(c)::
	    local obj = import "frs102/revision-info.libsonnet";
	    obj.element(c),

	"directors-report"(c)::
	    local obj = import "frs102/directors-report.libsonnet";
	    obj.element(c),

	"auditors-report"(c)::
	    local obj = import "frs102/auditors-report.libsonnet";
	    obj.element(c),

	"accountants-report"(c)::
	    local obj = import "frs102/accountants-report.libsonnet";
	    obj.element(c),

	"balance-sheet"(c)::
	    local obj = import "frs102/balance-sheet.libsonnet";
	    obj.element(c),

	"profit-and-loss"(c)::
	    local obj = import "frs102/profit-and-loss.libsonnet";
	    obj.element(c),

	"cash-flows"(c)::
	    local obj = import "frs102/cash-flows.libsonnet";
	    obj.element(c),

	"comprehensive-income"(c)::
	    local obj = import "frs102/comprehensive-income.libsonnet";
	    obj.element(c),

	notes(c)::
	    local obj = import "frs102/notes.libsonnet";
	    obj.element(c),

    },

    taxonomy(t):: {
	report +: {
	    local tx = { "frs102": import "taxonomy/frs102.jsonnet" }[t],
	    taxonomy: if self["accounts-type"] == "filleted-accounts"
		then filletedTaxonomy(tx) else tx,
	}
    },

}

