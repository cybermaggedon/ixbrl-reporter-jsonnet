# UK Company Accounts Example

Generate full and filleted copies of the same unaudited FRS 105 accounts.

## Files Overview

| File | Purpose |
|------|---------|
| `accounts.libsonnet` | Shared configuration for both copies |
| `example-accts.jsonnet` | Filleted Companies House copy |
| `example-accts-full.jsonnet` | Full accounts for members and HMRC |
| `cash.libsonnet` | Cash-on-hand mapping shared by reports using the sample book |
| `metadata.jsonnet` | **Company metadata** - Contains all company information, directors, accounting periods, and contact details |
| `mapping.jsonnet` | **Account mappings** - Maps GnuCash accounts to report line items and defines computation inputs |
| `comps.jsonnet` | **Custom computations** - Defines additional computations like 'shipping' and 'entertainment' expenses |
| `local-notes.libsonnet` | **Custom notes page** - Creates a customized notes section for the accounts |
| `logo.jsonnet` | **Company logo** - Base64-encoded PNG image for the title page |
| `signature.jsonnet` | **Director signature** - Base64-encoded PNG image of director's signature |

## Report structure

Both copies share the title, company information, signed balance sheet and
custom notes. Only the full copy includes the statutory income statement.
Review custom notes and images before publication: they appear in both copies.

### Account Mappings
The example includes custom mappings for:
- **Cash** includes the separate `Cash` account in the balance sheet, opening cash and closing cash note.
- **Other income** includes `Income:Misc` as well as interest received.
- **Staff costs** include directors' fees.
- **Sundries** include non-VAT expenses and EU reverse VAT purchases.
- **Other charges** add entertainment, import and shipping charges to the inherited costs, including interest paid.

Run `python3 test-examples/test_frs105.py` from the repository root to
reconcile the example income statement and cash flows to the sample book.

### Company Information
The metadata includes realistic example data for:
- Company details (Example Biz Ltd., company number 12345678)
- Directors (A Bloggs, B Smith, C Jones)
- Business activities (Computer security consultancy)
- SIC codes (62020, 62021)
- Accounting periods (2019-2020)

## Usage

From the repository root:

```bash
make -f Makefile.example-accts
```

Use `example-accts.xhtml` for Companies House. Keep `example-accts-full.xhtml`
private for members and HMRC. The matching JSON files are renderer inputs.

## Customization

To adapt this example for your own company:

1. **Update metadata.jsonnet** - Replace with your actual company information
2. **Modify mapping.jsonnet** - Map your GnuCash accounts to the appropriate line items
3. **Adjust comps.jsonnet** - Add any custom computations you need
4. **Replace logo.jsonnet and signature.jsonnet** - Use your company logo and director signature
5. **Customize local-notes.libsonnet** - Modify the notes section as required

## Requirements

- GnuCash accounts file named `example2.gnucash`
- ixbrl-reporter tool
- Jsonnet processor

This example demonstrates the flexibility of the iXBRL reporter system while providing a solid foundation for UK micro-entity company accounts.