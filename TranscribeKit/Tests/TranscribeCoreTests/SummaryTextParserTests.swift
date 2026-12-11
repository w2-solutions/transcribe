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

    /// A model that copies the form's placeholder, or says nobody owns the task, writes "Name:" or "None:" in the
    /// owner's place: the task keeps its text and gets no owner.
    @Test func anOwnerPlaceholderIsDroppedFromTheTask() throws {
        let text = """
        ACTIONS:
        - Name: Add captions
        - None: Book the room
        - **None**: x
        - NOBODY : chase the invoice
        - No one: water the plants
        - unassigned: tidy the shared drive
        - N/A: print the agenda
        - Someone: follow up
        - anyone: bring snacks
        - Unknown: check the lift
        - TBD: pick a caterer
        - Liam: send it
        - Note: bring ID
        - Name:
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.actionItems == [
            .init(text: "Add captions"),
            .init(text: "Book the room"),
            .init(text: "x"),
            .init(text: "chase the invoice"),
            .init(text: "water the plants"),
            .init(text: "tidy the shared drive"),
            .init(text: "print the agenda"),
            .init(text: "follow up"),
            .init(text: "bring snacks"),
            .init(text: "check the lift"),
            .init(text: "pick a caterer"),
            .init(text: "send it", owner: "Liam"),
            .init(text: "Note: bring ID"),
            .init(text: "Name:"),
        ])
    }

    /// A speaker really called "Name" or "None" is an owner: speaker names are checked first.
    @Test func aSpeakerNamedLikeAPlaceholderStillOwnsTheTask() throws {
        let text = """
        ACTIONS:
        - Name: Add captions
        - none: Book the room
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: ["Name", "None"]))
        #expect(draft.actionItems == [.init(text: "Add captions", owner: "Name"),
                                      .init(text: "Book the room", owner: "None")])
    }

    @Test func theLabelledFormAsksForTheOwnersNameNotAPlaceholder() {
        let instructions = SummaryPrompts.labelledInstructions(language: nil)
        #expect(instructions.contains(
            "- the name of the person who will do it: the task (start with the task when nobody owns it)"))
        #expect(!instructions.contains("- Name: a task"))
        #expect(SummaryPrompts.promptVersion == 4)
    }

    /// A one-item example line under a list makes a local model write one item (qwen3:14b, 3 of 3): the form names
    /// what each list holds instead. From `promptVersion` 3 the lines are neutral (how many and how long is the
    /// guidance's to say), but each still says what its list holds.
    @Test func theLabelledFormHasNoOneItemExampleLines() {
        for softened in [false, true] {
            let instructions = SummaryPrompts.labelledInstructions(language: nil, softened: softened)
            for example in ["- a key point", "- a decision", "- Name: a task"] {
                #expect(!instructions.contains(example), "\(example) softened \(softened)")
            }
            let form: String = "\nTITLE: the title\nOVERVIEW: the overview\nPOINTS:\n"
                + "- each topic as a short headline on its own line\n"
                + "  - each detail of that topic on its own line, indented two spaces under its headline\nDECISIONS:\n"
                + "- each decision, a short sentence on its own line\nACTIONS:\n"
                + "- the name of the person who will do it: the task (start with the task when nobody owns it)\n"
                + "- a short headline over related tasks, each task indented two spaces under it\n"
                + "Write \"None\" under a label with nothing for it."
            #expect(instructions.contains(form))
        }
    }

    /// The neutral form's labels are the ones the parser reads: the form itself, as a model might echo it, parses
    /// into every part.
    @Test func theNeutralFormStillParses() throws {
        let instructions = SummaryPrompts.labelledInstructions(language: nil, guidance: "Keep it short.")
        let lines = instructions.components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0.hasPrefix("TITLE:") })
        let end = try #require(lines.firstIndex { $0.hasPrefix("Write \"None\"") })
        let form = lines[start..<end].joined(separator: "\n")
        let draft = try #require(SummaryTextParser.parse(form, speakerNames: names))
        #expect(draft.title == "the title")
        #expect(draft.overview == "the overview")
        #expect(draft.keyPoints == ["each topic as a short headline on its own line"])
        #expect(draft.keyPointDetails
            == [["each detail of that topic on its own line, indented two spaces under its headline"]])
        #expect(draft.decisions == ["each decision, a short sentence on its own line"])
        #expect(draft.actionItems.count == 2)
    }

    /// An answer in the neutral form, shaped by custom guidance (longer lists, a "None" list), reads in full.
    @Test func anAnswerToTheNeutralFormParses() throws {
        let text = """
        TITLE: Budget and the site visit
        OVERVIEW: Karan and Liam went over the budget.
        POINTS:
        - Costs went up in May
        - The site visit moves to June
        - The drawings are late
        DECISIONS:
        None
        ACTIONS:
        - Karan: send the revised budget
        - Book the site visit
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft == SummaryDraftValue(
            title: "Budget and the site visit", overview: "Karan and Liam went over the budget.",
            keyPoints: ["Costs went up in May", "The site visit moves to June", "The drawings are late"],
            decisions: [],
            actionItems: [.init(text: "send the revised budget", owner: "Karan"), .init(text: "Book the site visit")]))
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

    // MARK: Grouped key points (promptVersion 4)

    @Test func indentedBulletsAreDetailsOfThePointAbove() throws {
        let text = """
        TITLE: Excalibur
        OVERVIEW: The team went over Excalibur.
        POINTS:
        - Naming
          - Second brain became Excalibur
          - The reason is unclear
        - Search
            * Vector database for semantic search
            * Graph database for relationships
        - Rollout starts next week
        DECISIONS:
        - Keep the name
        ACTIONS:
        - Karan: write the access rules
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.keyPoints == ["Naming", "Search", "Rollout starts next week"])
        #expect(draft.keyPointDetails == [["Second brain became Excalibur", "The reason is unclear"],
                                          ["Vector database for semantic search", "Graph database for relationships"],
                                          []])
        #expect(draft.decisions == ["Keep the name"])
        #expect(draft.actionItems == [.init(text: "write the access rules", owner: "Karan")])
    }

    /// Markdown a local model writes instead: a numbered bold headline with a colon, details under it with a tab.
    @Test func numberedBoldHeadlinesWithTabbedDetails() throws {
        let text = "POINTS:\n1. **Access control:**\n\t- Admins and users differ\n\t- No Chinese walls\n"
            + "2. **Data**\n\t- PII is hidden\n"
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.keyPoints == ["Access control", "Data"])
        #expect(draft.keyPointDetails == [["Admins and users differ", "No Chinese walls"], ["PII is hidden"]])
    }

    /// Headings without bullets ("**Budget**", "Timeline:") with bullets at the list's own indent under them.
    @Test func headingLinesGroupTheBulletsUnderThem() throws {
        let text = "POINTS:\n**Budget**\n- Costs went up\n- The quote is late\nTimeline:\n- Ship in June\n"
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.keyPoints == ["Budget", "Timeline"])
        #expect(draft.keyPointDetails == [["Costs went up", "The quote is late"], ["Ship in June"]])
    }

    /// A flat list reads as before: no details at all, so the stored JSON is unchanged.
    @Test func aFlatListHasNoDetails() throws {
        let draft = try #require(SummaryTextParser.parse("POINTS:\n- One\n- Two\n  continued", speakerNames: names))
        #expect(draft.keyPoints == ["One", "Two continued"])
        #expect(draft.keyPointDetails.isEmpty)
    }

    /// A "None" detail is dropped; a "None" point goes with its details.
    @Test func noneDetailsAndPointsAreDropped() throws {
        let text = "POINTS:\n- Budget\n  - None\n  - Costs went up\n- None\n  - stray\n"
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.keyPoints == ["Budget"])
        #expect(draft.keyPointDetails == [["Costs went up"]])
    }

    /// The summariser's tidying keeps each point's details with it, drops a "None" point with its details, and leaves
    /// a flat draft with no details.
    @Test func tidyingKeepsDetailsWithTheirPoints() {
        let draft = SummaryDraftValue(overview: "x", keyPoints: ["Naming", "None", " Search "],
                                      keyPointDetails: [["A", " "], ["stray"], ["B", "N/A"]])
        let tidy = ChunkedSummariser.tidied(draft, speakerNames: names)
        #expect(tidy.keyPoints == ["Naming", "Search"])
        #expect(tidy.keyPointDetails == [["A"], ["B"]])
        let flat = ChunkedSummariser.tidied(SummaryDraftValue(overview: "x", keyPoints: ["One"],
                                                              keyPointDetails: [[" "]]), speakerNames: names)
        #expect(flat.keyPointDetails.isEmpty)
    }

    // MARK: Grouped action items (promptVersion 4)

    /// Tasks under a topic are its items; a line with no task under it is a task of its own, shown flat.
    @Test func actionTopicsGroupTheirTasks() throws {
        let text = """
        OVERVIEW: x
        ACTIONS:
        - Data governance
          - Karan: write the access rules
          - Liam: review the PII masking
        - Book the next demo
        - Excalibur rollout
          - Send the MCP setup to the team
        """
        let draft = try #require(SummaryTextParser.parse(text, speakerNames: names))
        #expect(draft.actionItems == [.init(text: "write the access rules", owner: "Karan"),
                                      .init(text: "review the PII masking", owner: "Liam"),
                                      .init(text: "Book the next demo"),
                                      .init(text: "Send the MCP setup to the team")])
        #expect(draft.actionGroups == [.init(title: "Data governance", count: 2), .init(title: nil, count: 1),
                                       .init(title: "Excalibur rollout", count: 1)])
    }

    /// A flat action list reads as before: no topics.
    @Test func flatActionsHaveNoTopics() throws {
        let draft = try #require(SummaryTextParser.parse("ACTIONS:\n- Karan: send it\n- Book the room",
                                                         speakerNames: names))
        #expect(draft.actionItems == [.init(text: "send it", owner: "Karan"), .init(text: "Book the room")])
        #expect(draft.actionGroups.isEmpty)
    }

    /// Tasks grouped under a speaker's name are that speaker's; a task with its own owner keeps it.
    @Test func aTopicNamingASpeakerOwnsItsTasks() {
        let draft = SummaryDraftValue(overview: "x", actionItems: [.init(text: "Send it"), .init(text: "Liam: check it"),
                                                                    .init(text: "Book the room")],
                                      actionGroups: [.init(title: "karan", count: 2), .init(title: nil, count: 1)])
        let tidy = ChunkedSummariser.tidied(draft, speakerNames: names)
        #expect(tidy.actionItems == [.init(text: "Send it", owner: "Karan"), .init(text: "check it", owner: "Liam"),
                                     .init(text: "Book the room")])
        #expect(tidy.actionGroups == [.init(title: "Karan", count: 2), .init(title: nil, count: 1)])
    }

    /// Tidying keeps each task under its topic and drops a "None" task; a "None" topic, or one left with a single task,
    /// leaves its tasks flat.
    @Test func tidyingKeepsTasksUnderTheirTopics() {
        let draft = SummaryDraftValue(overview: "x", actionItems: [.init(text: "Karan: send it"), .init(text: "None"),
                                                                    .init(text: "Liam: check it"),
                                                                    .init(text: "Book the room"), .init(text: "Call"),
                                                                    .init(text: "Email"), .init(text: "Solo")],
                                      actionGroups: [.init(title: "Quote", count: 3), .init(title: "None", count: 2),
                                                     .init(title: "Lonely", count: 1), .init(title: "Calls", count: 1)])
        let tidy = ChunkedSummariser.tidied(draft, speakerNames: names)
        #expect(tidy.actionItems.map(\.text) == ["send it", "check it", "Book the room", "Call", "Email", "Solo"])
        #expect(tidy.actionGroups == [.init(title: "Quote", count: 2), .init(title: nil, count: 4)])
    }
}
