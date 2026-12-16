import XCTest

/// Tags end to end with the `library` seed, on the redesign's screens: home (Recordings) rows 0, 1, 2 are A, B and C,
/// newest first. A is tagged Work, B Work and Ideas, C has no tag, and Personal is on no recording. Tags show in display
/// order (by title): Ideas, Personal, Work. Work and Ideas carry their own emoji ("💼 Work", "💡 Ideas"), Personal has
/// none and draws its default; every label reads the title alone, so the emoji is checked in the emoji picker.
///
/// Ported by tranche 3.2b. The old Library's chip bar and its row tag chips are gone: a row's tags are read from its
/// VoiceOver summary (`home.row.<i>.status`, "…, tagged Ideas, Work."), the list of tags from Search's tag pills
/// (`search.tag.<i>`, "Tag, Work", every tag in display order), and filtering by a tag is Search's tag pill. The tag
/// picker opens from a row's leading swipe "Tags" (or its menu's Tags…); Manage tags from home's ⋯ menu.
final class TagsFlowTests: FlowTestCase {
    // MARK: Helpers

    @MainActor private func launchLibrary() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library")
        app.portBWaitForHome()
        app.waitFor(AX.Home.rowStatus(2), timeout: 20)
        return app
    }

    /// The first element whose identifier starts with `prefix` and whose label is `label`.
    @MainActor private func element(_ app: XCUIApplication, prefix: String, label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label == %@", prefix, label)).firstMatch
    }

    /// A row of the open tag picker by its tag's name (`tags.option.<i>`, label = the name).
    @MainActor private func option(_ app: XCUIApplication, _ name: String,
                                   file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = element(app, prefix: "tags.option.", label: name)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No tag “\(name)” in the picker", file: file, line: line)
        return row
    }

    /// The names the open picker lists, top to bottom (`tags.option.0`, `.1`, …).
    @MainActor private func optionNames(_ app: XCUIApplication) -> [String] {
        var names: [String] = []
        var i = 0
        while app.element(AX.Tags.option(i)).exists {
            names.append(app.element(AX.Tags.option(i)).label)
            i += 1
        }
        return names
    }

    /// Types a name into the picker's field.
    @MainActor private func type(_ text: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.waitFor(AX.Tags.field, file: file, line: line)
        field.press()
        field.typeText(text)
    }

    /// Closes the picker with Done.
    @MainActor private func done(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.Tags.done, file: file, line: line).press()
        app.waitForGone(AX.Tags.sheet, file: file, line: line)
    }

    /// Opens a picker row's swipe action ("Rename…" or "Delete…"), by its identifier or its title.
    @MainActor private func swipeAction(_ app: XCUIApplication, on row: XCUIElement, id: String, title: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        row.swipeLeft()
        let byID = app.buttons.matching(identifier: id).firstMatch
        let button = byID.waitForExistence(timeout: 2) ? byID : app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "The swipe offers \(title)", file: file, line: line)
        button.press()
    }

    /// The text field of the Rename tag alert (iOS does not carry a SwiftUI alert field's identifier into the tree).
    @MainActor private func renameField(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let byID = app.element(AX.Tags.renameField)
        if byID.waitForExistence(timeout: 2) { return byID }
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The Rename tag alert has a name field", file: file, line: line)
        return field
    }

    /// An alert's button: by identifier (iOS 27 exposes it twice, so by type), else by its title.
    @MainActor private func alertButton(_ app: XCUIApplication, _ id: String, title: String,
                                        file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let byID = app.buttons.matching(identifier: id).firstMatch
        if byID.waitForExistence(timeout: 2) { return byID }
        let byTitle = app.alerts.buttons[title].firstMatch
        XCTAssertTrue(byTitle.waitForExistence(timeout: 5), "No alert button \(title)", file: file, line: line)
        return byTitle
    }

    /// Renames a tag from the manage picker: replaces the prefilled name with `name` and saves.
    @MainActor private func rename(_ app: XCUIApplication, _ from: String, to name: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let row = option(app, from, file: file, line: line)
        let i = Int(row.identifier.replacingOccurrences(of: "tags.option.", with: "")) ?? 0
        swipeAction(app, on: row, id: AX.Tags.optionRename(i), title: "Rename…", file: file, line: line)
        XCTAssertTrue(app.alerts["Rename tag"].waitForExistence(timeout: 5), "The Rename tag alert", file: file, line: line)
        let field = renameField(app, file: file, line: line)
        Wait.until(field, "value == %@", from, timeout: 5, "The field is prefilled with the tag's name", file: file, line: line)
        field.press()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: from.count + 2) + name)
        Wait.until(field, "value == %@", name, timeout: 5, "The field reads \(name)", file: file, line: line)
        alertButton(app, AX.Tags.renameSave, title: "Save", file: file, line: line).press()
    }

    /// Suggested emoji by their `tags.emojiPicker.option.<i>` index (across `TagName.suggestions`, group by group).
    enum Emoji {
        static let briefcase = (index: 0, emoji: "💼")
        static let lightBulb = (index: 14, emoji: "💡")
        static let rocket = (index: 25, emoji: "🚀")
        static let smile = (index: 27, emoji: "🙂")
        static let house = (index: 31, emoji: "🏠")
    }

    /// Opens a picker row's emoji picker (its swipe action "Emoji…", pushed inside the tag sheet).
    @MainActor private func openEmojiPicker(_ app: XCUIApplication, for name: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
        let row = option(app, name, file: file, line: line)
        let i = Int(row.identifier.replacingOccurrences(of: "tags.option.", with: "")) ?? 0
        swipeAction(app, on: row, id: AX.Tags.optionEmoji(i), title: "Emoji…", file: file, line: line)
        app.waitFor(AX.Tags.emojiPicker, file: file, line: line)
    }

    /// Back from the emoji picker to the tags (its Done), without choosing.
    @MainActor private func closeEmojiPicker(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.Tags.emojiDone, file: file, line: line).press()
        app.waitForGone(AX.Tags.emojiPicker, file: file, line: line)
    }

    /// Chooses a suggested emoji in the open emoji picker; the picker goes back to the tags by itself.
    @MainActor private func choose(_ app: XCUIApplication, _ emoji: (index: Int, emoji: String),
                                   file: StaticString = #filePath, line: UInt = #line) {
        let cell = app.scrollTo(AX.Tags.emojiOption(emoji.index), file: file, line: line)
        XCTAssertEqual(cell.label, emoji.emoji, "Option \(emoji.index) is \(emoji.emoji)", file: file, line: line)
        cell.press()
        app.waitForGone(AX.Tags.emojiPicker, file: file, line: line)
    }

    /// The open emoji picker marks `selected` as the tag's emoji (nil: "Default"), and nothing else.
    @MainActor private func assertEmoji(_ app: XCUIApplication, selected: (index: Int, emoji: String)?,
                                        _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let defaultButton = app.waitFor(AX.Tags.emojiDefault, file: file, line: line)
        Wait.until(defaultButton, "isSelected == %@", NSNumber(value: selected == nil), timeout: 5,
                   "\(message): Default", file: file, line: line)
        let chosen = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND isSelected == true", "tags.emojiPicker.option.")).allElementsBoundByIndex
        XCTAssertEqual(chosen.map(\.identifier), selected.map { [AX.Tags.emojiOption($0.index)] } ?? [],
                       "\(message): the selected option", file: file, line: line)
        if let selected {
            Wait.label(app.element(AX.Tags.emojiOption(selected.index)), equals: "\(selected.emoji), selected",
                       file: file, line: line)
        }
    }

    /// Home row `i` carries exactly `tags` (at most two, in display order), read from its summary: "…, tagged Ideas,
    /// Work." (none: no "tagged" at all). Home must be on screen.
    @MainActor private func expectRowTags(_ app: XCUIApplication, row i: Int, _ tags: [String],
                                          file: StaticString = #filePath, line: UInt = #line) {
        let status = app.waitFor(AX.Home.rowStatus(i), file: file, line: line)
        if tags.isEmpty {
            Wait.until(status, "exists == true AND NOT (label CONTAINS %@)", ", tagged ", timeout: 10,
                       "Row \(i) has no tag", file: file, line: line)
        } else {
            precondition(tags.count <= 2, "A row reads out its first two tags only")
            Wait.label(status, contains: ", tagged " + tags.joined(separator: ", ") + ".", file: file, line: line)
        }
    }

    /// The Search tab's tag pills, left to right and top to bottom (their labels without "Tag, "). Opens the tab,
    /// clearing any chip first so the offers show.
    @MainActor private func searchTagNames(_ app: XCUIApplication, file: StaticString = #filePath,
                                           line: UInt = #line) -> [String] {
        openSearchOffers(app, file: file, line: line)
        var names: [String] = []
        var i = 0
        while app.element(AX.Search.tagItem(i)).waitForExistence(timeout: i == 0 ? 5 : 1) {
            let label = app.element(AX.Search.tagItem(i)).label
            names.append(label.hasPrefix("Tag, ") ? String(label.dropFirst("Tag, ".count)) : label)
            i += 1
        }
        return names
    }

    /// The Search tab with no chip on, showing its offers (Search keeps its chips while another tab is shown).
    @MainActor private func openSearchOffers(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.portBTab(AX.Tabs.search, file: file, line: line)
        let clear = app.element(AX.Search.clear)
        if clear.waitForExistence(timeout: 2) { clear.press() }
        app.waitFor(AX.Search.offers, file: file, line: line)
    }

    /// Search filtered by the tag `name` alone: its chip reads "Tag, name" and the results are `count` recordings (or
    /// Search's empty result for 0).
    @MainActor private func searchByTag(_ app: XCUIApplication, _ name: String, expect count: Int,
                                        file: StaticString = #filePath, line: UInt = #line) {
        openSearchOffers(app, file: file, line: line)
        app.portBSearchTag(name, file: file, line: line)
        Wait.label(app.waitFor(AX.Search.chip(0), file: file, line: line), equals: "Tag, \(name)", file: file, line: line)
        XCTAssertFalse(app.element(AX.Search.chip(1)).exists, "Only the tag's chip is on", file: file, line: line)
        if count == 0 {
            app.waitFor(AX.Search.empty, file: file, line: line)
            app.assertCount(0, of: AX.Search.result, file: file, line: line)
        } else {
            app.assertCount(count, of: AX.Search.result, file: file, line: line)
        }
    }

    // MARK: Tests

    /// "Create “Client X”" in the picker makes the tag and puts it on the recording at once (no Save): the row shows
    /// it, Search lists it among the tags, and its pill finds that recording alone.
    @MainActor func testCreateFromThePickerAppliesItToTheRowAtOnce() {
        let app = launchLibrary()
        let c = app.waitFor(AX.Home.rowTitle(2)).label
        expectRowTags(app, row: 2, [])
        app.portBOpenTagPicker(row: 2)
        XCTAssertTrue(app.navigationBars["Tags"].waitForExistence(timeout: 5), "The picker is in apply mode")
        XCTAssertFalse(app.element(AX.Tags.create).exists, "No create row before anything is typed")

        type("Client X", in: app)
        Wait.label(app.waitFor(AX.Tags.create), equals: "Create “Client X”")
        app.element(AX.Tags.create).press()

        // Created and applied: the field clears, the new tag is listed first with a checkmark and one recording.
        app.waitForGone(AX.Tags.create)
        let created = option(app, "Client X")
        XCTAssertEqual(created.identifier, AX.Tags.option(0), "A tag made here is listed first")
        Wait.until(created, "isSelected == true", timeout: 5, "Client X is applied")
        Wait.value(created, equals: "1 recording")
        done(app)

        expectRowTags(app, row: 2, ["Client X"])
        XCTAssertEqual(searchTagNames(app), ["Client X", "Ideas", "Personal", "Work"], "Search lists the new tag")
        searchByTag(app, "Client X", expect: 1)
        Wait.label(app.waitFor(AX.Search.resultTitle(0)), equals: c)
    }

    /// Picking an existing tag applies it at once, and picking it again takes it off.
    @MainActor func testPickAnExistingTag() {
        let app = launchLibrary()
        let c = app.waitFor(AX.Home.rowTitle(2)).label
        app.portBOpenTagPicker(row: 2)
        // Nothing applied to C, so every tag is in display order, each with its count.
        XCTAssertEqual(optionNames(app), ["Ideas", "Personal", "Work"])
        Wait.value(option(app, "Personal"), equals: "0 recordings")
        Wait.value(option(app, "Work"), equals: "2 recordings")
        XCTAssertFalse(option(app, "Personal").isSelected, "Personal is not on C yet")

        option(app, "Personal").press()
        Wait.until(option(app, "Personal"), "isSelected == true", timeout: 5, "Personal is applied")
        Wait.value(option(app, "Personal"), equals: "1 recording")
        // The order stays put while the picker is open, so the row does not move from under the finger.
        XCTAssertEqual(optionNames(app), ["Ideas", "Personal", "Work"])
        done(app)
        expectRowTags(app, row: 2, ["Personal"])
        searchByTag(app, "Personal", expect: 1)
        Wait.label(app.waitFor(AX.Search.resultTitle(0)), equals: c)
        // Every recording is still on home.
        app.portBOpenRecordings()
        app.assertCount(3, of: AX.Home.rowStatus)

        // Opened again, the applied tag comes first; a second tap takes it off.
        app.portBOpenTagPicker(row: 2)
        XCTAssertEqual(optionNames(app), ["Personal", "Ideas", "Work"], "Applied tags are listed first")
        option(app, "Personal").press()
        Wait.until(option(app, "Personal"), "isSelected == false", timeout: 5, "Personal is taken off")
        Wait.value(option(app, "Personal"), equals: "0 recordings")
        done(app)
        expectRowTags(app, row: 2, [])
    }

    /// Lost in the redesign: a home row's tag is drawn (the primary tag and "+N") but is not a control, so tapping it
    /// no longer filters the list by that tag (the old Library's row chips did, and selected the tag's chip in the
    /// bar). Filtering by a tag is Search's tag pill now: `testATagPillInSearchFilters`.
    @MainActor func testARowsTagChipFilters() throws {
        throw XCTSkip("Lost in the redesign: a home row's tag chip is not a control (it no longer filters by its tag)")
    }

    /// The rows read their tags; Search's tag pill shows that tag's recordings, its chip takes it off again, and a tag on
    /// no recording says so. (The old test's filtering, through Search's pills.)
    @MainActor func testATagPillInSearchFilters() {
        let app = launchLibrary()
        let a = app.waitFor(AX.Home.rowTitle(0)).label, b = app.waitFor(AX.Home.rowTitle(1)).label
        // B carries both of its tags, A only Work, in display order.
        expectRowTags(app, row: 1, ["Ideas", "Work"])
        expectRowTags(app, row: 0, ["Work"])

        searchByTag(app, "Work", expect: 2)
        XCTAssertEqual(Set([app.element(AX.Search.resultTitle(0)).label, app.element(AX.Search.resultTitle(1)).label]),
                       Set([a, b]), "Work holds A and B")

        // The chip takes the filter off: the offers again, the pill no longer selected.
        app.element(AX.Search.chip(0)).press()
        app.waitFor(AX.Search.offers)
        XCTAssertFalse(app.element(AX.Search.chip(0)).exists, "No chip is on")

        searchByTag(app, "Ideas", expect: 1)
        Wait.label(app.waitFor(AX.Search.resultTitle(0)), equals: b)

        // A tag on no recording says so.
        searchByTag(app, "Personal", expect: 0)
    }

    /// Lost in the redesign: home groups by time (Day, Week, Month, Year in the ⋯ menu), never by tag, so there is no
    /// group toggle, no section per tag and no "No tag" section; a recording under two tags has one row.
    @MainActor func testGroupToggleShowsSectionsWithARecordingUnderTwoTags() throws {
        throw XCTSkip("Lost in the redesign: home has no group-by-tag (sections per tag, \"No tag\", a row per tag)")
    }

    /// Lost in the redesign: with no sections per tag a recording has one row on home, so deleting it from "its second
    /// section" cannot happen (the confirmation sits on the swiped row: `home.deleteConfirm`).
    @MainActor func testGroupedDeleteFromTheSecondSectionAsksOnThatRow() throws {
        throw XCTSkip("Lost in the redesign: home has no group-by-tag, so no recording has a row in two sections")
    }

    /// Manage tags (home's ⋯ menu): a plain rename keeps the recordings; renaming into a taken name (any case) asks to
    /// merge, and Merge leaves one tag carrying the recordings of both. Rename… edits the title only: the emoji stays.
    @MainActor func testRenameWithMerge() {
        let app = launchLibrary()
        app.portBManageTags()
        XCTAssertTrue(app.navigationBars["Manage tags"].waitForExistence(timeout: 5), "The picker is in manage mode")
        XCTAssertEqual(optionNames(app), ["Ideas", "Personal", "Work"])
        Wait.value(option(app, "Ideas"), equals: "1 recording")
        Wait.value(option(app, "Personal"), equals: "0 recordings")

        // A plain rename: Work → Clients, still on its two recordings.
        rename(app, "Work", to: "Clients")
        Wait.value(option(app, "Clients"), equals: "2 recordings")
        XCTAssertFalse(element(app, prefix: "tags.option.", label: "Work").exists, "Work is now Clients")
        XCTAssertFalse(app.element(AX.Tags.mergeConfirm).exists, "A free name renames without asking")
        openEmojiPicker(app, for: "Clients")
        assertEmoji(app, selected: Emoji.briefcase, "Clients keeps Work's 💼")
        closeEmojiPicker(app)

        // Into a taken name, typed in another case: Ideas → "personal" asks first.
        rename(app, "Ideas", to: "personal")
        XCTAssertTrue(app.alerts["Merge with “Personal”?"].waitForExistence(timeout: 5), "Asks to merge into Personal")
        // The alerts name the tags in full, emoji included.
        let message = app.alerts.staticTexts["Recordings tagged 💡 Ideas will be tagged Personal instead."]
        XCTAssertTrue(message.exists, "The merge question says what happens")
        alertButton(app, AX.Tags.mergeConfirm, title: "Merge").press()

        // One Personal (its own name kept) with Ideas' recording; Ideas is gone.
        Wait.check(app.element(AX.Tags.sheet), "Ideas merged into Personal") { _ in
            self.optionNames(app) == ["Clients", "Personal"]
        }
        Wait.value(option(app, "Personal"), equals: "1 recording")
        Wait.value(option(app, "Clients"), equals: "2 recordings")
        done(app)

        expectRowTags(app, row: 1, ["Clients", "Personal"])    // B keeps both, renamed
        XCTAssertEqual(searchTagNames(app), ["Clients", "Personal"])
        searchByTag(app, "Personal", expect: 1)
    }

    /// Deleting a tag asks first, takes it off its recordings and keeps the recordings. A Search filtered by the tag
    /// loses that chip (the old Library went back to All).
    @MainActor func testDeleteKeepsRecordings() {
        let app = launchLibrary()
        searchByTag(app, "Work", expect: 2)

        app.portBOpenRecordings()
        app.portBManageTags()
        let work = option(app, "Work")
        let i = Int(work.identifier.replacingOccurrences(of: "tags.option.", with: "")) ?? 0
        swipeAction(app, on: work, id: AX.Tags.optionDelete(i), title: "Delete…")
        XCTAssertTrue(app.alerts["Delete the tag “💼 Work”?"].waitForExistence(timeout: 5), "Asks before deleting")
        XCTAssertTrue(app.alerts.staticTexts["It comes off 2 recordings. The recordings stay."].exists,
                      "The question says the recordings stay")
        alertButton(app, AX.Tags.deleteConfirm, title: "Delete Tag").press()
        Wait.check(app.element(AX.Tags.sheet), "Work is gone from the list") { _ in
            self.optionNames(app) == ["Ideas", "Personal"]
        }
        done(app)

        // Every recording still here; A has no tag now, B only Ideas.
        app.assertCount(3, of: AX.Home.rowStatus)
        expectRowTags(app, row: 0, [])      // A lost its only tag
        expectRowTags(app, row: 1, ["Ideas"])
        expectRowTags(app, row: 2, [])

        // Search dropped the Work chip by itself and shows its offers, without Work.
        app.portBTab(AX.Tabs.search)
        app.waitFor(AX.Search.offers)
        XCTAssertFalse(app.element(AX.Search.chip(0)).exists, "The deleted tag's chip is gone")
        XCTAssertEqual(searchTagNames(app), ["Ideas", "Personal"])
    }

    /// "Add tag" in the transcript header opens the picker for that recording; the new chip shows in the header and
    /// on the recording's home row.
    @MainActor func testAddATagFromTheTranscriptHeader() {
        let app = launchLibrary()
        app.portBOpenRow(2)
        app.waitFor(AX.Transcript.tags)
        XCTAssertFalse(app.element(AX.Transcript.tag(0)).exists, "C has no tag")

        app.waitFor(AX.Transcript.addTag).press()
        app.waitFor(AX.Tags.sheet)
        type("Client X", in: app)
        app.waitFor(AX.Tags.create).press()
        Wait.until(option(app, "Client X"), "isSelected == true", timeout: 5, "Client X is applied")
        done(app)

        Wait.label(app.waitFor(AX.Transcript.tag(0)), equals: "Tag, Client X")
        XCTAssertFalse(app.element(AX.Transcript.tag(1)).exists)

        app.goBack()
        app.waitFor(AX.Home.screen)
        expectRowTags(app, row: 2, ["Client X"])
    }

    /// Lost in the redesign: the transcript's tag chip (and its "Show recordings tagged …") calls
    /// `Router.showLibrary(tag:)`, which on the iPhone empties the path and sets `libraryTagRequest`, read only by the
    /// old `LibraryView`: under the tab shell it goes back to home, unfiltered. The old test then expected the Library
    /// filtered by the tag (its chip selected, one row, tagged Client X). Proposed: open Search with the tag's chip on.
    @MainActor func testATranscriptTagChipShowsThatTagsRecordings() throws {
        throw XCTSkip("Lost in the redesign: the transcript's tag chip goes back to home unfiltered (no tag filter there)")
    }

    /// A tag name is cut at 40 characters as it is typed, so the tag made is the first 40.
    @MainActor func testATagNameIsCutAt40Characters() {
        let app = launchLibrary()
        app.portBOpenTagPicker(row: 2)
        let long = "Alpha Bravo Charlie Delta Echo Foxtrot Golf Hotel"     // 49 characters
        let cut = String(long.prefix(40))                                   // "… Foxtrot G"
        XCTAssertEqual(cut.count, 40)
        type(long, in: app)
        Wait.until(app.element(AX.Tags.field), "value == %@", cut, timeout: 5, "The field stops at 40 characters")
        Wait.label(app.waitFor(AX.Tags.create), equals: "Create “\(cut)”")
        app.element(AX.Tags.create).press()
        Wait.until(option(app, cut), "isSelected == true", timeout: 5, "The 40-character tag is applied")
        done(app)
        expectRowTags(app, row: 2, [cut])
        let names = searchTagNames(app)
        XCTAssertTrue(names.contains(cut), "Search lists the 40-character tag: \(names)")
    }

    // MARK: Round 2: tag emoji (D2) and collapsible sections (D3)

    /// A new tag shows the emoji it will get on the create row (a keyword suggestion for "Garden"); choosing another in
    /// the emoji picker (pushed inside the sheet) changes it before the tag is made, and the tag keeps it.
    @MainActor func testCreateATagWithAChosenEmoji() {
        let app = launchLibrary()
        app.portBOpenTagPicker(row: 2)
        type("Garden", in: app)
        Wait.label(app.waitFor(AX.Tags.create), equals: "Create “Garden”")
        let emoji = app.waitFor(AX.Tags.createEmoji)
        Wait.label(emoji, equals: "Emoji, 🌱")      // the keyword suggestion
        emoji.press()
        app.waitFor(AX.Tags.emojiPicker)
        XCTAssertTrue(app.navigationBars["Emoji"].waitForExistence(timeout: 5), "The emoji picker is pushed in the sheet")
        choose(app, Emoji.rocket)
        Wait.label(app.waitFor(AX.Tags.createEmoji), equals: "Emoji, 🚀")
        Wait.label(app.element(AX.Tags.create), equals: "Create “Garden”")   // the name is kept
        app.element(AX.Tags.create).press()

        // Made and applied with that emoji; the labels read the title.
        let created = option(app, "Garden")
        Wait.until(created, "isSelected == true", timeout: 5, "Garden is applied")
        openEmojiPicker(app, for: "Garden")
        assertEmoji(app, selected: Emoji.rocket, "Garden was made with 🚀")
        closeEmojiPicker(app)
        done(app)
        expectRowTags(app, row: 2, ["Garden"])
        XCTAssertEqual(searchTagNames(app), ["Garden", "Ideas", "Personal", "Work"], "Sorted by title, not by emoji")
    }

    /// A tag can be given a new emoji from its row (swipe "Emoji…"), and "Default" takes it back to the default.
    /// Personal has no emoji of its own, so it starts on Default (it draws its default emoji, 🙂); Work and Ideas start on
    /// their own.
    @MainActor func testGiveATagANewEmojiAndBackToDefault() {
        let app = launchLibrary()
        app.portBManageTags()
        XCTAssertTrue(app.navigationBars["Manage tags"].waitForExistence(timeout: 5), "The picker is in manage mode")
        XCTAssertEqual(optionNames(app), ["Ideas", "Personal", "Work"], "Titles only, sorted by title")
        openEmojiPicker(app, for: "Work")
        assertEmoji(app, selected: Emoji.briefcase, "Work's own emoji")
        closeEmojiPicker(app)
        openEmojiPicker(app, for: "Ideas")
        assertEmoji(app, selected: Emoji.lightBulb, "Ideas' own emoji")
        closeEmojiPicker(app)

        openEmojiPicker(app, for: "Personal")
        assertEmoji(app, selected: nil, "A plain tag draws its default")
        // The default (🙂) is drawn, not stored as the tag's own emoji.
        Wait.label(app.element(AX.Tags.emojiOption(Emoji.smile.index)), equals: Emoji.smile.emoji)
        choose(app, Emoji.house)

        // The name and the order stay; the emoji is the tag's own now.
        XCTAssertEqual(optionNames(app), ["Ideas", "Personal", "Work"])
        Wait.value(option(app, "Personal"), equals: "0 recordings")
        openEmojiPicker(app, for: "Personal")
        assertEmoji(app, selected: Emoji.house, "Personal is 🏠 now")
        app.waitFor(AX.Tags.emojiDefault).press()
        app.waitForGone(AX.Tags.emojiPicker)
        openEmojiPicker(app, for: "Personal")
        assertEmoji(app, selected: nil, "Default again")
        closeEmojiPicker(app)
        done(app)
        XCTAssertEqual(searchTagNames(app), ["Ideas", "Personal", "Work"])
    }

    /// Lost in the redesign: home has no sections per tag, so none collapses (the old test collapsed Work and No tag,
    /// kept them collapsed across a transcript, flat and grouped again, and expanded them with their rows back).
    @MainActor func testCollapseAndExpandASection() throws {
        throw XCTSkip("Lost in the redesign: home has no tag sections to collapse")
    }

    /// Lost in the redesign: the collapsed tag sections (`library.collapsedTagSections`) are read only by the old
    /// Library; home has no tag sections. The write stays covered by `CollapsedTagSectionsTests` (kit).
    @MainActor func testACollapsedSectionIsRememberedAcrossALaunch() throws {
        throw XCTSkip("Lost in the redesign: home has no tag sections, so none is remembered collapsed")
    }
}
