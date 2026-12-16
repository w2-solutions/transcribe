import XCTest

/// Tag icons (Settings → General → Tags, `ui-redesign-rounds.md` "Tag icons") with the `voiceTags` seed: the `library`
/// seed's tags (Ideas 💡, Personal with its default 🙂, Work 💼) plus the tags on saved voices. With Emoji, the default,
/// every tag draws its emoji; once Symbols is chosen in Settings every tag on screen draws its symbol, the labels
/// reading the title either way. Keeps screenshots of the setting, home, Search's tag pills and chip, the tag picker and
/// the emoji picker.
///
/// Ported by tranche 3.2b. The old test read the difference from the Library search's Tag menu ("💼 Work" with Emoji,
/// "Work" with Symbols, the symbol being the item's image). Search's tag pills read "Tag, Work" either way, so the
/// glyph is read from the pill's value, which the hand-back proposes (`PortBProposedAX.tagPillGlyph`): until the app
/// sets it, the two `tagPillGlyph` checks fail. The Voices filter and its grouped sections are gone (decision 9: no
/// voice tags in People), so their screenshots are too.
final class TagIconsFlowTests: FlowTestCase {
    @MainActor private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// In the Search tab (no chip on), the Work tag's pill: the pill whose label is "Tag, Work".
    @MainActor private func workPill(_ app: XCUIApplication, file: StaticString = #filePath,
                                     line: UInt = #line) -> XCUIElement {
        app.portBTab(AX.Tabs.search, file: file, line: line)
        let clear = app.element(AX.Search.clear)
        if clear.waitForExistence(timeout: 2) { clear.press() }
        app.waitFor(AX.Search.offers, file: file, line: line)
        for i in 0..<16 {
            let pill = app.element(AX.Search.tagItem(i))
            guard pill.waitForExistence(timeout: i == 0 ? 10 : 2) else { break }
            if pill.label == "Tag, Work" { return app.scrollTo(AX.Search.tagItem(i), file: file, line: line) }
        }
        XCTFail("Search has no Work tag pill", file: file, line: line)
        return app.element(AX.Search.tagItem(0))
    }

    /// Search's Work pill draws `glyph` (`emoji` or `symbol`); chooses it, keeping screenshots, then takes the chip off.
    @MainActor private func workInSearch(_ app: XCUIApplication, draws glyph: String, keeping shot: String,
                                         file: StaticString = #filePath, line: UInt = #line) {
        let pill = workPill(app, file: file, line: line)
        Wait.value(pill, equals: glyph, file: file, line: line)
        keep(shot)
        pill.press()
        Wait.label(app.waitFor(AX.Search.chip(0), file: file, line: line), equals: "Tag, Work", file: file, line: line)
        keep(shot + "-chip")
        app.element(AX.Search.chip(0)).press()
        app.waitFor(AX.Search.offers, file: file, line: line)
    }

    @MainActor func testChoosingSymbolsDrawsTagsAsSymbols() {
        let app = UITestApp.launch(seed: "voiceTags")
        app.portBWaitForHome()
        app.waitFor(AX.Home.rowStatus(2), timeout: 20)
        keep("emoji-home")
        workInSearch(app, draws: PortBProposedAX.tagPillGlyph(symbols: false), keeping: "emoji-search")

        // Settings → General → Tag icons: Symbols.
        app.portBOpenSettingsPage("general")
        let row = app.scrollTo(AX.Settings.tagIconsRow)
        Wait.label(row, contains: "Tag icons")
        Wait.label(row, contains: "Emoji")
        row.press()
        let symbols = app.buttons["Symbols"].firstMatch
        XCTAssertTrue(symbols.waitForExistence(timeout: 5), "The Tag icons menu lists Symbols")
        symbols.press()
        Wait.label(app.element(AX.Settings.tagIconsRow), contains: "Symbols")
        keep("settings-tag-icons")
        app.portBBackToSettingsRoot()

        // Home draws symbols at once; Search's pill too, still reading its title.
        app.portBOpenRecordings()
        keep("symbols-home")
        workInSearch(app, draws: PortBProposedAX.tagPillGlyph(symbols: true), keeping: "symbols-search")

        // The tag picker, its create row and the emoji picker draw what the tag will look like.
        app.portBOpenRecordings()
        app.portBOpenTagPicker(row: 0)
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
    }
}
