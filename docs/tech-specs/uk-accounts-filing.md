# UK Accounts Filing Technical Specification

This document describes how to create a UK company accounts filing using the FRS-102 library. These reports are suitable for filing with Companies House.

## Overview

The FRS-102 library supports UK Financial Reporting Standards including:
- FRS-102 (full accounts)
- FRS-105 (micro-entity accounts)

The `example-accts/` directory contains a working micro-entity accounts filing.

## Report Types

### Accounting Standards

Set via the `accounting_standards` field in the element definition:

| Value | Description |
|-------|-------------|
| `micro-entities` | FRS-105 micro-entity accounts |
| `small-entities` | FRS-102 Section 1A small company accounts |
| `full` | Full FRS-102 accounts |

### Accounts Status

Set via the `accounts_status` field:

| Value | Description |
|-------|-------------|
| `audit-exempt-no-accountants-report` | Unaudited, no accountant's report |
| `audit-exempt-with-accountants-report` | Unaudited with accountant's report |
| `audited` | Fully audited accounts |

### Accounts Type

Set via the `accounts_type` field:

| Value | Description |
|-------|-------------|
| `abridged-accounts` | Accounts prepared in abridged form with member consent |
| `filleted-accounts` | Companies House copy omitting the profit and loss account |
| `full-accounts` | Full accounts |

## File Structure

```
example-accts/
├── accounts.libsonnet       # Shared configuration
├── example-accts.jsonnet    # Filleted copy
├── example-accts-full.jsonnet # Full copy
├── metadata.jsonnet         # Company information
├── mapping.jsonnet          # Account mappings
├── comps.jsonnet            # Custom computations
├── local-notes.libsonnet    # Custom notes page
├── logo.jsonnet             # Company logo (base64 PNG)
└── signature.jsonnet        # Director signature (base64 PNG)
```

## Creating a Micro-Entity Filing

### Step 1: Define the shared accounts

`lib/frs105.libsonnet` extends the FRS 102 library for unaudited micro-entities.
Its `unaudited_accounts` builder selects the accounts type and pages together.
The full income statement groups expenses by statutory category and deducts the
tax charge posted for the period. Map interest received and paid separately
from sales and other costs to avoid counting them twice.

To try the snippets below, use `example2.gnucash` as `company.gnucash` and
copy `logo.jsonnet` and `signature.jsonnet` from `example-accts/`.

In `accounts.libsonnet`:

```jsonnet
function(filleted)
local l = import "lib/frs105.libsonnet";
local accts = {
    metadata: import "metadata.jsonnet",

    library:: l + {
        components +: {
            "local-notes"(c)::
                local obj = import "local-notes.libsonnet";
                obj.element(c),
        },
        accounts +: import "mapping.jsonnet",
    },

    accounts:: self.library.unaudited_accounts(
        self, filleted,
        accounts_file="company.gnucash",
        accounts_kind="piecash",
        notes="local-notes",
        computations=(import "comps.jsonnet")(self)
    ),

    resource(x):: {
        "logo": import "logo.jsonnet",
        "signature": import "signature.jsonnet",
    }[x],
};

accts.accounts
```

### Step 2: Select a copy

Use `(import "accounts.libsonnet")(filleted=true)` for Companies House and
`(import "accounts.libsonnet")(filleted=false)` for members and HMRC. Omit
`notes` to use the standard `simple-notes` page, or `computations` if there
are no custom lines. A computation with the same ID as a statutory row
replaces its calculation without changing its position in the statement.
The example Makefile builds both copies.

### Step 3: Provide Company Metadata

The `metadata.jsonnet` file contains all company information:

```jsonnet
{
    "business": {
        "company-name": "Example Ltd.",
        "company-number": "12345678",
        "entity-scheme": "http://www.companieshouse.gov.uk/",
        "company-formation": {
            "country": "england-and-wales",
            "date": "2017-04-05",
            "form": "private-limited-company"
        },
        "directors": ["A Smith", "B Jones"],
        "industry-sector": "j",
        "sic-codes": ["62020"],
        "contact": {
            "name": "Corporate Enquiries",
            "address": ["123 High Street"],
            "location": "London",
            "postcode": "SW1A 1AA",
            "country": "UK"
        },
        "activities": "Software development services",
        "average-employees": [5, 4],
        "is-dormant": false,
        "jurisdiction": "England and Wales"
    },
    "accountant": {
        "name": "J Accountant FCA",
        "business": "ABC Accountants",
        "address": "456 Finance Road, London EC1A 1BB",
        "report-date": "2021-01-01"
    },
    "directors": {
        "report-date": "2021-01-01"
    },
    "accounting": {
        "currency": "GBP",
        "currency-label": "£",
        "decimals": 0,
        "scale": 0,
        "balance-sheet-date": "2020-12-31",
        "authorised-date": "2021-02-01",
        "date": "2021-03-01",
        "periods": [
            { "name": "2020", "start": "2020-01-01", "end": "2020-12-31" },
            { "name": "2019", "start": "2019-01-01", "end": "2019-12-31" }
        ],
        "signed-by": "A Smith",
        "signing-officer": "director1",
        "directors-report-signing-officer": "director1"
    }
}
```

