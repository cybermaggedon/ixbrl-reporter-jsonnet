function(accts)
[
    // Only non-closing equity postings supplement cumulative income and expenses.
    accts.library.line("profit-loss", "Retained Profit").at_end() + {
        "optional-accounts": accts.library.line_inputs("retained-earnings"),
    },

]
