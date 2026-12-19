import XCTest

/// The Mac's recordings with the `library` seed, on the home of 2026-12-16 (`home-timeline.md` "Mac home as built";
/// ported in tranche 3.3a): recordings A (newest, tagged Work), B (tagged Work and Ideas) and C (untagged, with an
/// unnamed Speaker 2; its text holds "Morning"); the tags "💡 Ideas", "Personal" (no emoji of its own, on no recording;
/// it draws 🙂) and "💼 Work". The timeline: "Today" rows 0 = A, 1 = B; "Yesterday" row 2 = C.
///
/// The row menu, Find and the header's search, ⌫ with its confirmation, tags through the header's Tag ▾ menu and
/// Manage Tags (new, rename with merge, change emoji, delete; no Favourites), and Tags… on ⌘T. The sidebar, its tag
/// rows, Group by tag and its collapsible sections went with the redesign (the timeline's relative date headings), so
/// their tests went too.
final class MacLibraryTests: FlowTestCase {
    /// `summaries` off: an untitled recording then shows its date, not an automatic title made at launch (F2).
    @MainActor private func launchLibrary(summaries: Bool = true) -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", extraEnvironment: summaries ? [:] : ["TRANSCRIBE_SUMMARIES": "off"])
        app.waitFor(AX.MacHome.screen, timeout: 20)
        app.waitFor(AX.Home.row(2), timeout: 20)
        return app
    }

    /// The Manage Tags sheet's names in order (`tags.option.<i>`, each labelled with the tag's title).
    @MainActor private func manageTagNames(_ app: XCUIApplication) -> [String] {
        var names: [String] = []
        for i in 0..<40 {
            let option = app.element(AX.Tags.option(i))
            guard option.exists else { break }
            names.append(option.label)
        }
        return names
    }

    /// The Manage Tags sheet's option for the tag with this title.
    @MainActor private func manageTagOption(_ app: XCUIApplication, named name: String,
                                            file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let option = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier MATCHES %@ AND label == %@", "tags\\.option\\.[0-9]+", name)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "Manage Tags has no “\(name)”", file: file, line: line)
        return option
    }

    /// Creates a tag in the open Manage Tags sheet: its name in the field, then "Create “…”".
    @MainActor private func createTag(_ app: XCUIApplication, _ name: String,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let field = app.waitFor(AX.Tags.field, file: file, line: line)
        field.click()
        field.typeText(name)
        app.waitFor(AX.Tags.create, file: file, line: line).click()
        _ = manageTagOption(app, named: name, file: file, line: line)
    }

    /// Closes the Manage Tags sheet with its Done.
    @MainActor private func closeManageTags(_ app: XCUIApplication) {
        app.waitFor(AX.Tags.done).click()
        app.waitForGone(AX.Tags.sheet)
    }

    /// First launch on this Mac (`firstRun`, 20 s setup at demo speed): with nothing recorded, the Now card says setup
    /// is under way above the timeline's empty state, then it goes once setup is done. The Mac never pauses setup.
    @MainActor func testFirstRunShowsTheSetupCard() {
        let app = UITestApp.launch(seed: "firstRun", speed: "demo")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        // An empty library shows the full setup card (`ModelsCard`, `library.setup.*`) above the empty timeline; the
        // Now card shows setup only once there are recordings (`home-timeline.md` "The Now card").
        let headline = app.waitFor(AX.Setup.id(AX.Setup.library, .headline), timeout: 10)
        Wait.label(headline, contains: "Getting ready on this Mac")
        Wait.label(app.waitFor(AX.Setup.id(AX.Setup.library, .recordNote)), contains: "You can record now")
        XCTAssertFalse(app.element(AX.NowCard.card).exists, "No Now card for setup in an empty library")
        Wait.value(app.macState(AX.MacHome.timelineEmpty), equals: "empty")
        app.waitForGone(AX.Setup.id(AX.Setup.library, .headline), timeout: 35)
        Wait.value(app.macState(AX.MacHome.timelineEmpty), equals: "empty")
    }

    /// Favourites are gone (round 2, D7): no row menu item, even for B, whose seed still has `isFavourite` set (the
    /// field keeps syncing for older devices), and nothing in the menu bar.
    @MainActor func testNoFavourites() {
        let app = launchLibrary()
        XCTAssertFalse(app.staticTexts["Favourites"].exists, "No Favourites anywhere in the window")
        app.waitFor(AX.Home.rowTitle(1)).rightClick()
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
        XCTAssertFalse(app.element(RetiredAX.sidebarUnnamed).exists, "No Unnamed filter")
        for i in 0..<3 {
            app.waitForHomeRowFinished(i, timeout: 10)
            XCTAssertFalse(app.element(RetiredAX.cardNameLink(i)).exists, "Row \(i) offers no Name link")
        }
        // C (row 2) has an unnamed Speaker 2 and still counts as an ordinary finished row.
        Wait.value(app.element(AX.Home.rowStatus(2)), in: ["ready", "new"])
    }

    @MainActor func testSearchNarrowsTheList() {
        let app = launchLibrary()
        let field = app.element(AX.MacHome.search)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The search field is in the header")
        // Find (⌘F) focuses the field while no transcript has focus.
        app.shortcut("f")
        Wait.check(field, "the search field to take focus") { $0.hasKeyboardFocusValue }
        app.typeText("Morning")
        app.assertCount(1, of: AX.Home.row)
        field.typeText("zzz")
        Wait.value(app.macState(AX.MacHome.timelineEmpty), equals: "noResults")
        app.assertCount(0, of: AX.Home.row)
        // Clearing the words brings every row back.
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        app.assertCount(3, of: AX.Home.row)

        // Search also finds a tag's name: only B carries Ideas, and no transcript says "ideas".
        field.click()
        field.typeText("Ideas")
        app.assertCount(1, of: AX.Home.row)
        app.waitFor(AX.MacHome.searchClear).click()
        app.assertCount(3, of: AX.Home.row)
    }

    @MainActor func testDeleteKeyAsksThenDeletes() {
        let app = launchLibrary()
        app.openHomeRow(1)
        app.waitFor(AX.Transcript.screen)
        // ⌫ is the timeline's: give it the keyboard focus again with a click on the selected row.
        app.waitFor(AX.Home.rowTitle(1)).click()

        app.typeKey(.delete, modifierFlags: [])
        app.button(AX.MacHome.deleteConfirm, title: "Delete").click()
        app.assertCount(2, of: AX.Home.row)
        // The deleted recording was selected: the pane is empty again.
        app.waitFor(AX.MacHome.detailEmpty)
    }

    // MARK: Tags

    /// Tag ▾ filters the timeline (Work: A and B) and the menu names the choice; a tag on no recording finds nothing
    /// and says what was searched; a tag made in Manage Tags joins the menu in name order; a row's Tags… applies a tag
    /// at once.
    @MainActor func testTagAndTagFilter() {
        let app = launchLibrary()
        app.selectSidebarTag(named: "Work")
        app.assertCount(2, of: AX.Home.row)
        Wait.value(app.element(AX.MacHome.menu("tag")), equals: "💼 Work")
        app.selectSidebarTag(named: "Work")                               // off again
        app.assertCount(3, of: AX.Home.row)

        app.selectSidebarTag(named: "Personal")
        Wait.value(app.macState(AX.MacHome.timelineEmpty), equals: "noResults")
        let line = app.element(AX.MacHome.timelineEmpty).descendants(matching: .any).matching(NSPredicate(
            format: "(label BEGINSWITH %@ OR value BEGINSWITH %@) AND (label CONTAINS %@ OR value CONTAINS %@)",
            "Nothing found for", "Nothing found for", "Personal", "Personal")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5), "The empty timeline names the tag")
        app.assertCount(0, of: AX.Home.row)
        app.waitFor(AX.MacHome.searchClear).click()
        app.assertCount(3, of: AX.Home.row)

        // Manage Tags…: a new tag, in name order.
        app.openManageTags()
        createTag(app, "Client X")
        XCTAssertEqual(manageTagNames(app), ["Client X", "Ideas", "Personal", "Work"], "Tags sort by name")
        closeManageTags(app)
        XCTAssertEqual(app.sidebarTagNames(), ["Client X", "Ideas", "Personal", "Work"], "Tag ▾ lists it too")

        // A row's Tags… applies a tag at once (C, row 2, had none).
        app.contextMenu(on: app.waitFor(AX.Home.rowTitle(2)), choose: ["Tags…"])
        app.waitFor(AX.Tags.sheet)
        manageTagOption(app, named: "Client X").click()
        Wait.check(manageTagOption(app, named: "Client X"), "Client X applied") { $0.isSelected }
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.Tags.sheet)
        Wait.label(app.waitFor(AX.Home.rowTags(2)), contains: "Client X")
        app.selectSidebarTag(named: "Client X")
        app.assertCount(1, of: AX.Home.row)
    }

    /// Renaming a tag to another tag's name asks to merge them; delete asks, and the recordings stay.
    @MainActor func testRenameWithMergeThenDeleteKeepsRecordings() {
        let app = launchLibrary()
        // Ideas (B) → "Work" (A, B): merged into Work, which keeps A and B, once each.
        app.openManageTags()
        app.contextMenu(on: manageTagOption(app, named: "Ideas"), choose: ["Rename…"])
        let field = app.dialogTextField(AX.Tags.renameField)
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Work")
        app.button(AX.Tags.renameSave, title: "Save").click()
        app.button(AX.Tags.mergeConfirm, title: "Merge").click()
        Wait.check(app.waitFor(AX.Tags.option(0)), "Ideas merged into Work") { _ in
            self.manageTagNames(app) == ["Personal", "Work"]
        }
        closeManageTags(app)
        app.selectSidebarTag(named: "Work")
        app.assertCount(2, of: AX.Home.row)

        // Delete Work (confirmed): the tag goes, its recordings stay, and the filter on it goes with it.
        app.openManageTags()
        app.contextMenu(on: manageTagOption(app, named: "Work"), choose: ["Delete…"])
        app.button(AX.Tags.deleteConfirm, title: "Delete Tag").click()
        Wait.check(app.waitFor(AX.Tags.option(0)), "Work deleted") { _ in self.manageTagNames(app) == ["Personal"] }
        closeManageTags(app)
        app.assertCount(3, of: AX.Home.row)   // the filter went with the tag: all three
        // The scope bar shows only while searching (glass build of 2026-12-19): the field's focus brings it back.
        app.showSearchScopeBar()
        Wait.value(app.element(AX.MacHome.menu("tag")), equals: "None")
        XCTAssertFalse(app.element(AX.Home.rowTags(0)).exists, "A has no tag left")

        // Delete Personal, then Cancel: nothing changes.
        app.openManageTags()
        app.contextMenu(on: manageTagOption(app, named: "Personal"), choose: ["Delete…"])
        app.button(nil, title: "Cancel").click()
        XCTAssertEqual(manageTagNames(app), ["Personal"], "Cancel keeps the tag")
        closeManageTags(app)
    }

    /// Tags… (⌘T) on a selected recording: the picker creates "Client X" and applies it at once, toggles an existing
    /// tag, and the transcript's tags line shows both.
    @MainActor func testTagPickerFromTheTagsCommand() {
        let app = launchLibrary()
        app.openHomeRow(2)
        app.waitFor(AX.Transcript.screen)
        app.typeKey("t", modifierFlags: .command)
        app.waitFor(AX.Tags.sheet)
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
        app.assertCount(1, of: AX.Home.row)
    }

    /// Hide folds the processing card into the progress pill: on the Mac the transcript is the pane itself, so there
    /// is nothing to go back from ("Continue in background" is iPhone-only on the new layout).
    @MainActor func testContinueInBackgroundCollapsesTheProcessingPanel() {
        let app = UITestApp.launch(seed: "processingHeld", script: "holdAtSeparating", route: "transcript:latest")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        XCTAssertFalse(app.element(AX.Processing.continueInBackground).exists, "No leave button in the Mac's pane")
        app.waitFor(AX.Processing.showTranscript).click()
        app.waitForGone(AX.Processing.card)
        app.waitFor(AX.Processing.pill)
        app.waitFor(AX.Transcript.screen)
        // The row reads processing while the card is folded away.
        Wait.value(app.waitFor(AX.Home.rowStatus(0)), equals: "processing")
    }

    // MARK: Round 2: tag emoji (D2), the inline title from a row (D1)

    /// The emoji picker's selected option for a tag: Change Emoji… on its Manage Tags row opens it in the sheet.
    @MainActor private func openEmojiPicker(_ app: XCUIApplication, tag name: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
        app.contextMenu(on: manageTagOption(app, named: name, file: file, line: line), choose: ["Change Emoji…"],
                        file: file, line: line)
        app.waitFor(AX.Tags.emojiPicker, file: file, line: line)
    }

    /// Scrolls the emoji picker's grid down until option `index` is drawn. The grid is lazy: an option far down (87 is
    /// 🌱, in the last groups) is not in the tree until scrolled to, and macOS XCUITest never scrolls by itself. In the
    /// test, not the app: a scroll to the chosen emoji on opening broke the iPhone's emoji test (G4).
    @MainActor private func scrollEmojiPicker(_ app: XCUIApplication, toShow index: Int,
                                              file: StaticString = #filePath, line: UInt = #line) {
        let option = app.element(AX.Tags.emojiOption(index))
        let picker = app.waitFor(AX.Tags.emojiPicker, file: file, line: line)
        for _ in 0..<20 where !option.exists {
            picker.scroll(byDeltaX: 0, deltaY: -100)
        }
        XCTAssertTrue(option.waitForExistence(timeout: 2), "Emoji option \(index) never drawn", file: file, line: line)
    }

    /// The identifiers of the emoji picker's selected options (none: Default).
    @MainActor private func selectedEmoji(_ app: XCUIApplication) -> [String] {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND isSelected == true", "tags.emojiPicker.option.")).allElementsBoundByIndex
            .map(\.identifier)
    }

    /// Tags read their titles (the emoji is drawn beside them). Work starts on its own 💼, Personal on Default (it
    /// draws 🙂); Change Emoji… gives Personal 🏠, and Default takes it back.
    @MainActor func testChangeATagsEmojiFromTheSidebar() {
        let app = launchLibrary()
        XCTAssertEqual(app.sidebarTagNames(), ["Ideas", "Personal", "Work"], "Titles, sorted by title")
        app.openManageTags()
        XCTAssertEqual(manageTagNames(app), ["Ideas", "Personal", "Work"], "Titles, sorted by title")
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
        XCTAssertEqual(manageTagNames(app), ["Ideas", "Personal", "Work"], "The title and the order stay")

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

    /// A new tag gets its keyword emoji ("Garden" → 🌱, the last suggestion); Rename… edits the title and keeps the
    /// emoji.
    @MainActor func testANewTagGetsAnEmojiAndRenameKeepsIt() {
        let app = launchLibrary()
        app.openManageTags()
        createTag(app, "Garden")
        XCTAssertEqual(manageTagNames(app), ["Garden", "Ideas", "Personal", "Work"])
        openEmojiPicker(app, tag: "Garden")
        scrollEmojiPicker(app, toShow: 87)
        Wait.check(app.element(AX.Tags.emojiOption(87)), "Garden got 🌱") { _ in
            self.selectedEmoji(app) == [AX.Tags.emojiOption(87)]
        }
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.Tags.emojiPicker)

        app.contextMenu(on: manageTagOption(app, named: "Work"), choose: ["Rename…"])
        let field = app.dialogTextField(AX.Tags.renameField)
        Wait.check(field, "the field holds the title alone") { ($0.value as? String) == "Work" }
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Clients")
        app.button(AX.Tags.renameSave, title: "Save").click()
        Wait.check(app.waitFor(AX.Tags.option(0)), "Work renamed") { _ in
            self.manageTagNames(app) == ["Clients", "Garden", "Ideas", "Personal"]
        }
        openEmojiPicker(app, tag: "Clients")
        Wait.check(app.element(AX.Tags.emojiOption(0)), "Clients keeps Work's 💼") { _ in
            self.selectedEmoji(app) == [AX.Tags.emojiOption(0)]
        }
        app.typeKey(.escape, modifierFlags: [])
    }

    /// The create row has the new tag's emoji beside its name: a click on the emoji chooses another, which the tag is
    /// created with.
    @MainActor func testANewTagsEmojiIsChosenInThePopover() {
        let app = launchLibrary()
        app.openManageTags()
        let name = app.waitFor(AX.Tags.field)
        Wait.check(name, "the name field takes the focus") { $0.hasKeyboardFocusValue }
        app.typeText("Zebra")
        app.waitFor(AX.Tags.createEmoji).click()
        app.waitFor(AX.Tags.emojiPicker)
        app.waitFor(AX.Tags.emojiOption(5)).click()
        app.waitForGone(AX.Tags.emojiPicker)
        app.waitFor(AX.Tags.create).click()
        Wait.check(app.waitFor(AX.Tags.option(0)), "Zebra created") { _ in
            self.manageTagNames(app) == ["Ideas", "Personal", "Work", "Zebra"]
        }
        openEmojiPicker(app, tag: "Zebra")
        Wait.check(app.element(AX.Tags.emojiOption(5)), "Zebra has the chosen emoji") { _ in
            self.selectedEmoji(app) == [AX.Tags.emojiOption(5)]
        }
        app.typeKey(.escape, modifierFlags: [])
    }

    /// A row's Rename… starts the inline title edit on its transcript (round 2, D1), with no alert.
    @MainActor func testRowRenameEditsTheTitleInPlace() {
        // Automatic summaries off: with them on, the fake model titles C at launch, so it is not found by its date.
        let app = launchLibrary(summaries: false)
        app.contextMenu(on: app.waitFor(AX.Home.rowTitle(1)), choose: ["Rename…"])
        let field = app.waitFor(AX.Transcript.titleField)
        Wait.check(field, "the title field takes the focus") { $0.hasKeyboardFocusValue }
        XCTAssertFalse(app.element(AX.Transcript.Menu.renameField).exists, "No rename alert")
        app.typeText("Budget review")
        app.typeKey(.return, modifierFlags: [])
        // The field is the title again once Return commits it (`TranscriptHeadline`).
        app.waitForGone(AX.Transcript.titleField)
        Wait.check(app.waitFor(AX.Transcript.title), "the new title") { $0.label == "Budget review" }
        Wait.label(app.element(AX.Home.rowTitle(1)), equals: "Budget review")
        // Return gave the keyboard focus back to the list: ↓ selects the next row (C), whose title shows its date.
        app.typeKey(.downArrow, modifierFlags: [])
        Wait.check(app.element(AX.Transcript.title), "↓ moved to C") { $0.label.contains("17 Nov") }
    }
}
