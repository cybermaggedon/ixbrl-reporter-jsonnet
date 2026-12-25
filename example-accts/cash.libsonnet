// example2.gnucash holds cash on hand outside the Bank Accounts tree.
{
    line_inputs +: {
        bank +: ["Cash"],
        "cash-at-start-of-year": self.bank,
        "current-account" +: ["Cash"],
    },
}
