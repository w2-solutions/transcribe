import Testing
@testable import TranscribeCore

/// The labelled plain-text fallback (`summaries-engine.md` "Summarising").
@Suite struct SummaryTextParserTests {
    let names = ["Karan", "Liam", "Speaker 3"]

    @Test func theLabelledTextParses() throws {
        let text = """
        TITLE: Supplier quote and drawings
        OVERVIEW: Karan and Liam went over the supplier quote.
        They planned the drawings.
        POINTS:
        - The quote comes on Friday
        - The drawings are nearly done
        DECISIONS:
        - Go with the second supplier
        ACTIONS:
        - Karan: send the quote
        - Liam: send the drawings
        - Book the site visit
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft == SummaryDraftValue(
            title: "Supplier quote and drawings",
            overview: "Karan and Liam went over the supplier quote. They planned the drawings.",
            keyPoints: ["The quote comes on Friday", "The drawings are nearly done"],
            decisions: ["Go with the second supplier"],
            actionItems: [.init(text: "send the quote", owner: "Karan"), .init(text: "send the drawings", owner: "Liam"),
                          .init(text: "Book the site visit")]))
    }

    @Test func labelsInAnyCaseWithMarkdownAndSynonyms() throws {
        let text = """
        **Title:** "Budget review."
        ## Summary
        The team looked at the budget.
        ### Key Points
        * Costs went up
        **decisions**: Hold spending
        Action Items:
        1) karan: email finance
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.title == "Budget review")
        #expect(draft.overview == "The team looked at the budget.")
        #expect(draft.keyPoints == ["Costs went up"])
        #expect(draft.decisions == ["Hold spending"])
        #expect(draft.actionItems == [.init(text: "email finance", owner: "Karan")])
    }

    @Test func everyKindOfBullet() throws {
        let text = """
        overview: A short talk.
        points:
        - dash
        • dot
        * star
        – en dash
        1. one
        2) two
        10. ten
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.keyPoints == ["dash", "dot", "star", "en dash", "one", "two", "ten"])
    }

    @Test func anOwnerOnlyForASpeakerName() throws {
        let text = """
        ACTIONS:
        - Karan: send the quote
        - Note: check the date with the site
        - LIAM: call the supplier
        - **Speaker 3**: sign the form
        - Zoë: read the plan
        - Karan:
        - Karan - book the room
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names + ["Zoe"]))
        #expect(draft.actionItems == [
            .init(text: "send the quote", owner: "Karan"),
            .init(text: "Note: check the date with the site"),
            .init(text: "call the supplier", owner: "Liam"),
            .init(text: "sign the form", owner: "Speaker 3"),
            .init(text: "read the plan", owner: "Zoe"),
            .init(text: "Karan:"),
            .init(text: "Karan - book the room"),
        ])
    }

    @Test func aLineWithoutABulletContinuesTheItemAbove() throws {
        let text = """
        OVERVIEW: Talk.
        POINTS:
        - The quote comes
          on Friday
        - The drawings follow
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.keyPoints == ["The quote comes on Friday", "The drawings follow"])
    }

    @Test func aListWithNoBulletsHasOneItemPerLine() throws {
        let text = "OVERVIEW: Talk.\nDECISIONS:\nGo with the second supplier\nMeet again on Monday\n"
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.decisions == ["Go with the second supplier", "Meet again on Monday"])
    }

    @Test func noneItemsAreDropped() throws {
        let text = """
        OVERVIEW: Talk.
        DECISIONS: None.
        ACTIONS:
        - N/A
        - No action items were agreed.
        - No one objected, so Liam books the room
        - No further actions.
        - **No next steps were identified in this meeting.**
        POINTS: No decisions were made
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.decisions.isEmpty)
        #expect(draft.keyPoints.isEmpty)
        #expect(draft.actionItems == [.init(text: "No one objected, so Liam books the room")])
    }

    /// Short items that start with "No" and hold a list noun inside another word, or beside other words, are real.
    @Test func realItemsThatStartWithNoAreKept() throws {
        let text = """
        OVERVIEW: Talk.
        DECISIONS:
        - No appointments before 9 am
        - No transactions over $5,000 without approval
        - No change to the action plan
        - No items over $50 without a receipt
        POINTS:
        - No appointment needed for the visit
        - No action plan yet for the site
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.decisions == ["No appointments before 9 am", "No transactions over $5,000 without approval",
                                    "No change to the action plan", "No items over $50 without a receipt"])
        #expect(draft.keyPoints == ["No appointment needed for the visit", "No action plan yet for the site"])
    }

    @Test func textOnTheLabelLineOrAfterIt() throws {
        let inline = try #require(SummaryTextParser.parse("TITLE: Plan\nOVERVIEW: We met.", speakerNames: []))
        let after = try #require(SummaryTextParser.parse("TITLE:\nPlan\nOVERVIEW:\n\nWe met.\n", speakerNames: []))
        #expect(inline == after)
        #expect(inline == SummaryDraftValue(title: "Plan", overview: "We met."))
    }

    @Test func textBeforeTheFirstLabelIsIgnored() throws {
        let draft = try #require(SummaryTextParser.parse("Here is the summary you asked for.\nOVERVIEW: We met.",
                                                         speakerNames: []))
        #expect(draft.overview == "We met.")
        #expect(draft.title == nil)
    }

    @Test func aBulletedLineIsNeverALabel() throws {
        let text = "OVERVIEW: Talk.\nPOINTS:\n- Decisions: deferred to Monday\n* Title: the old one\n"
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.keyPoints == ["Decisions: deferred to Monday", "Title: the old one"])
        #expect(draft.decisions.isEmpty)
    }

    @Test func nothingUsableIsNil() {
        #expect(SummaryTextParser.parse("", speakerNames: names) == nil)
        #expect(SummaryTextParser.parse("Karan and Liam talked about the quote.", speakerNames: names) == nil)
        #expect(SummaryTextParser.parse("TITLE: A title alone", speakerNames: names) == nil)
        #expect(SummaryTextParser.parse("OVERVIEW:\nPOINTS:\n- None", speakerNames: names) == nil)
    }
}
