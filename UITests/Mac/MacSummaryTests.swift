import AppKit
import XCTest

/// The Summary section on the Mac (`summaries-ui.md`; written and compiled in M14, never run without Liam's OK): the
/// shared section in the detail column, Copy Summary in the Copy control's menu, and ⋯ Summarise Again. The
/// `summaries` seed in Library order E, D, A, B, C (`transcript:2` is A: a ready summary made on the Mac, so "Made on
/// your Mac" does not apply here: the seed's Mac is another Mac, "your other Mac"). The section's slug is read from
/// `Summary.state` (a Debug-only probe inside it): macOS publishes no value for the section, a group (F2).
final class MacSummaryTests: FlowTestCase {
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

    @MainActor private func launch(card: Int, llm: String? = nil) -> XCUIApplication {
        var environment: [String: String] = [:]
        if let llm { environment["TRANSCRIBE_LLM"] = llm }
        let app = UITestApp.launch(seed: "summaries", route: "transcript:\(card)", extraEnvironment: environment)
        app.waitFor(AX.Transcript.screen, timeout: 20)
        return app
    }

    /// Under the new home (the redesign of 2026-12-16) a card at least 600 pt wide opens expanded, as the Mac board
    /// draws it (`SummaryCardLayout.startsExpanded`, decided once at the first width): the lists, the owner and
    /// "Check important details…"; Show Less collapses it and Show More opens it again. A narrower card opens
    /// collapsed with the provenance line, as before (the redesign of 2026-12-11), and Show More expands it.
    @MainActor func testSummaryExpandsWithShowMore() {
        let app = launch(card: 2)
        let section = app.waitFor(AX.Transcript.Summary.section, timeout: 15)
        Wait.value(app.waitFor(AX.Transcript.Summary.state), equals: "ready")
        let toggle = app.waitFor(AX.Transcript.Summary.toggle)
        Wait.label(app.waitFor(AX.Transcript.Summary.madeOn), equals: "Made by Apple’s model on your other Mac.")

        if section.frame.width >= 600 {
            // Wide: open from the start.
            Wait.value(toggle, equals: "Expanded")
            Wait.label(toggle, equals: "Show Less")
            app.waitFor(AX.Transcript.Summary.point(2))
            Wait.label(app.waitFor(AX.Transcript.Summary.actionItem(0)), contains: "Try a longer recording — Karan")
            app.scrollTo(AX.Transcript.Summary.checkDetails)
            app.scrollTo(AX.Transcript.Summary.toggle, up: false).click()
            Wait.value(toggle, equals: "Collapsed")
            Wait.label(toggle, equals: "Show More")
            app.waitForGone(AX.Transcript.Summary.point(0))
            XCTAssertFalse(app.element(AX.Transcript.Summary.checkDetails).exists, "Collapsed: no reminder")
            app.scrollTo(AX.Transcript.Summary.toggle, up: true).click()
            Wait.value(toggle, equals: "Expanded")
            app.waitFor(AX.Transcript.Summary.point(2))
            return
        }

        // Narrow: collapsed until Show More.
        Wait.value(toggle, equals: "Collapsed")
        Wait.label(toggle, equals: "Show More")
        XCTAssertFalse(app.element(AX.Transcript.Summary.checkDetails).exists, "Collapsed: no reminder yet")
        toggle.click()
        Wait.value(toggle, equals: "Expanded")
        Wait.label(toggle, equals: "Show Less")
        app.waitFor(AX.Transcript.Summary.point(2))
        Wait.label(app.waitFor(AX.Transcript.Summary.actionItem(0)), contains: "Try a longer recording — Karan")
        app.scrollTo(AX.Transcript.Summary.checkDetails)
        app.scrollTo(AX.Transcript.Summary.toggle, up: false).click()
        Wait.value(toggle, equals: "Collapsed")
        app.waitForGone(AX.Transcript.Summary.point(0))
    }

