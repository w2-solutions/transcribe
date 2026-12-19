import AppKit
import XCTest

/// Copying a transcript on the Mac (redesign §0 "Copy settings", §4.11, §5.1): the Copy control at the top right of
/// the transcript's pane (its header row on the home of 2026-12-16), its menu, ⇧⌘C and ⌥⇧⌘C, and the timeline row's
/// Copy Transcript all go through one path. A manual copy
/// never reads a setting: always speakers and times ("Liam · 0:01"), or the words only from "Copy Text Only" and
/// ⌥⇧⌘C; only Hide Filler Words applies. Recording B (`library`, route `transcript:1`, 0:24): Liam 0:00.5, Karan
/// 0:06.95, Liam 0:14.7, Karan 0:19.75.
///
/// These tests read and write `NSPasteboard.general` (the Mac's pasteboard; the UI-test runner shares it with the
/// app). Whatever text was there before is put back after each test.
final class MacCopyTests: FlowTestCase {
    private var savedPasteboard: String?

    override func setUp() {
        super.setUp()
        savedPasteboard = MainActor.assumeIsolated { NSPasteboard.general.string(forType: .string) }
    }

    override func tearDown() {
        let saved = savedPasteboard
        MainActor.assumeIsolated {
            NSPasteboard.general.clearContents()
            if let saved { NSPasteboard.general.setString(saved, forType: .string) }
        }
        super.tearDown()
    }

    /// The copy with speakers and times of recording B, turn by turn (times rounded to the nearest second).
    private static let headings = ["Liam · 0:01\nHey, Karan. Um, I just want to test out if this transcription app works.",
                                   "Karan · 0:07\nUh yes, testing the transcription app.",
                                   "Liam · 0:15\nAwesome. Alright, I think that'll do. Thanks.",
                                   "Karan · 0:20\nOh yeah, uh thanks. You're welcome."]