For first accounts, supply just the current period in `accounting.periods`
and one count in `business.average-employees`. The accounts report omits
the previous-period context and employee comparative automatically. For
later accounts, supply both periods and counts, most recent first.

## Available Report Elements

### Page Elements

| Element | Description |
|---------|-------------|
| `title-page` | Cover page with company name and logo |
| `company-info` | Company information page |
| `directors-report` | Directors' report |
| `accountants-report` | Accountant's report (for unaudited accounts) |
| `auditors-report` | Auditor's report (for audited accounts) |

### Financial Statement Elements

| Element | Description |
|---------|-------------|
| `balance-sheet-unaudited-micro` | Balance sheet for unaudited micro-entity |
| `balance-sheet-audited-micro` | Balance sheet for audited micro-entity |
| `balance-sheet` | Full balance sheet |
| `profit-and-loss` | Profit and loss statement |
| `cash-flows` | Cash flow statement |
| `comprehensive-income` | Statement of comprehensive income |

### Notes Elements

| Element | Description |
|---------|-------------|
| `notes` | Standard notes to accounts |
| `simple-notes` | Simplified notes |

### Advances to directors

Supply `directors.loans` in the final Jsonnet metadata. Omit it if there
is nothing to disclose. A loan repaid during the year still requires a note.
Save this example as `loans.jsonnet`:

```jsonnet
{
    local current = self.accounting.periods[0].end,
    local previous = if std.length(self.accounting.periods) > 1 then self.accounting.periods[1].end else null,
    directors +: {
        loans: {
            advances: { [current]: 300, [previous]: 200 },
            repayments: { [current]: if previous == null then 300 else 500, [previous]: 0 },
            outstanding: { [current]: 0, [previous]: 200 },
            terms: "The loan was unsecured, bore interest at 3% and was repayable on demand. " +
                   "No amounts were written off or waived.",
        },
    },
}
```

To try it with the bundled accounts, run from the repository root:

```sh
jsonnet -J . -e 'local base = import "test-examples/unaud-micro.jsonnet";
  base.with_metadata(base.metadata + (import "loans.jsonnet"))' > loans.json
ixbrl-reporter loans.json report ixbrl > loans.xhtml
```

Use gross advances and repayments, not the net movement. For each row supply
amounts keyed by every displayed period end (including explicit zeros), or
the ID of an existing computation. For example, `outstanding: "director-loan-receivable"`
reuses a closing receivable. Do not include amounts the company owes directors.
The note does not change the balance sheet. Give the actual rates, conditions
and any write-offs or waivers in `terms`; this text is public.

The standard balance sheets include the note before approval. For a custom
balance sheet, place `(import "lib/frs102/director-loans.libsonnet").slot`
after `{ worksheet: "balance-sheet" }` in the HTML content. The renderer
resolves that slot from the final report. Regenerate older saved pages to
include it. Supply loan data in Jsonnet, not through a renderer-only metadata
import. Check the rendered amounts and terms before filing either copy.

For **first-year accounts**, keep only the current period in
`accounting.periods` and one entry in `business.average-employees`.
The example uses a null key to omit the comparative loan amounts in that
case. If your template does not already remove comparatives automatically,
chain both calls below on the report after `.with_metadata(...)`:

```jsonnet
.delete_context("previous-period")
.delete_metadata("average-employees-previous")
```

Do not remove either item when reporting two periods.

### Other Elements

| Element | Description |
|---------|-------------|
| `composite` | Container for multiple elements |
| `consent` | Consent statement |
| `revision-info` | Revision information |

## Balance Sheet Structure

The FRS-102 balance sheet follows this structure:

```
Fixed Assets
  └── Tangible Assets

Current Assets
  ├── Debtors
  ├── VAT Refund Due
  └── Bank

Prepayments and Accrued Income

Creditors: falling due within one year
  ├── Trade Creditors
  └── Other Creditors

Net Current Assets
Total Assets Less Liabilities

Creditors: falling due after one year
Provisions for Liabilities
Accruals and Deferred Income

Net Assets

Capital and Reserves
  ├── Share Capital
  ├── Retained Profit
  ├── Dividends
  └── Corporation Tax
```

## Key Computations

### Balance Sheet Computations

| ID | Description | Period |
|----|-------------|--------|
| `fixed-assets` | Total fixed assets | at_end |
| `current-assets` | Total current assets | at_end |
| `creditors-within-1-year` | Creditors due within one year | at_end |
| `net-current-assets` | Current assets less current liabilities | at_end |
| `net-assets` | Total net assets | at_end |
| `total-capital-and-reserves` | Shareholders' funds | at_end |

### Profit and Loss Computations

| ID | Description | Period |
|----|-------------|--------|
| `turnover` | Revenue/turnover | in_year |
| `gross-profit` | Gross profit | in_year |
| `staff-costs` | Total staff costs | in_year |
| `other-charges` | Other expenses, including interest paid | in_year |
| `operating-profit` | Profit before interest and tax, used for cash flows | in_year |
| `profit-before-tax` | Profit including interest, before corporation tax | in_year |
| `profit` | Profit or loss after the period's tax charge | in_year |

