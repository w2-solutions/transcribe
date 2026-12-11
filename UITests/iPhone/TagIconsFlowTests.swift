import XCTest

/// Tag icons (Settings → General, `ui-redesign-rounds.md` "Tag icons") with the `voiceTags` seed: the `library` seed's
/// tags (Ideas 💡, Personal with its default 🙂, Work 💼) plus tags on saved voices. With Emoji, the default, the
/// search's Tag menu reads "💼 Work"; once Symbols is chosen in Settings it reads "Work", the symbol being the item's
/// image, and every tag on screen draws its symbol. Keeps screenshots of the setting, the chip bar, the grouped list,
/// the search, the tag picker, the emoji picker and the Voices filter.
final class TagIconsFlowTests: FlowTestCase {
    /// The tags in title order: Ideas, Personal, Work.
    private static let work = 2

    @MainActor private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Opens the search, reads the Tag menu's Work item, chooses it (which closes the menu), and closes the search.
    @MainActor private func workInTheTagMenu(_ app: XCUIApplication, keeping shot: String? = nil,
                                             file: StaticString = #filePath, line: UInt = #line) -> String {
        app.waitFor(AX.Library.searchButton, file: file, line: line).press()
        app.waitFor(AX.Search.filterRow, file: file, line: line)
        let item = app.element(AX.Search.tagItem(Self.work))
        let button = app.waitFor(AX.Search.tagButton, file: file, line: line)
        for _ in 0..<3 where !item.exists {
            button.press()
            _ = item.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(item.exists, "The Tag menu opened", file: file, line: line)
        let label = item.label
        if let shot { keep(shot) }
        item.press()
        app.waitFor(AX.Search.chip(0), file: file, line: line)
        if let shot { keep(shot + "-chip") }
        closeSearch(app, file: file, line: line)
        return label
    }

    /// iOS 27's own close button beside the search field: the field sits at the bottom over the keyboard, or at the top
    /// once a menu has taken the keyboard away, and a hidden navigation bar keeps another "Close", so the one nearest
    /// the field.
    @MainActor private func closeSearch(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let fieldY = app.searchFields.firstMatch.frame.midY
        let close = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "close")).allElementsBoundByIndex
            .filter { $0.exists && $0.isHittable }
            .min { abs($0.frame.midY - fieldY) < abs($1.frame.midY - fieldY) }
        guard let close else { return XCTFail("The search has a close button", file: file, line: line) }
        close.press()
        app.waitFor(AX.Library.filterBar, file: file, line: line)
    }

    @MainActor func testChoosingSymbolsDrawsTagsAsSymbols() {
        let app = UITestApp.launch(seed: "voiceTags")
        app.waitFor(AX.Library.card(2), timeout: 20)
        app.waitFor(AX.Library.filterBar)
        keep("emoji-library")
        XCTAssertEqual(workInTheTagMenu(app), "💼 Work", "Emoji by default: the item reads as before")

        // Settings → General → Tag icons: Symbols.
        app.openSettings()
        let row = app.scrollTo(AX.Settings.tagIconsRow)
        Wait.label(row, contains: "Tag icons")
        Wait.label(row, contains: "Emoji")
        row.press()
        let symbols = app.buttons["Symbols"].firstMatch
        XCTAssertTrue(symbols.waitForExistence(timeout: 5), "The Tag icons menu lists Symbols")
        symbols.press()
        Wait.label(app.element(AX.Settings.tagIconsRow), contains: "Symbols")
        keep("settings-tag-icons")
        app.goBack()

        // The Library draws symbols at once: the chips keep reading their titles.
        app.waitFor(AX.Library.filterBar)
        Wait.label(app.element(AX.Library.tagFilter(Self.work)), equals: "Work")
        keep("symbols-library")
        XCTAssertEqual(workInTheTagMenu(app, keeping: "symbols-search"), "Work",
                       "With Symbols the item is the title, the symbol its image")

        app.waitFor(AX.Library.groupToggle).press()
        app.waitFor(AX.Library.section(0))
        keep("symbols-library-grouped")
        app.element(AX.Library.groupToggle).press()

        // The tag picker, its create row and the emoji picker draw what the tag will look like.
        app.openTagPicker(fromCard: 0)
        keep("symbols-tag-picker")
        let field = app.waitFor(AX.Tags.field)
        field.press()
        field.typeText("Travel")
        let emoji = app.waitFor(AX.Tags.createEmoji)
        Wait.label(emoji, equals: "Emoji, ✈️")   // what it stores stays the emoji
        keep("symbols-tag-picker-create")
        emoji.press()
        app.waitFor(AX.Tags.emojiPicker)
        keep("symbols-emoji-picker")
        app.scrollTo(AX.Tags.emojiOption(87))   // the Symbols group: the five colour emoji keep their colour
        keep("symbols-emoji-picker-colours")
        app.waitFor(AX.Tags.emojiDone).press()
        app.waitForGone(AX.Tags.emojiPicker)
        app.waitFor(AX.Tags.done).press()
        app.waitForGone(AX.Tags.sheet)

        // The Voices filter and its grouped sections.
        app.openVoices()
        app.waitFor(AX.Voices.filterBar)
        Wait.label(app.element(AX.Voices.tagFilter(2)), equals: "Work")
        keep("symbols-voices-filter")
        app.waitFor(AX.Voices.groupToggle).press()
        app.waitFor(AX.Voices.section(0))
        keep("symbols-voices-grouped")
    }
}
