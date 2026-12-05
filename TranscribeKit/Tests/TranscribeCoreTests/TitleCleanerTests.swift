import Testing
@testable import TranscribeCore

/// Quotes, line breaks and trailing punctuation go (`summaries-engine.md` "Summarising").
@Suite struct TitleCleanerTests {
    @Test(arguments: [
        ("Supplier quote and drawings", "Supplier quote and drawings"),
        ("\"Supplier quote and drawings.\"", "Supplier quote and drawings"),
        ("“Budget review”", "Budget review"),
        ("‘Budget review’.", "Budget review"),
        ("«Réunion budget»", "Réunion budget"),
        ("`Launch plan`", "Launch plan"),
        ("'Weekly sync'!", "Weekly sync"),
        ("\"Unbalanced quote", "Unbalanced quote"),
        ("Plans for Q3...", "Plans for Q3"),
        ("Plans for Q3…", "Plans for Q3"),
        ("Budget review;", "Budget review"),
        ("Budget review -", "Budget review"),
        ("Should we move offices?", "Should we move offices?"),
        ("Karen's plan", "Karen's plan"),
        ("Title: Budget review", "Budget review"),
        ("TITLE - Weekly sync", "Weekly sync"),
        ("title:\"Weekly sync.\"", "Weekly sync"),
        ("Titles of the year", "Titles of the year"),
        ("**Budget review**", "Budget review"),
        ("## Title: **Launch plan**.", "Launch plan"),
        ("- Weekly sync", "Weekly sync"),
        ("1. Weekly sync", "Weekly sync"),
        ("2024 plans", "2024 plans"),
        ("Budget review\nThis conversation covers the budget.", "Budget review"),
        ("\n\n  Budget    review  \n", "Budget review"),
        ("**Title**\nBudget review", "Budget review"),
        ("## Title\nBudget review", "Budget review"),
        ("Title:\nBudget review", "Budget review"),
        ("**Title:**\n\n\"Budget review.\"", "Budget review"),
        ("Title -\n- Budget review", "Budget review"),
        ("**Title**", nil),
        ("Title:", nil),
        ("\"\"", nil),
        ("", nil),
        ("...", nil),
        ("  \n  ", nil),
        ("**", nil),
    ] as [(String, String?)])
    func clean(_ raw: String, _ expected: String?) {
        #expect(TitleCleaner.clean(raw) == expected)
    }
}
