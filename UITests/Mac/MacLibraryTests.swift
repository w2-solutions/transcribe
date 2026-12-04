import XCTest

/// The Mac recordings list with the `library` seed (redesign §3.3, §3.4, round 2): recordings A (newest, tagged Work),
/// B (tagged Work and Ideas) and C (untagged, with an unnamed Speaker 2; its text holds "Morning"); the tags "💡 Ideas",
/// "Personal" (no emoji of its own, on no recording) and "💼 Work". The shared row menu, Find and search, ⌫ with its
/// confirmation, the sidebar's tags (filter, new, rename with merge, change emoji, delete; no Favourites), the row's tag
/// chips, Group by tag with collapsible sections, and the tag picker on ⌘T. Labels read a tag's title; its emoji is
/// checked in the emoji picker.
final class MacLibraryTests: FlowTestCase {
    /// `summaries` off: an untitled recording then shows its date, not an automatic title made at launch (F2).
    @MainActor private func launchLibrary(summaries: Bool = true) -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", extraEnvironment: summaries ? [:] : ["TRANSCRIBE_SUMMARIES": "off"])
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Library.card(2))
        return app
    }

    /// First launch on this Mac (`firstRun`, 20 s setup at demo speed): with nothing recorded the full setup card is
    /// the empty list, then it goes once setup is done. The Mac never pauses setup.
    @MainActor func testFirstRunShowsTheSetupCard() {
        let app = UITestApp.launch(seed: "firstRun", speed: "demo")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Library.modelsCard, timeout: 10)
        Wait.label(app.waitFor(AX.Setup.id(AX.Setup.library, .headline)), contains: "Getting ready on this Mac")
        Wait.label(app.waitFor(AX.Setup.id(AX.Setup.library, .step)), contains: "Setting up")
        app.waitFor(AX.Setup.id(AX.Setup.library, .progress))
        XCTAssertFalse(app.element(AX.Setup.id(AX.Setup.library, .pausedNote)).exists)
        app.waitFor(AX.Library.emptyState)
        app.waitForGone(AX.Library.modelsCard, timeout: 35)
        app.waitFor(AX.Library.emptyState)
    }

    /// Favourites are gone (round 2, D7): no sidebar item, no row menu item, even for B, whose seed still has
    /// `isFavourite` set (the field keeps syncing for older devices).
    @MainActor func testNoFavourites() {
        let app = launchLibrary()
        XCTAssertFalse(app.element(AX.Mac.sidebarFavourites).exists, "No Favourites in the sidebar")
        XCTAssertFalse(app.outlines.staticTexts["Favourites"].exists, "No Favourites in the sidebar")
        app.element(AX.Library.card(1)).rightClick()
        XCTAssertTrue(app.menuItems["Rename…"].firstMatch.waitForExistence(timeout: 5), "The row's menu is open")
        for title in ["Favourite", "Remove from Favourites"] {
            XCTAssertFalse(app.menuItems[title].exists, "No “\(title)” in the row's menu")
        }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(app.menuBars.menuItems.matching(NSPredicate(format: "title CONTAINS[c] %@", "favourite"))
            .firstMatch.exists, "No Favourite in the menu bar")
    }

    /// Unnamed voices are a finished state (redesign §1.3): no Unnamed filter, no "Name" link on a row, and the row
    /// with an unnamed speaker reads finished like the others.
    @MainActor func testNoUnnamedFilterAndNoNameLinks() {
        let app = launchLibrary()
        XCTAssertFalse(app.element(RetiredAX.sidebarUnnamed).exists, "No Unnamed item in the sidebar")
        for i in 0..<3 {
            app.waitForFinished(card: i, timeout: 10)
            XCTAssertFalse(app.element(RetiredAX.cardNameLink(i)).exists, "Row \(i) offers no Name link")
        }
        // C (card 2) has an unnamed Speaker 2 and still counts as an ordinary finished row.
        Wait.value(app.element(AX.Library.cardStatus(2)), in: ["ready", "new"])
    }

    @MainActor func testSearchNarrowsTheList() {
        let app = launchLibrary()
        let field = app.element(AX.Mac.recordingSearch)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The search field is in the list column")
        // Find (⌘F) focuses the field while no transcript has focus.
        app.shortcut("f")
        Wait.check(field, "the search field to take focus") { $0.hasKeyboardFocusValue }
        app.typeText("Morning")
        app.assertCount(1, of: AX.Library.card)
        XCTAssertTrue(app.text("1 recording", in: app.element(AX.Mac.listHeader)).exists, "The header counts the matches")
        field.typeText("zzz")
        app.waitFor(AX.Library.noResults)
        app.assertCount(0, of: AX.Library.card)
        // Clearing the search brings every card back.
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        app.assertCount(3, of: AX.Library.card)

        // Search also finds a tag's name: only B carries Ideas, and no transcript says "ideas".
        field.click()
        field.typeText("Ideas")
        app.assertCount(1, of: AX.Library.card)
        app.waitFor(AX.Mac.recordingSearchClear).click()
        app.assertCount(3, of: AX.Library.card)
    }

    @MainActor func testDeleteKeyAsksThenDeletes() {
        let app = launchLibrary()
        app.openCard(1)
        app.waitFor(AX.Transcript.screen)

        app.typeKey(.delete, modifierFlags: [])
        app.button(AX.Library.deleteConfirm, title: "Delete").click()
        app.assertCount(2, of: AX.Library.card)
        // The deleted recording was selected: the detail column is empty again.
        app.waitFor(AX.Mac.detailEmpty)
    }

    // MARK: Tags (replaces the folder test)

    /// A sidebar tag filters the list (Work: A and B), an unused tag is empty with its own message, a new tag made with
    /// "+" starts selected and empty, the row menu's Tags submenu applies a tag at once, and a row's tag chip filters by
    /// its tag.
    @MainActor func testTagAndTagFilter() {
        let app = launchLibrary()
        app.selectSidebarTag(named: "Work")
        app.assertCount(2, of: AX.Library.card)
        XCTAssertTrue(app.text("Work", in: app.waitFor(AX.Mac.listHeader)).exists, "The header names the tag")
        XCTAssertFalse(app.element(AX.Library.groupToggle).exists, "No Group by tag inside a tag")

        app.selectSidebarTag(named: "Personal")
        Wait.label(app.waitFor(AX.Library.noResults), contains: "Nothing tagged Personal yet")
        app.assertCount(0, of: AX.Library.card)

        // "+" in the Tags header: a new tag, selected and empty.
        app.waitFor(AX.Mac.sidebarNewTag).click()
        let name = app.dialogTextField(AX.Tags.renameField)
        name.click()
        name.typeText("Client X")
        app.button(AX.Tags.renameSave, title: "Create").click()
        XCTAssertEqual(app.sidebarTagNames(), ["Client X", "Ideas", "Personal", "Work"], "Tags sort by name")
        XCTAssertTrue(app.text("Client X", in: app.waitFor(AX.Mac.listHeader)).waitForExistence(timeout: 5),
                      "The new tag is selected")
        app.waitFor(AX.Library.noResults)
        app.assertCount(0, of: AX.Library.card)

        // The row menu's Tags submenu toggles a tag on at once (C, card 2, had none).
        app.element(AX.Mac.sidebarAll).click()
        app.assertCount(3, of: AX.Library.card)
        app.contextMenu(on: app.waitFor(AX.Library.card(2)), choose: ["Tags", "Client X"])
        app.waitFor(AX.Library.cardTag(2, 0))
        app.selectSidebarTag(named: "Client X")
        app.assertCount(1, of: AX.Library.card)

        // A row's tag chip filters by that tag: A's first chip is Work.
        app.element(AX.Mac.sidebarAll).click()
        app.waitFor(AX.Library.cardTag(0, 0)).click()
        app.assertCount(2, of: AX.Library.card)
        XCTAssertTrue(app.text("Work", in: app.element(AX.Mac.listHeader)).waitForExistence(timeout: 5),
                      "The chip selected Work in the sidebar")
        app.element(AX.Mac.sidebarAll).click()
        app.assertCount(3, of: AX.Library.card)
    }

    /// Renaming a tag to another tag's name asks to merge them; delete asks, and the recordings stay.
    @MainActor func testRenameWithMergeThenDeleteKeepsRecordings() {
        let app = launchLibrary()
        // Ideas (B) → "Work" (A, B): merged into Work, which keeps A and B, once each.
        app.contextMenu(on: app.sidebarTag(named: "Ideas"), choose: ["Rename…"])
        let field = app.dialogTextField(AX.Tags.renameField)
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Work")
        app.button(AX.Tags.renameSave, title: "Save").click()
        app.button(AX.Tags.mergeConfirm, title: "Merge").click()
        XCTAssertEqual(app.sidebarTagNames(), ["Personal", "Work"], "Ideas merged into Work")
        app.selectSidebarTag(named: "Work")
        app.assertCount(2, of: AX.Library.card)

        // Delete Work (confirmed): the tag goes, its recordings stay.
        app.contextMenu(on: app.sidebarTag(named: "Work"), choose: ["Delete…"])
        app.button(AX.Mac.tagDeleteConfirm, title: "Delete Tag").click()
        XCTAssertEqual(app.sidebarTagNames(), ["Personal"])
        app.assertCount(3, of: AX.Library.card)   // back to All Recordings, with all three
        XCTAssertFalse(app.element(AX.Library.cardTag(0, 0)).exists, "A has no tag left")

        // Delete Personal, then Cancel on a new one: nothing else changes.
        app.contextMenu(on: app.sidebarTag(named: "Personal"), choose: ["Delete…"])
        app.button(AX.Mac.tagDeleteCancel, title: "Cancel").click()
        XCTAssertEqual(app.sidebarTagNames(), ["Personal"], "Cancel keeps the tag")
    }

    /// Group by tag (the list header's toggle, and ⌃⌘G): sections by title with their counts, B under both Ideas and
    /// Work, then No tag; a header's Show Only This Tag; off again, the flat list.
    @MainActor func testGroupByTag() {
        let app = launchLibrary()
        app.waitFor(AX.Library.groupToggle).click()
        Wait.label(app.waitFor(AX.Library.section(0)), equals: "Ideas, 1 recording")
        Wait.label(app.waitFor(AX.Library.section(1)), equals: "Work, 2 recordings")
        Wait.label(app.waitFor(AX.Library.section(2)), equals: "No tag, 1 recording")
        XCTAssertFalse(app.element(AX.Library.section(3)).exists, "Personal holds nothing, so it has no section")
        // Ideas: B; Work: A, B; No tag: C. B shows twice.
        app.assertCount(4, of: AX.Library.card)

        // A section header's right-click offers Show Only This Tag (which turns grouping off by rule).
        app.contextMenu(on: app.element(AX.Library.section(1)), choose: ["Show Only This Tag"])
        app.assertCount(2, of: AX.Library.card)
        app.waitForGone(AX.Library.section(0))

        app.element(AX.Mac.sidebarAll).click()
        app.waitFor(AX.Library.section(0))
        app.typeKey("g", modifierFlags: [.command, .control])
        app.waitForGone(AX.Library.section(0))
        app.assertCount(3, of: AX.Library.card)
    }

    /// Tags… (⌘T) on a selected recording: the picker creates "Client X" and applies it at once, toggles an existing
    /// tag, and the transcript's tags line shows both.
    @MainActor func testTagPickerFromTheTagsCommand() {
        let app = launchLibrary()
        app.openTagPicker(fromCard: 2)
        // C has no tags: none is applied, in name order.
        // An option's label is the tag's name; its value is the count ("1 recording").
        Wait.check(app.waitFor(AX.Tags.option(0)), "Ideas first") { $0.label == "Ideas" }
        XCTAssertFalse(app.element(AX.Tags.option(0)).isSelected)

        let field = app.waitFor(AX.Tags.field)
        field.click()
        field.typeText("Client X")
        app.waitFor(AX.Tags.create).click()
        app.waitFor(AX.Transcript.tag(0))
        Wait.label(app.element(AX.Transcript.tag(0)), equals: "Tag, Client X")

        // An existing tag from the list: Personal.
        let field2 = app.waitFor(AX.Tags.field)
        field2.click()
        field2.typeKey("a", modifierFlags: .command)
        field2.typeText("Pers")
        let personal = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'tags.option.' AND label == 'Personal'")).firstMatch
        XCTAssertTrue(personal.waitForExistence(timeout: 5), "The picker offers Personal")
        personal.click()
        Wait.check(personal, "Personal applied") { $0.isSelected }
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.Tags.sheet)

        Wait.label(app.waitFor(AX.Transcript.tag(0)), equals: "Tag, Client X")
        Wait.label(app.waitFor(AX.Transcript.tag(1)), equals: "Tag, Personal")
        app.selectSidebarTag(named: "Client X")
        app.assertCount(1, of: AX.Library.card)
    }

    /// "Continue in background" folds the processing panel into the progress pill: on the Mac the transcript is the
    /// detail column itself, so there is nothing to go back from.
    @MainActor func testContinueInBackgroundCollapsesTheProcessingPanel() {
        let app = UITestApp.launch(seed: "processingHeld", script: "holdAtSeparating", route: "transcript:latest")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Processing.continueInBackground).click()
        app.waitForGone(AX.Processing.panel)
        app.waitFor(AX.Processing.collapsedPill)
        app.waitFor(AX.Transcript.screen)
        // The row reads processing while the panel is folded away.
        Wait.value(app.waitFor(AX.Library.cardStatus(0)), equals: "processing")
    }
    // MARK: Round 2: tag emoji (D2), collapsible sections (D3), the inline title from a row (D1)

    /// The emoji picker's selected option for a tag: Change Emoji… on its sidebar row opens it in a popover.
    @MainActor private func openEmojiPicker(_ app: XCUIApplication, tag name: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
        app.contextMenu(on: app.sidebarTag(named: name, file: file, line: line), choose: ["Change Emoji…"],
                        file: file, line: line)
        app.waitFor(AX.Tags.emojiPicker, file: file, line: line)
    }

    /// The identifiers of the emoji picker's selected options (none: Default).
    @MainActor private func selectedEmoji(_ app: XCUIApplication) -> [String] {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND isSelected == true", "tags.emojiPicker.option.")).allElementsBoundByIndex
            .map(\.identifier)
    }

    /// Sidebar tags read their titles (the emoji is drawn in the icon's place). Work starts on its own 💼, Personal on
    /// Default (it draws 🙂); Change Emoji… gives Personal 🏠, and Default takes it back.
    @MainActor func testChangeATagsEmojiFromTheSidebar() {
        let app = launchLibrary()
        XCTAssertEqual(app.sidebarTagNames(), ["Ideas", "Personal", "Work"], "Titles, sorted by title")
        openEmojiPicker(app, tag: "Work")
        Wait.check(app.element(AX.Tags.emojiOption(0)), "Work's 💼 is selected") { _ in
            self.selectedEmoji(app) == [AX.Tags.emojiOption(0)]
        }
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.Tags.emojiPicker)

        openEmojiPicker(app, tag: "Personal")
        Wait.check(app.waitFor(AX.Tags.emojiDefault), "Personal is on Default") { $0.isSelected }
        XCTAssertEqual(selectedEmoji(app), [], "No emoji of its own")
        app.waitFor(AX.Tags.emojiOption(31)).click()                      // 🏠
        app.waitForGone(AX.Tags.emojiPicker)
        XCTAssertEqual(app.sidebarTagNames(), ["Ideas", "Personal", "Work"], "The title and the order stay")

        openEmojiPicker(app, tag: "Personal")
        Wait.check(app.element(AX.Tags.emojiOption(31)), "Personal is 🏠 now") { _ in
            self.selectedEmoji(app) == [AX.Tags.emojiOption(31)]
        }
        XCTAssertFalse(app.element(AX.Tags.emojiDefault).isSelected)
        app.element(AX.Tags.emojiDefault).click()
        app.waitForGone(AX.Tags.emojiPicker)
        openEmojiPicker(app, tag: "Personal")
        Wait.check(app.waitFor(AX.Tags.emojiDefault), "Personal is on Default again") { $0.isSelected }
        app.typeKey(.escape, modifierFlags: [])
    }

    /// "+" makes a tag with its keyword emoji ("Garden" → 🌱, the last suggestion); Rename… edits the title and keeps
    /// the emoji.
    @MainActor func testANewTagGetsAnEmojiAndRenameKeepsIt() {
        let app = launchLibrary()
        app.waitFor(AX.Mac.sidebarNewTag).click()
        let name = app.dialogTextField(AX.Tags.renameField)
        name.click()
        name.typeText("Garden")
        app.button(AX.Tags.renameSave, title: "Create").click()
        XCTAssertEqual(app.sidebarTagNames(), ["Garden", "Ideas", "Personal", "Work"])
        openEmojiPicker(app, tag: "Garden")
        Wait.check(app.element(AX.Tags.emojiOption(87)), "Garden got 🌱") { _ in
            self.selectedEmoji(app) == [AX.Tags.emojiOption(87)]
        }
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.Tags.emojiPicker)

        app.contextMenu(on: app.sidebarTag(named: "Work"), choose: ["Rename…"])
        let field = app.dialogTextField(AX.Tags.renameField)
        Wait.check(field, "the field holds the title alone") { ($0.value as? String) == "Work" }
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Clients")
        app.button(AX.Tags.renameSave, title: "Save").click()
        XCTAssertEqual(app.sidebarTagNames(), ["Clients", "Garden", "Ideas", "Personal"])
        openEmojiPicker(app, tag: "Clients")
        Wait.check(app.element(AX.Tags.emojiOption(0)), "Clients keeps Work's 💼") { _ in
            self.selectedEmoji(app) == [AX.Tags.emojiOption(0)]
        }
        app.typeKey(.escape, modifierFlags: [])
    }

    /// "+" opens a popover with the new tag's emoji beside its name: a click on the emoji chooses another, which the
    /// tag is created with.
    @MainActor func testANewTagsEmojiIsChosenInThePopover() {
        let app = launchLibrary()
        app.waitFor(AX.Mac.sidebarNewTag).click()
        let name = app.waitFor(AX.Tags.renameField)
        Wait.check(name, "the name field takes the focus") { $0.hasKeyboardFocusValue }
        app.typeText("Zebra")
        app.waitFor(AX.Tags.createEmoji).click()
        app.waitFor(AX.Tags.emojiPicker)
        app.waitFor(AX.Tags.emojiOption(5)).click()
        app.waitForGone(AX.Tags.emojiPicker)
        app.button(AX.Tags.renameSave, title: "Create").click()
        XCTAssertEqual(app.sidebarTagNames(), ["Ideas", "Personal", "Work", "Zebra"])
        openEmojiPicker(app, tag: "Zebra")
        Wait.check(app.element(AX.Tags.emojiOption(5)), "Zebra has the chosen emoji") { _ in
            self.selectedEmoji(app) == [AX.Tags.emojiOption(5)]
        }
        app.typeKey(.escape, modifierFlags: [])
    }

    /// Grouped by tag, a click on a section header collapses its section and another expands it; the state is the
    /// header's value, collapsed rows take no index, and the arrow keys skip them.
    @MainActor func testCollapseAndExpandASection() {
        let app = launchLibrary()
        app.waitFor(AX.Library.groupToggle).click()
        let work = app.waitFor(AX.Library.section(1))
        Wait.label(work, equals: "Work, 2 recordings")
        Wait.value(work, equals: "Expanded")
        app.assertCount(4, of: AX.Library.card)

        work.click()
        Wait.value(work, equals: "Collapsed")
        app.assertCount(2, of: AX.Library.card)                           // Ideas: B; No tag: C
        Wait.label(app.element(AX.Library.section(2)), equals: "No tag, 1 recording")
        XCTAssertTrue(app.waitFor(AX.Library.groupToggle).exists, "Still grouped, still All Recordings")

        // ↓ from B (Ideas) goes to C (No tag), past the collapsed Work rows.
        app.openCard(0)
        app.waitFor(AX.Transcript.screen)
        app.element(AX.Mac.recordingList).click()
        app.typeKey(.downArrow, modifierFlags: [])
        Wait.check(app.element(AX.Library.card(1)), "C is selected") { $0.isSelected }

        work.click()
        Wait.value(work, equals: "Expanded")
        app.assertCount(4, of: AX.Library.card)
    }

    /// The collapsed sections are kept in this Mac's settings (`library.collapsedTagSections`, never synced) and a
    /// launch reads them back. Each UI-test launch has a fresh settings suite, so the second launch is handed what the
    /// first stored (the Work tag's id) in the launch arguments' defaults, read through the same `UserDefaults` call.
    @MainActor func testACollapsedSectionIsRememberedAcrossALaunch() {
        let first = launchLibrary()
        first.waitFor(AX.Library.groupToggle).click()
        let work = first.waitFor(AX.Library.section(1))
        work.click()
        Wait.value(work, equals: "Collapsed")
        first.terminate()

        let app = UITestApp.launch(seed: "library",
                                   extraArguments: ["-library.collapsedTagSections", "(F0000000-0000-4000-8000-000000000001)"])
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Library.groupToggle).click()
        Wait.value(app.waitFor(AX.Library.section(1)), equals: "Collapsed")
        Wait.value(app.element(AX.Library.section(0)), equals: "Expanded")
        app.assertCount(2, of: AX.Library.card)
    }

    /// A row's Rename… starts the inline title edit on its transcript (round 2, D1), with no alert.
    @MainActor func testRowRenameEditsTheTitleInPlace() {
        // Automatic summaries off: with them on, the fake model titles C at launch, so it is not found by its date.
        let app = launchLibrary(summaries: false)
        app.contextMenu(on: app.element(AX.Library.card(1)), choose: ["Rename…"])
        let field = app.waitFor(AX.Transcript.titleField)
        Wait.check(field, "the title field takes the focus") { $0.hasKeyboardFocusValue }
        XCTAssertFalse(app.element(AX.Transcript.Menu.renameField).exists, "No rename alert")
        app.typeText("Budget review")
        app.typeKey(.return, modifierFlags: [])
        Wait.check(field, "the new title") { ($0.value as? String) == "Budget review" }
        Wait.check(app.element(AX.Library.cardStatus(1)), "the row reads the new title") { $0.label.contains("Budget review") }
        // Return gave the keyboard focus back to the list: ↓ selects the next row (C), whose title the field shows.
        app.typeKey(.downArrow, modifierFlags: [])
        Wait.check(field, "↓ moved to C") { ($0.value as? String)?.contains("17 Nov") == true }
    }
}
