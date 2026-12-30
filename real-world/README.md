
# Real-world accounts case

This contains a real-world accounts case, the accounts structure has been
provided by a user of this repo.  Mapped into FRS102 micro-entity accounts
and Corptax.

It's probably not a complete mapping all accounts lines, may need a 2nd
go through to check it all works.

For closed books use `ixbrl-reporter` with the [closing entries patch](https://github.com/Dreamsorcerer/ixbrl-reporter/tree/bot-book-closing)
in both preparation and rendering. Both sides of GnuCash's **Close Book**
transactions are excluded. `Equity:Retained Earnings` is optional; ordinary
postings there count towards reserves, not trading profit. A description
such as “Closing Entries” is not a closing flag. Unmarked transfers out of
`Equity:Corporation Tax` or `Equity:Dividends` still affect that year's
tax charge or dividends paid.
