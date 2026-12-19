import XCTest

/// The owner's sharing on the Mac (`sharing-ui.md` "Owner screens"; written and compiled in M23, never run without
/// Liam's OK), over the fake iCloud's `owner` scenario (`TRANSCRIBE_SHARING`; never CloudKit): Sam accepted (💼 Work at
/// the transcript level, A at the audio level), Alex invited (B at the summary level). Timeline order A, B, C (row 0,
/// 1, 2); C is shared with nobody. Automatic summaries are off, so the rows keep their seeded titles.
///
/// A Mac static text carries its words in `value`, so texts are matched on label or value.
///
/// Ported to the redesign of 2026-12-16 (tranche 3.3b): the recording list is the home's timeline (`home.row.<i>`),
/// and the sidebar's tags are gone: a tag is shared from ⋯ → Manage Tags…, whose rows say "shared" in their value.
/// Ported to the new share sheet after the swap (tranche 3b, `contact-sharing.md` "The share sheet as built"): one
/// "They get" level (`share.level`, value summary | transcript | audio), a row per person to tick (`share.person.<i>`,
/// value paired | invited | notInvited, plus ", ticked"), one button (`share.button`, value its title) and a question
/// before anything is taken away (`share.confirm`). The old sheet's per-person level menus went at the swap.
final class MacSharingTests: FlowTestCase {
    @MainActor private func launchOwner() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "owner", "TRANSCRIBE_SUMMARIES": "off",
                                                      "TRANSCRIBE_TOAST_HOLD": "8"])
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

    /// Opens Share With… from the transcript pane's "Share ▾" menu and waits for the sheet.
    @MainActor private func openShareFromPane(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.chooseFromPlainMenu(AX.Transcript.shareMenu, item: "Share With…", id: AX.Transcript.shareMenuShareWith,
                                file: file, line: line)
        app.waitFor(AX.Share.sheet, file: file, line: line)
    }

    /// The row menu's Share… on C opens the share sheet (redesign of 2026-12-16, `contact-sharing.md`) with nobody
    /// ticked: Sam paired, Alex invited, at Transcript. Summary, then Sam ticked, shares with him without asking; the
    /// sheet closes with "Shared with Sam", C's transcript names Sam, and C's row tells VoiceOver it is shared with
    /// Sam (`TimelineRow.accessibilitySummary(tagNames:sharedWith:)`, `sharing-ui.md` "Markers").
    @MainActor func testRowMenuShareWithRaisesALevelAtOnce() {
        let app = launchOwner()
        app.portBOpenRow(2)
        app.waitFor(AX.Transcript.screen)
        // The sharing line is on the inspector's Info tab (glass build).
        app.showTranscriptInfo()
        XCTAssertFalse(app.element(AX.Transcript.sharedLine).waitForExistence(timeout: 2), "C is shared with nobody")
        app.contextMenu(on: app.waitFor(AX.Home.row(2)), choose: ["Share…"])
        app.waitFor(AX.Share.sheet)
        Wait.value(app.waitFor(AX.Share.person(0)), equals: "paired", timeout: 30)
        Wait.value(app.element(AX.Share.person(1)), equals: "invited")
        Wait.label(app.element(AX.Share.person(0)), contains: "Sam")
        Wait.value(app.macState(AX.Share.level), equals: "transcript")
        Wait.value(app.element(AX.Share.button), equals: "Share")
        Wait.enabled(app.element(AX.Share.button), false)

        app.element(AX.Share.levelOption("summary")).click()
        Wait.value(app.macState(AX.Share.level), equals: "summary")
        app.element(AX.Share.person(0)).click()
        Wait.value(app.element(AX.Share.person(0)), equals: "paired, ticked")
        Wait.value(app.element(AX.Share.button), equals: "Share with Sam")

        app.element(AX.Share.button).click()
        XCTAssertFalse(app.element(AX.Share.confirm).waitForExistence(timeout: 2), "a raise never asks")
        app.waitForGone(AX.Share.sheet, timeout: 15)
        Wait.label(app.waitFor(AX.Share.toast, timeout: 10), contains: "Shared with Sam")
        // C's transcript is still open: its sharing line now names Sam, and only Sam.
        let line = app.waitFor(AX.Transcript.sharedLine, timeout: 10)
        Wait.label(line, contains: "Shared with Sam")
        XCTAssertFalse(line.label.contains("Alex"), "Alex was not given C")
        // The row's VoiceOver summary says so too, read from the sharing index once for the whole timeline.
        let row = app.element(AX.Home.row(2))
        Wait.until(row, "label CONTAINS[c] %@", "shared with Sam", timeout: 10, "C's row names Sam")
        XCTAssertFalse(row.label.contains("Alex"), "C's row names Sam only: \(row.label)")
    }

    /// 💼 Work's row in Manage Tags… is marked shared ("2 recordings, shared"); its Share… opens the sheet for the
    /// tag with Sam ticked at Transcript (his rule on Work). Unticking him asks first, naming the one recording that
    /// goes (A stays through its own rule), and Stop Sharing applies it.
    @MainActor func testManageTagsShareAndItsMarker() {
        let app = launchOwner()
        app.openManageTags()
        let work = tagOption(app, named: "Work")
        Wait.check(work, "💼 Work's row says it is shared") { ($0.value as? String ?? "").hasSuffix(", shared") }
        let ideas = tagOption(app, named: "Ideas")
        XCTAssertFalse((ideas.value as? String ?? "").contains("shared"),
                       "💡 Ideas shares nothing: “\(ideas.value as? String ?? "")”")

        app.contextMenu(on: work, choose: ["Share…"])
        app.waitFor(AX.Share.sheet)
        Wait.value(app.waitFor(AX.Share.person(0)), equals: "paired, ticked", timeout: 30)
        Wait.value(app.element(AX.Share.person(1)), equals: "invited")
        Wait.value(app.macState(AX.Share.level), equals: "transcript")

        app.element(AX.Share.personCheck(0)).click()
        Wait.value(app.element(AX.Share.person(0)), equals: "paired")
        Wait.value(app.element(AX.Share.button), equals: "Stop Sharing")
        app.element(AX.Share.button).click()
        XCTAssertTrue(text(app, beginningWith: "Stop sharing “💼 Work” with Sam?").waitForExistence(timeout: 5),
                      "Stop Sharing asks first")
        XCTAssertTrue(text(app, beginningWith: "1 of the 2 recordings tagged 💼 Work is removed from Sam's devices.").exists)
        app.button(AX.Share.confirm, title: "Stop Sharing").click()
        app.waitForGone(AX.Share.sheet, timeout: 15)
        Wait.label(app.waitFor(AX.Share.toast, timeout: 10), contains: "Sharing updated")
        Wait.check(tagOption(app, named: "Work"), "💼 Work shares nothing now") {
            !($0.value as? String ?? "").contains("shared")
        }
        app.button(AX.Tags.done, title: "Done").click()
        app.waitForGone(AX.Tags.sheet)
    }

    /// A's transcript: the sharing line names Sam; the pane's Share ▾ → Share With… opens the sheet at Audio (Sam's own
    /// rule on A; Work gives him the transcript beside it). Lowering to Transcript asks ("Share less with Sam?", the
    /// copy loses the audio), and Share Less applies it.
    @MainActor func testToolbarShareWithAndTheSharingLine() {
        let app = launchOwner()
        app.portBOpenRow(0)
        app.waitFor(AX.Transcript.screen)
        // The sharing line is on the inspector's Info tab (glass build).
        app.showTranscriptInfo()
        let line = app.waitFor(AX.Transcript.sharedLine)
        Wait.label(line, contains: "Shared with Sam")
        XCTAssertFalse(line.label.contains("Alex"), "Alex gets B only")

        openShareFromPane(app)
        Wait.value(app.waitFor(AX.Share.person(0)), equals: "paired, ticked", timeout: 30)
        Wait.value(app.macState(AX.Share.level), equals: "audio")
        Wait.label(app.element(AX.Share.levelLine), contains: "The audio, transcript and summary.")

        app.element(AX.Share.levelOption("transcript")).click()
        Wait.value(app.macState(AX.Share.level), equals: "transcript")
        Wait.value(app.element(AX.Share.button), equals: "Update Sharing")
        app.element(AX.Share.button).click()
        XCTAssertTrue(text(app, beginningWith: "Share less with Sam?").waitForExistence(timeout: 5), "lowering asks")
        XCTAssertTrue(text(app, beginningWith: "Sam's copy loses the audio.").exists)
        app.button(AX.Share.confirm, title: "Share Less").click()
        app.waitForGone(AX.Share.sheet, timeout: 15)
        Wait.label(app.waitFor(AX.Share.toast, timeout: 10), contains: "Sharing updated")

        // Opened again, the sheet starts at the level Sam now has.
        openShareFromPane(app)
        Wait.value(app.macState(AX.Share.level), equals: "transcript")
        app.button(AX.Share.cancel, title: "Cancel").click()
        app.waitForGone(AX.Share.sheet)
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