### Cash Flow Computations

| ID | Description | Period |
|----|-------------|--------|
| `corporation-tax-paid` | Tax charge adjusted for the change in corporation tax payable | in_year |
| `net-cash-from-operating-activities` | Operating cash flow | in_year |
| `net-cash-from-investing-activities` | Investing cash flow | in_year |
| `net-cash-from-financing-activities` | Financing cash flow | in_year |
| `cash-at-end-of-year` | Closing cash position | at_end |

Keep corporation tax owed out of `trade-payables`. Map the liability to
`tax-payable-movement` instead. If the only movements are charges and
payments, cash paid is the period's charge plus opening tax owed less closing
tax owed. The income statement and tax note still show the period's charge.

## Mapping GnuCash Accounts

Extend the inherited lists with `+:` so the example retains interest received
and paid. Map each income and expense account once. A parent account already
includes its descendants.

```jsonnet
{
    line_inputs +: {
        // Only for books with cash on hand outside the Bank Accounts tree.
        "bank" +: ["Cash"],
        "cash-at-start-of-year": self.bank,
        "current-account" +: ["Cash"],
        "misc-income": ["Income:Misc"],
        "salaries-expense" +: ["Expenses:Emoluments:Director's Fees"],
        "sundries" +: [
            "Expenses:Other non-VAT expenses",
            "Expenses:VAT Purchases:EU Reverse VAT"
        ],
        "entertainment": ["Expenses:Entertainment"],
        "shipping": [
            "Expenses:VAT Purchases:Import Charges",
            "Expenses:VAT Purchases:Shipping Charges"
        ]
    },

    compound_inputs +: {
        "other-operating-income" +: ["misc-income"],
        "other-charges" +: ["entertainment", "shipping"]
    }
}
```

### Default Account Mappings

The library provides default mappings for common GnuCash account structures:

| Computation | Default GnuCash Accounts |
|-------------|-------------------------|
| `main-income` | `Income:Sales` |
| `salaries-expense` | `Expenses:Emoluments:Employees`, `Expenses:Emoluments:Employer's NICs` |
| `bank` | `Bank Accounts` |
| `debtors` | `Accounts Receivable`, `Assets:Owed To Us` |
| `trade-creditors` | `Accounts Payable` |
| `share-capital-equity` | `Equity:Shareholdings` |

## Custom Computations

Define custom computations in `comps.jsonnet`:

```jsonnet
function(accts) [
    accts.library.line("misc-income", "Miscellaneous income").in_year(),
    accts.library.line("entertainment", "Entertainment").in_year(),
    accts.library.line("shipping", "Shipping").in_year()
]
```

## Custom Notes Page

Create a custom notes element in `local-notes.libsonnet`:

```jsonnet
{
    companyinfonote(c)::
        local obj = import "lib/frs102/company-info-note.libsonnet";
        obj.element(c),

    employeecountsnote(c)::
        local obj = import "lib/frs102/employee-counts-note.libsonnet";
        obj.element(c),

    element(c):: {
        with_id(id):: self + { id: id },
        kind: "page",
        elements: [{
            "kind": "html",
            "root": {
                "tag": "div",
                "content": [
                    local obj = import "lib/frs102/header.libsonnet";
                    obj.element(c, "Notes to the accounts",
                        "expand:For the year ended ~[period-end]"),
                    { "element": $.companyinfonote(c) },
                    { "element": $.employeecountsnote(c) },
                    {
                        "tag": "div",
                        "content": [
                            {
                                "element": {
                                    "kind": "noteheading",
                                    "title": "Custom Note",
                                    "level": 1
                                }
                            },
                            {
                                "tag": "p",
                                "content": "expand:Custom note text with value £ ~(entertainment)."
                            }
                        ]
                    }
                ]
            }
        }]
    }
}
```

### Text Expansion

Use `expand:` prefix for dynamic text:

- `~[period-end]` - inserts metadata values
- `~(computation-id)` - inserts computation values

## Resources

### Logo and Signature

For your own reports replace both images with base64-encoded PNGs in the
same format as the example.

Reference in element definition:
```jsonnet
{ "element": "title-page", "logo": "logo" }
{ "element": "balance-sheet-unaudited-micro", "signature": "signature" }
```

Access via the `resource` function:
```jsonnet
resource(x):: {
    "logo": import "logo.jsonnet",
    "signature": import "signature.jsonnet",
}[x]
```

## Building the Filing

```bash
# From repository root
make -f Makefile.example-accts

# Or from another directory
make -f Makefile.example-accts JSONNET_DATA=../ixbrl-reporter-jsonnet
```

This builds the filleted `example-accts.xhtml` and the full
`example-accts-full.xhtml`, along with their respective JSON configurations.

## Filing with Companies House

Use only `example-accts.xhtml` for Companies House. Keep the full copy
private for members and HMRC.
