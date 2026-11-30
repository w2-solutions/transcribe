import XCTest

/// Tags end to end (redesign §2.1.3, §2.1.4, §2.4, §4.4) with the `library` seed: A (card 0) is tagged Work, B
/// (card 1) Work and Ideas, C (card 2) has no tag, and Personal is on no recording. Tags show in display order (by
/// title): Ideas, Personal, Work. Round 2 (D2): Work and Ideas carry their own emoji ("💼 Work", "💡 Ideas"), Personal has
/// none and draws its default; every label reads the title alone, so the emoji is checked in the emoji picker.
final class TagsFlowTests: FlowTestCase {
    // MARK: Helpers

    @MainActor private func launchLibrary() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.card(2), timeout: 20)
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

    /// The chip bar's tag chips, left to right.
    @MainActor private func chipNames(_ app: XCUIApplication) -> [String] {
        var names: [String] = []
        var i = 0
        while app.element(AX.Library.tagFilter(i)).exists {
            names.append(app.element(AX.Library.tagFilter(i)).label)
            i += 1
        }
        return names
    }

    /// The tag chips on a Library row, as their VoiceOver labels ("Filter by tag Work").
    @MainActor private func rowTags(_ app: XCUIApplication, card i: Int) -> [String] {
        var labels: [String] = []
        var j = 0
        while app.element(AX.Library.cardTag(i, j)).exists {
            labels.append(app.element(AX.Library.cardTag(i, j)).label)
            j += 1
        }
        return labels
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

    /// Opens the title menu (the inline navigation title "Recordings") and chooses Manage tags….
    @MainActor private func openManageTags(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.openLibraryTitleMenu(file: file, line: line)
        let byID = app.element(AX.Library.TitleMenu.manageTags)
        let item = byID.waitForExistence(timeout: 3) ? byID : app.buttons["Manage tags…"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The title menu offers Manage tags…", file: file, line: line)
        item.press()
        app.waitFor(AX.Tags.sheet, file: file, line: line)
        XCTAssertTrue(app.navigationBars["Manage tags"].waitForExistence(timeout: 5), "The picker is in manage mode",
                      file: file, line: line)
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

    // MARK: Tests

    /// "Create “Client X”" in the picker makes the tag and puts it on the recording at once (no Save): the row shows
    /// it, the chip bar gains it, and it filters to that recording.
    @MainActor func testCreateFromThePickerAppliesItToTheRowAtOnce() {
        let app = launchLibrary()
        XCTAssertEqual(rowTags(app, card: 2), [], "C has no tag")
        app.openTagPicker(fromCard: 2)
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

        Wait.check(app.element(AX.Library.cardTag(2, 0)), "C shows Client X") { _ in
            self.rowTags(app, card: 2) == ["Filter by tag Client X"]
        }
        XCTAssertEqual(chipNames(app), ["Client X", "Ideas", "Personal", "Work"], "The chip bar lists the new tag")
        app.selectTagFilter(named: "Client X")
        app.assertCount(1, of: AX.Library.card)
        XCTAssertEqual(rowTags(app, card: 0), ["Filter by tag Client X"])
    }

    /// Picking an existing tag applies it at once, and picking it again takes it off.
    @MainActor func testPickAnExistingTag() {
        let app = launchLibrary()
        app.openTagPicker(fromCard: 2)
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
        Wait.check(app.element(AX.Library.cardTag(2, 0)), "C shows Personal") { _ in
            self.rowTags(app, card: 2) == ["Filter by tag Personal"]
        }
        app.selectTagFilter(named: "Personal")
        app.assertCount(1, of: AX.Library.card)
        app.pressFilterChip(AX.Library.filter("all"))
        app.assertCount(3, of: AX.Library.card)

        // Opened again, the applied tag comes first; a second tap takes it off.
        app.openTagPicker(fromCard: 2)
        XCTAssertEqual(optionNames(app), ["Personal", "Ideas", "Work"], "Applied tags are listed first")
        option(app, "Personal").press()
        Wait.until(option(app, "Personal"), "isSelected == false", timeout: 5, "Personal is taken off")
        Wait.value(option(app, "Personal"), equals: "0 recordings")
        done(app)
        app.waitForGone(AX.Library.cardTag(2, 0))
    }

    /// A tag chip on a row filters the Library by that tag; tapping the selected chip in the bar clears it.
    @MainActor func testARowsTagChipFilters() {
        let app = launchLibrary()
        // B carries both of its tags, A only Work, in display order.
        XCTAssertEqual(rowTags(app, card: 1), ["Filter by tag Ideas", "Filter by tag Work"])
        XCTAssertEqual(rowTags(app, card: 0), ["Filter by tag Work"])

        element(app, prefix: AX.Library.card(1) + ".tag.", label: "Filter by tag Work").press()
        app.assertCount(2, of: AX.Library.card)
        let work = element(app, prefix: "library.filter.tag.", label: "Work")
        Wait.until(work, "isSelected == true", timeout: 5, "The Work chip is selected")
        XCTAssertFalse(app.element(AX.Library.filter("all")).isSelected, "All is no longer selected")
        // Grouping is off while a single tag is shown.
        Wait.enabled(app.element(AX.Library.groupToggle), false)

        // B's Ideas chip switches the filter to Ideas.
        let ideasOnB = element(app, prefix: "library.card.", label: "Filter by tag Ideas")
        XCTAssertTrue(ideasOnB.waitForExistence(timeout: 5))
        ideasOnB.press()
        app.assertCount(1, of: AX.Library.card)
        Wait.until(element(app, prefix: "library.filter.tag.", label: "Ideas"), "isSelected == true", timeout: 5,
                   "The Ideas chip is selected")

        // Tapping the selected chip goes back to All.
        app.selectTagFilter(named: "Ideas")
        app.assertCount(3, of: AX.Library.card)
        Wait.until(app.element(AX.Library.filter("all")), "isSelected == true", timeout: 5, "All is selected again")
        Wait.enabled(app.element(AX.Library.groupToggle), true)

        // A tag on no recording says so.
        app.selectTagFilter(named: "Personal")
        app.waitFor(AX.Library.noResults)
        app.assertCount(0, of: AX.Library.card)
    }

    /// The group toggle shows one section per tag (in display order) and "No tag" last; a recording under two tags
    /// shows in both sections. A tag's chip shows that tag alone, without sections.
    @MainActor func testGroupToggleShowsSectionsWithARecordingUnderTwoTags() {
        let app = launchLibrary()
        let toggle = app.waitFor(AX.Library.groupToggle)
        XCTAssertFalse(toggle.isSelected, "Grouping starts off")
        toggle.press()
        Wait.until(toggle, "isSelected == true", timeout: 5, "The group toggle reads on")

        Wait.label(app.waitFor(AX.Library.section(0)), equals: "Ideas, 1 recording")
        Wait.label(app.waitFor(AX.Library.section(1)), equals: "Work, 2 recordings")
        Wait.label(app.waitFor(AX.Library.section(2)), equals: "No tag, 1 recording")
        XCTAssertFalse(app.element(AX.Library.section(3)).exists, "Personal has no recordings, so no section")
        // Ideas: B. Work: A, B (newest first). No tag: C. Four rows for three recordings.
        app.assertCount(4, of: AX.Library.card)
        let b = app.element(AX.Library.cardStatus(0)).label
        XCTAssertEqual(app.element(AX.Library.cardStatus(2)).label, b, "B shows under Ideas and under Work")
        XCTAssertNotEqual(app.element(AX.Library.cardStatus(1)).label, b, "A is the other Work row")
        XCTAssertNotEqual(app.element(AX.Library.cardStatus(3)).label, b, "C is under No tag")
        XCTAssertEqual(rowTags(app, card: 3), [], "The No tag row has no chips")

        // A tag's chip shows only that tag (the section header collapses instead: see the collapse tests).
        app.selectTagFilter(named: "Work")
        app.assertCount(2, of: AX.Library.card)
        Wait.until(element(app, prefix: "library.filter.tag.", label: "Work"), "isSelected == true", timeout: 5,
                   "The Work chip is selected")
        XCTAssertFalse(app.element(AX.Library.section(0)).exists, "No sections while one tag is shown")

        // Back to All: still grouped; the toggle again shows the flat list.
        app.pressFilterChip(AX.Library.filter("all"))
        app.waitFor(AX.Library.section(2))
        app.assertCount(4, of: AX.Library.card)
        app.element(AX.Library.groupToggle).press()
        app.waitForGone(AX.Library.section(0))
        app.assertCount(3, of: AX.Library.card)
    }

    /// Grouped by tag, a recording under two tags has a row in each section. Deleting it from its second section asks
    /// on that row (the confirmation used to hang on its first row, elsewhere or off screen), and it goes from both.
    @MainActor func testGroupedDeleteFromTheSecondSectionAsksOnThatRow() {
        let app = launchLibrary()
        app.waitFor(AX.Library.groupToggle).press()
        Wait.label(app.waitFor(AX.Library.section(1)), equals: "Work, 2 recordings")
        // Ideas: B (card 0). Work: A (card 1), B (card 2). No tag: C (card 3).
        let b = app.element(AX.Library.cardStatus(0)).label
        XCTAssertEqual(app.element(AX.Library.cardStatus(2)).label, b)
        let row = app.waitFor(AX.Library.card(2))
        row.swipeLeft()
        let delete = app.element(AX.Library.cardDelete(2))
        let deleteButton = delete.waitForExistence(timeout: 2) ? delete : app.buttons["Delete"].firstMatch
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5), "Swipe should reveal Delete")
        deleteButton.press()
        let confirm = app.waitFor(AX.Library.deleteConfirm)
        let swiped = app.element(AX.Library.card(2)).frame.midY, first = app.element(AX.Library.card(0)).frame.midY
        XCTAssertLessThan(abs(confirm.frame.midY - swiped), abs(confirm.frame.midY - first),
                          "The confirmation points at the swiped row, not the recording's first row")
        confirm.press()
        // B is gone from Ideas and Work: A under Work, C under No tag.
        app.assertCount(2, of: AX.Library.card)
        Wait.label(app.waitFor(AX.Library.section(0)), equals: "Work, 1 recording")
        Wait.label(app.waitFor(AX.Library.section(1)), equals: "No tag, 1 recording")
    }

    /// Manage tags (title menu): a plain rename keeps the recordings; renaming into a taken name (any case) asks to
    /// merge, and Merge leaves one tag carrying the recordings of both. Rename… edits the title only: the emoji stays.
    @MainActor func testRenameWithMerge() {
        let app = launchLibrary()
        openManageTags(app)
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

        XCTAssertEqual(chipNames(app), ["Clients", "Personal"])
        XCTAssertEqual(rowTags(app, card: 1), ["Filter by tag Clients", "Filter by tag Personal"], "B keeps both, renamed")
        app.selectTagFilter(named: "Personal")
        app.assertCount(1, of: AX.Library.card)
    }

    /// Deleting a tag asks first, takes it off its recordings and keeps the recordings. Deleting the tag the Library
    /// is filtered by goes back to All.
    @MainActor func testDeleteKeepsRecordings() {
        let app = launchLibrary()
        app.selectTagFilter(named: "Work")
        app.assertCount(2, of: AX.Library.card)

        openManageTags(app)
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

        // Back to All, every recording still here; A has no tag now, B only Ideas.
        Wait.until(app.element(AX.Library.filter("all")), "isSelected == true", timeout: 5, "The Library is on All")
        app.assertCount(3, of: AX.Library.card)
        XCTAssertEqual(chipNames(app), ["Ideas", "Personal"])
        XCTAssertEqual(rowTags(app, card: 0), [], "A lost its only tag")
        XCTAssertEqual(rowTags(app, card: 1), ["Filter by tag Ideas"])
        XCTAssertEqual(rowTags(app, card: 2), [])
    }

    /// "Add tag" in the transcript header opens the picker for that recording; the new chip shows in the header,
    /// and tapping it shows the Library filtered by that tag.
    @MainActor func testAddATagFromTheTranscriptHeader() {
        let app = launchLibrary()
        app.openCard(2)
        app.waitFor(AX.Transcript.screen)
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
        app.element(AX.Transcript.tag(0)).press()

        // The Library, filtered by Client X.
        app.waitFor(AX.Library.screen)
        Wait.until(element(app, prefix: "library.filter.tag.", label: "Client X"), "isSelected == true", timeout: 5,
                   "The Client X chip is selected")
        app.assertCount(1, of: AX.Library.card)
        XCTAssertEqual(rowTags(app, card: 0), ["Filter by tag Client X"])
    }

    /// A tag name is cut at 40 characters as it is typed, so the tag made is the first 40.
    @MainActor func testATagNameIsCutAt40Characters() {
        let app = launchLibrary()
        app.openTagPicker(fromCard: 2)
        let long = "Alpha Bravo Charlie Delta Echo Foxtrot Golf Hotel"     // 49 characters
        let cut = String(long.prefix(40))                                   // "… Foxtrot G"
        XCTAssertEqual(cut.count, 40)
        type(long, in: app)
        Wait.until(app.element(AX.Tags.field), "value == %@", cut, timeout: 5, "The field stops at 40 characters")
        Wait.label(app.waitFor(AX.Tags.create), equals: "Create “\(cut)”")
        app.element(AX.Tags.create).press()
        Wait.until(option(app, cut), "isSelected == true", timeout: 5, "The 40-character tag is applied")
        done(app)
        XCTAssertTrue(chipNames(app).contains(cut), "The chip bar lists the 40-character tag: \(chipNames(app))")
        XCTAssertEqual(rowTags(app, card: 2), ["Filter by tag \(cut)"])
    }
    // MARK: Round 2: tag emoji (D2) and collapsible sections (D3)

    /// A new tag shows the emoji it will get on the create row (a keyword suggestion for "Garden"); choosing another in
    /// the emoji picker (pushed inside the sheet) changes it before the tag is made, and the tag keeps it.
    @MainActor func testCreateATagWithAChosenEmoji() {
        let app = launchLibrary()
        app.openTagPicker(fromCard: 2)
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
        Wait.check(app.element(AX.Library.cardTag(2, 0)), "C shows Garden") { _ in
            self.rowTags(app, card: 2) == ["Filter by tag Garden"]
        }
        XCTAssertEqual(chipNames(app), ["Garden", "Ideas", "Personal", "Work"], "Sorted by title, not by emoji")
    }

    /// A tag can be given a new emoji from its row (swipe "Emoji…"), and "Default" takes it back to the default.
    /// Personal has no emoji of its own, so it starts on Default (it draws its default emoji, 🙂); Work and Ideas start on
    /// their own.
    @MainActor func testGiveATagANewEmojiAndBackToDefault() {
        let app = launchLibrary()
        openManageTags(app)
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
        XCTAssertEqual(chipNames(app), ["Ideas", "Personal", "Work"])
    }

    /// Grouped by tag, a section header collapses its section (its rows go; the header stays with its count) and
    /// expands it again. VoiceOver hears the state as the header's value.
    @MainActor func testCollapseAndExpandASection() {
        let app = launchLibrary()
        app.waitFor(AX.Library.groupToggle).press()
        let work = app.waitFor(AX.Library.section(1))
        Wait.label(work, equals: "Work, 2 recordings")
        Wait.value(work, equals: "Expanded")
        app.assertCount(4, of: AX.Library.card)

        work.press()
        Wait.value(work, equals: "Collapsed")
        Wait.label(work, equals: "Work, 2 recordings")    // a collapsed header keeps its count
        // Ideas: B (card 0); Work collapsed; No tag: C (card 1). Collapsed rows take no index.
        app.assertCount(2, of: AX.Library.card)
        Wait.value(app.element(AX.Library.section(0)), equals: "Expanded")
        Wait.label(app.element(AX.Library.section(2)), equals: "No tag, 1 recording")
        XCTAssertEqual(rowTags(app, card: 1), [], "Card 1 is C, under No tag")
        // Still the full library: no tag is selected.
        Wait.until(app.element(AX.Library.filter("all")), "isSelected == true", timeout: 5, "All stays selected")

        // Collapsing No tag too leaves only Ideas' row.
        app.element(AX.Library.section(2)).press()
        Wait.value(app.element(AX.Library.section(2)), equals: "Collapsed")
        app.assertCount(1, of: AX.Library.card)

        // Opening a transcript and coming back keeps both collapsed; so does flat and grouped again.
        app.openCard(0)
        app.waitFor(AX.Transcript.screen)
        app.goBack()
        Wait.value(app.waitFor(AX.Library.section(1)), equals: "Collapsed")
        app.assertCount(1, of: AX.Library.card)
        app.element(AX.Library.groupToggle).press()
        app.waitForGone(AX.Library.section(0))
        app.assertCount(3, of: AX.Library.card)
        app.element(AX.Library.groupToggle).press()
        Wait.value(app.waitFor(AX.Library.section(1)), equals: "Collapsed")
        Wait.value(app.element(AX.Library.section(2)), equals: "Collapsed")
        app.assertCount(1, of: AX.Library.card)

        // Expanding brings the rows back.
        app.element(AX.Library.section(1)).press()
        app.element(AX.Library.section(2)).press()
        Wait.value(app.element(AX.Library.section(1)), equals: "Expanded")
        Wait.value(app.element(AX.Library.section(2)), equals: "Expanded")
        app.assertCount(4, of: AX.Library.card)
    }

    /// The collapsed sections are kept in this device's settings (`library.collapsedTagSections`, never synced), and
    /// a launch reads them back. UI tests run each launch on a fresh settings suite of their own, so the second launch is
    /// handed what the first one stored (the Work tag's id) in the launch arguments' defaults, which the app reads
    /// through the same `UserDefaults` call. The write itself is covered by `CollapsedTagSectionsTests` (kit).
    @MainActor func testACollapsedSectionIsRememberedAcrossALaunch() {
        let workKey = "F0000000-0000-4000-8000-000000000001"     // Seeds.ID.tagWork
        let first = launchLibrary()
        first.waitFor(AX.Library.groupToggle).press()
        let work = first.waitFor(AX.Library.section(1))
        work.press()
        Wait.value(work, equals: "Collapsed")
        first.terminate()

        let second = UITestApp.launch(seed: "library",
                                      extraArguments: ["-library.collapsedTagSections", "(\(workKey))"])
        second.waitFor(AX.Library.card(2), timeout: 20)
        second.waitFor(AX.Library.groupToggle).press()
        let again = second.waitFor(AX.Library.section(1))
        Wait.label(again, equals: "Work, 2 recordings")
        Wait.value(again, equals: "Collapsed")
        Wait.value(second.element(AX.Library.section(0)), equals: "Expanded")
        second.assertCount(2, of: AX.Library.card)
        again.press()
        Wait.value(again, equals: "Expanded")
        second.assertCount(4, of: AX.Library.card)
    }
}