    @MainActor private func launchB() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", route: "transcript:1")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Transcript.turn(0))
        return app
    }

    /// Puts a marker on the pasteboard, so a copy can be told apart from what was there.
    @MainActor private func markPasteboard() -> String {
        let marker = "MacCopyTests \(UUID().uuidString)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(marker, forType: .string)
        return marker
    }

    /// The pasteboard's text once something other than `marker` is there (the app copies on its own process).
    @MainActor private func copied(replacing marker: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated {
                let text = NSPasteboard.general.string(forType: .string) ?? ""
                return !text.isEmpty && text != marker
            }
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 5), .completed, "Nothing was copied", file: file, line: line)
        return NSPasteboard.general.string(forType: .string) ?? ""
    }

    @MainActor private func assertWithSpeakersAndTimes(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(text.hasPrefix("Liam · 0:01\nHey, Karan."), "Starts with the first heading: \(text)", file: file, line: line)
        for heading in Self.headings {
            XCTAssertTrue(text.contains(heading), "Missing “\(heading)” in: \(text)", file: file, line: line)
        }
        // Blocks are one blank line apart; no header (title, date) in a copy, only in Share and Export.
        XCTAssertTrue(text.contains("works. Can you say something?\n\nKaran · 0:07\n"), text, file: file, line: line)
        XCTAssertEqual(text.components(separatedBy: " · 0:").count - 1, 4, "Four headings: \(text)", file: file, line: line)
        XCTAssertFalse(text.contains("Speakers:") || text.contains("18 Nov"), "No header in a copy: \(text)",
                       file: file, line: line)
    }

    @MainActor private func assertTextOnly(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(text.hasPrefix("Hey, Karan. Um, I just want to test out if this transcription app works."), text,
                      file: file, line: line)
        XCTAssertTrue(text.contains("Can you say something?\n\nUh yes, testing the transcription app."), text,
                      file: file, line: line)
        XCTAssertTrue(text.contains("You're welcome."), text, file: file, line: line)
        XCTAssertFalse(text.contains("Liam") && text.contains(" · 0:"), "No speaker headings: \(text)", file: file, line: line)
        XCTAssertFalse(text.contains("0:07") || text.contains("0:15"), "No times: \(text)", file: file, line: line)
    }

    /// The toast shows for 2 s, and each XCUITest query takes about a second on the Mac, so it is found by its words in
    /// one query (its text is its `value` on the Mac, its `label` on iOS), and before the pasteboard is read. Found
    /// first and read after, it was gone on the first Mac run (2026-12-04).
    @MainActor private func assertToast(_ app: XCUIApplication, _ words: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        let toast = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
            AX.Transcript.copiedToast, words, words)).firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "No toast saying “\(words)”", file: file, line: line)
    }

    // MARK: The Copy control

    /// A click on Copy (top right) copies with speakers and times and says so.
    @MainActor func testCopyButtonCopiesWithSpeakersAndTimes() {
        let app = launchB()
        let marker = markPasteboard()
        let copy = app.primaryActionButton(AX.Transcript.copyButton)
        XCTAssertTrue(copy.isHittable, "Copy is in the pane's header, on screen")
        copy.click()
        assertToast(app, "Copied with speakers and times")
        assertWithSpeakersAndTimes(copied(replacing: marker))
    }

    /// The Copy control's menu: Copy Text Only gives the words alone, Copy with Speakers and Times the headings, and
    /// Export… is offered (not clicked: it opens a save panel).
    @MainActor func testCopyMenuTextOnlyAndWithSpeakers() {
        let app = launchB()
        var marker = markPasteboard()
        app.chooseFromMenu(AX.Transcript.copyButton, item: "Copy Text Only", id: AX.Transcript.CopyMenu.textOnly)
        assertToast(app, "Copied as text")
        assertTextOnly(copied(replacing: marker))

        marker = markPasteboard()
        app.openPrimaryActionMenu(AX.Transcript.copyButton)
        let export = app.menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@",
                                                        AX.Transcript.CopyMenu.export, "Export…")).firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 5), "The Copy menu offers Export…")
        XCTAssertFalse(app.menuItems["Share…"].exists, "On the Mac, Share is its own menu, not in the Copy menu")
        app.chooseMenuItem("Copy with Speakers and Times", id: AX.Transcript.CopyMenu.withSpeakers)
        assertWithSpeakersAndTimes(copied(replacing: marker))

        // Share is a menu of its own beside Copy and ⋯ (Share…, Export…).
        app.waitFor(AX.Transcript.shareMenu).click()
        let share = app.menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@",
                                                       AX.Transcript.Menu.shareText, "Share…")).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5), "The Share menu offers Share…")
        app.typeKey(.escape, modifierFlags: [])
    }

    // MARK: Menu commands

    /// Edit → Copy Transcript (⇧⌘C) always has speakers and times; Copy Transcript as Text (⌥⇧⌘C) the words only.
    @MainActor func testCopyCommands() {
        let app = launchB()
        var marker = markPasteboard()
        app.shortcut("c", [.command, .shift])
        assertToast(app, "Copied with speakers and times")
        assertWithSpeakersAndTimes(copied(replacing: marker))

        marker = markPasteboard()
        app.shortcut("c", [.command, .option, .shift])
        assertToast(app, "Copied as text")
        assertTextOnly(copied(replacing: marker))

        // The same commands from the Edit menu, by name.
        marker = markPasteboard()
        // Recording → Copy Transcript (Edit → until the glass build of 2026-12-19, `mac-menus.md`).
        app.chooseMenuBar("Recording", ["Copy Transcript"])
        assertWithSpeakersAndTimes(copied(replacing: marker))
    }

    /// "Copy when a recording finishes" does not change a manual copy: with it set to Text only, Copy still has
    /// speakers and times (redesign §0).
    @MainActor func testManualCopyIgnoresTheAutoCopySetting() {
        let app = launchB()
        app.openSettings(tab: "general")
        app.waitFor(AX.Settings.autoCopyRow).click()
        let textOnly = app.menuItems["Text only"].firstMatch
        XCTAssertTrue(textOnly.waitForExistence(timeout: 5), "The auto copy menu offers Text only")
        textOnly.click()
        Wait.check(app.element(AX.Settings.autoCopyRow), "the row to read Text only") {
            $0.label.contains("Text only") || $0.textValue.contains("Text only")
        }
        app.closeSettingsWindow()

        let marker = markPasteboard()
        app.primaryActionButton(AX.Transcript.copyButton).click()
        assertWithSpeakersAndTimes(copied(replacing: marker))
    }

    /// Hide Filler Words (the transcript's ⋯) applies to the copy too.
    @MainActor func testHideFillerWordsAppliesToTheCopy() {
        let app = launchB()
        app.chooseFromPlainMenu(AX.Transcript.moreButton, item: "Hide Filler Words", id: AX.Transcript.Menu.hideFillers)
        let marker = markPasteboard()
        app.primaryActionButton(AX.Transcript.copyButton).click()
        let text = copied(replacing: marker)
        XCTAssertTrue(text.hasPrefix("Liam · 0:01\nHey, Karan. I just want to test out"), "No “Um”: \(text)")
        XCTAssertTrue(text.contains("Karan · 0:07\nYes, testing the transcription app."), "No “Uh”: \(text)")
    }

    // MARK: From the timeline

    /// The row menu's Copy Transcript, with no transcript open: the same text, and the toast on the main window.
    @MainActor func testRowCopyTranscript() {
        // The toast is held (2 s otherwise): the context menu's clicks and the query take longer than that on a Mac.
        let app = UITestApp.launch(seed: "library", extraEnvironment: ["TRANSCRIBE_TOAST_HOLD": "8"])
        app.waitFor(AX.MacHome.screen, timeout: 20)
        app.waitFor(AX.MacHome.detailEmpty)
        let marker = markPasteboard()
        app.contextMenu(on: app.waitFor(AX.Home.rowTitle(1), timeout: 20), choose: ["Copy Transcript"])
        assertToast(app, "Copied with speakers and times")
        assertWithSpeakersAndTimes(copied(replacing: marker))
        XCTAssertTrue(app.element(AX.MacHome.detailEmpty).exists, "Copying from a row opens nothing")
    }
}
