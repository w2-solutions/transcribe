import XCTest

/// The owner's sharing on the Mac (`sharing-ui.md` "Owner screens"; written and compiled in M23, never run without
/// Liam's OK), over the fake iCloud's `owner` scenario (`TRANSCRIBE_SHARING`; never CloudKit): Sam accepted (💼 Work at
/// the transcript level, A at the audio level), Alex invited (B at the summary level). Timeline order A, B, C (row 0,
/// 1, 2); C is shared with nobody. Automatic summaries are off, so the rows keep their seeded titles.
///
/// A level menu's value is read from its row's Debug probe (`sharing.sheet.person.<i>.state`): macOS publishes no value
/// reliably for a menu (F2). A Mac static text carries its words in `value`, so texts are matched on label or value.
///
/// Ported to the redesign of 2026-12-16 (tranche 3.3b): the recording list is the home's timeline (`home.row.<i>`),
/// and the sidebar's tags are gone: a tag is shared from ⋯ → Manage Tags…, whose rows say "shared" in their value.
final class MacSharingTests: FlowTestCase {
    @MainActor private func launchOwner() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "owner", "TRANSCRIBE_SUMMARIES": "off"])
        app.portBWaitForHome()
        app.waitFor(AX.Home.row(2), timeout: 20)
        return app
    }

    /// Manage Tags…' row for a tag, by its name without the emoji ("Work"): its label.
    @MainActor private func tagOption(_ app: XCUIApplication, named name: String,
                                      file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'tags.option.' AND label == %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Manage Tags lists no “\(name)”", file: file, line: line)
        return row
    }

    /// Any element whose label or value begins with `prefix` (dialog messages, status lines).
    @MainActor private func text(_ app: XCUIApplication, beginningWith prefix: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", prefix, prefix)).firstMatch
    }

    /// The words of `element`: its value, else its label.
    @MainActor private func words(_ element: XCUIElement) -> String {
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    /// Opens a level menu in the share sheet and picks a level by title (Mac menus may not carry identifiers).
    @MainActor private func pickLevel(_ app: XCUIApplication, person i: Int, _ title: String, raw: String,
                                      file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.Sharing.sheetPerson(i), file: file, line: line).click()
        app.chooseMenuItem(title, id: AX.Sharing.level(raw), file: file, line: line)
    }

    /// The row menu's Share… on C opens the sheet with both people at Not shared; a raise applies at once (no
    /// dialog); Done closes it and C says it is shared with Sam. A timeline row's summary names nobody it is shared
    /// with (`TimelineRow.accessibilitySummary`), so C's transcript's sharing line says it instead.
    @MainActor func testRowMenuShareWithRaisesALevelAtOnce() {
        let app = launchOwner()
        app.portBOpenRow(2)
        app.waitFor(AX.Transcript.screen)
        XCTAssertFalse(app.element(AX.Transcript.sharedLine).waitForExistence(timeout: 2), "C is shared with nobody")
        app.contextMenu(on: app.waitFor(AX.Home.row(2)), choose: ["Share…"])
        app.waitFor(AX.Sharing.sheet)
        Wait.value(app.waitFor(AX.Sharing.sheetPersonState(0)), equals: "Not shared")
        Wait.value(app.waitFor(AX.Sharing.sheetPersonState(1)), equals: "Not shared")
        // A Mac menu button names its person in its title ("Sam"; its own label is empty); its value is the level,
        // which is what Wait.label reads on the Mac.
        let sam = app.element(AX.Sharing.sheetPerson(0))
        XCTAssertTrue(sam.title.contains("Sam"), "title “\(sam.title)”")
        XCTAssertFalse(sam.title.contains("Not shared"), "the level is the value only, read once: “\(sam.title)”")

        pickLevel(app, person: 0, "Summary only", raw: "summary")
        Wait.value(app.element(AX.Sharing.sheetPersonState(0)), equals: "Summary only")
        XCTAssertFalse(text(app, beginningWith: "Share less with").exists, "a raise never asks")

        app.button(AX.Sharing.sheetDone, title: "Done").click()
        app.waitForGone(AX.Sharing.sheet)
        // C's transcript is still open: its sharing line now names Sam, and only Sam.
        let line = app.waitFor(AX.Transcript.sharedLine, timeout: 10)
        Wait.label(line, contains: "Shared with Sam")
        XCTAssertFalse(line.label.contains("Alex"), "Alex was not given C")
    }

    /// 💼 Work's row in Manage Tags… is marked shared ("2 recordings, shared"); its Share… opens the sheet for the
    /// tag, where Not shared for Sam asks, naming the one recording that goes (A stays through its own rule), and
    /// applies after Stop Sharing.
    @MainActor func testManageTagsShareAndItsMarker() {
        let app = launchOwner()
        app.chooseFromPlainMenu(AX.MacHome.more, item: "Manage Tags…", id: AX.MacHome.moreManageTags)
        app.waitFor(AX.Tags.sheet)
        let work = tagOption(app, named: "Work")
        Wait.check(work, "💼 Work's row says it is shared") { ($0.value as? String ?? "").hasSuffix(", shared") }
        let ideas = tagOption(app, named: "Ideas")
        XCTAssertFalse((ideas.value as? String ?? "").contains("shared"),
                       "💡 Ideas shares nothing: “\(ideas.value as? String ?? "")”")

        app.contextMenu(on: work, choose: ["Share…"])
        app.waitFor(AX.Sharing.sheet)
        Wait.value(app.waitFor(AX.Sharing.sheetPersonState(0)), equals: "Transcript and summary")
        Wait.value(app.waitFor(AX.Sharing.sheetPersonState(1)), equals: "Not shared")

        pickLevel(app, person: 0, "Not shared", raw: "none")
        XCTAssertTrue(text(app, beginningWith: "Stop sharing “💼 Work” with Sam?").waitForExistence(timeout: 5),
                      "Not shared asks first")
        XCTAssertTrue(text(app, beginningWith: "1 of the 2 recordings tagged 💼 Work is removed from Sam's devices.").exists)
        Wait.value(app.element(AX.Sharing.sheetPersonState(0)), equals: "Transcript and summary")
        app.button(AX.Sharing.unshareConfirm, title: "Stop Sharing").click()
        Wait.value(app.element(AX.Sharing.sheetPersonState(0)), equals: "Not shared")
        app.button(AX.Sharing.sheetDone, title: "Done").click()
        app.waitForGone(AX.Sharing.sheet)
        app.button(AX.Tags.done, title: "Done").click()
        app.waitForGone(AX.Tags.sheet)
    }

    /// A's transcript: the sharing line names Sam; the toolbar's Share With… opens the sheet, where Sam's own rule
    /// shows with "Also shared through 💼 Work"; lowering it asks ("Share less with Sam?"), Share Less applies it.
    @MainActor func testToolbarShareWithAndTheSharingLine() {
        let app = launchOwner()
        app.portBOpenRow(0)
        app.waitFor(AX.Transcript.screen)
        let line = app.waitFor(AX.Transcript.sharedLine)
        Wait.label(line, contains: "Shared with Sam")
        XCTAssertFalse(line.label.contains("Alex"), "Alex gets B only")

        app.waitFor(AX.Transcript.toolbarShareWith).click()
        app.waitFor(AX.Sharing.sheet)
        Wait.value(app.waitFor(AX.Sharing.sheetPersonState(0)), equals: "Audio, transcript and summary")
        XCTAssertEqual(words(app.waitFor(AX.Sharing.sheetPersonVia(0))),
                       "Also shared through 💼 Work: Transcript and summary")

        pickLevel(app, person: 0, "Transcript and summary", raw: "transcript")
        XCTAssertTrue(text(app, beginningWith: "Share less with Sam?").waitForExistence(timeout: 5), "lowering asks")
        XCTAssertTrue(text(app, beginningWith: "Sam's copy loses the audio.").exists)
        app.button(AX.Sharing.unshareConfirm, title: "Share Less").click()
        Wait.value(app.element(AX.Sharing.sheetPersonState(0)), equals: "Transcript and summary")
        app.button(AX.Sharing.sheetDone, title: "Done").click()
        app.waitForGone(AX.Sharing.sheet)
    }

    /// The timeline's own delete dialog (⌫ on the selected row) names the people who lose their copy of B.
    @MainActor func testDeleteDialogNamesWhoLosesIt() {
        let app = launchOwner()
        app.portBOpenRow(1)
        app.waitFor(AX.Transcript.screen)
        app.typeKey(.delete, modifierFlags: [])
        let message = text(app, beginningWith: "The transcript and its audio are removed")
        XCTAssertTrue(message.waitForExistence(timeout: 5), "The delete dialog")
        XCTAssertTrue(words(message).hasSuffix(" It's also removed from Sam and Alex's devices."), words(message))
        app.button(AX.MacHome.deleteConfirm, title: "Delete").click()
        app.assertCount(2, of: AX.Home.row)
    }
}