    /// The provenance line is the "Summarise Again With" menu: this Mac's ready model (the fake's Apple row);
    /// choosing it makes the summary again here, and the line then names this Mac.
    @MainActor func testSummariseAgainWithFromTheProvenanceLine() {
        let app = launch(card: 2)
        app.waitFor(AX.Transcript.Summary.section, timeout: 15)
        Wait.value(app.waitFor(AX.Transcript.Summary.state), equals: "ready")
        app.chooseFromPlainMenu(AX.Transcript.Summary.madeOn, item: "Apple’s model", id: AX.Transcript.Summary.model(0))
        Wait.until(app.waitFor(AX.Transcript.title), "label == %@", "Conversation summary", timeout: 30,
                   "The automatic title follows the new summary")
        Wait.value(app.element(AX.Transcript.Summary.state), equals: "ready", timeout: 30)
        Wait.label(app.waitFor(AX.Transcript.Summary.madeOn), equals: "Made by Apple’s model on this Mac.")
    }

    /// Copy Summary in the Copy control's menu: the title as shown, then the summary as plain text.
    @MainActor func testCopySummaryPutsTheTitleAndTheSummaryOnTheClipboard() {
        let app = launch(card: 2)
        app.waitFor(AX.Transcript.Summary.section, timeout: 15)
        let marker = "MacSummaryTests \(UUID().uuidString)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(marker, forType: .string)
        app.chooseFromMenu(AX.Transcript.copyButton, item: "Copy Summary", id: AX.Transcript.CopyMenu.summary)
        Wait.label(app.element(AX.Transcript.copiedToast), equals: "Summary copied", timeout: 5)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { (NSPasteboard.general.string(forType: .string) ?? marker) != marker }
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 5), .completed, "Nothing was copied")
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(text.hasPrefix("Testing the transcription app\n\nLiam and Karan checked"), text)
        XCTAssertTrue(text.contains("Key points\n- The app labelled both voices by itself."), text)
        XCTAssertTrue(text.contains("Action items\n- Try a longer recording — Karan\n- Check the speaker labels"), text)
    }

    /// ⋯ Summarise Again remakes the summary here; the automatic title follows, and the new summary says it was made
    /// on this Mac (the view's own device id, `SummaryJobs.deviceID`; M14 review).
    @MainActor func testSummariseAgainFromTheMoreMenu() {
        let app = launch(card: 2)
        app.waitFor(AX.Transcript.Summary.section, timeout: 15)
        Wait.value(app.waitFor(AX.Transcript.Summary.state), equals: "ready")
        app.chooseFromPlainMenu(AX.Transcript.moreButton, item: "Summarise Again", id: AX.Transcript.Menu.summariseAgain)
        Wait.value(app.element(AX.Transcript.Summary.state), equals: "ready", timeout: 30)
        Wait.until(app.waitFor(AX.Transcript.title), "label == %@", "Conversation summary", timeout: 30,
                   "The automatic title follows the new summary")
        Wait.label(app.scrollTo(AX.Transcript.Summary.madeOn), equals: "Made by Apple’s model on this Mac.")
    }

    /// A summary from a newer version: the line, and neither Copy Summary nor Summarise Again.
    @MainActor func testANewerSummaryIsNotShownOrReplaced() {
        let app = launch(card: 0)
        app.waitFor(AX.Transcript.Summary.section, timeout: 15)
        Wait.value(app.waitFor(AX.Transcript.Summary.state), equals: "newer")
        Wait.label(app.waitFor(AX.Transcript.Summary.status), equals: "Update Transcribe to read this summary.")
        app.waitFor(AX.Transcript.moreButton).click()
        app.menuItems.firstMatch.waitForExistence(timeout: 5)
        XCTAssertFalse(app.menuItems["Summarise Again"].exists, "A newer summary is never replaced")
        app.typeKey(.escape, modifierFlags: [])
        // The Copy control's menu (a long press: a click copies) offers no Copy Summary for it.
        app.openPrimaryActionMenu(AX.Transcript.copyButton)
        XCTAssertTrue(app.menuItems["Copy Text Only"].waitForExistence(timeout: 5)
                      || app.element(AX.Transcript.CopyMenu.textOnly).waitForExistence(timeout: 2), "The Copy menu opened")
        XCTAssertFalse(app.menuItems["Copy Summary"].exists, "A summary this build can't read isn't copied")
        XCTAssertFalse(app.element(AX.Transcript.CopyMenu.summary).exists, "A summary this build can't read isn't copied")
        app.typeKey(.escape, modifierFlags: [])
    }
}
