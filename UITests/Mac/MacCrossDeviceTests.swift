import XCTest

/// A voice learned on the iPhone, heard for the first time on the Mac (§7). Seed `karanFromIPhone`: the `library`
/// seed with Karan's samples (and the recordings they came from) heard on an iPhone; this store's channel is "mac".
/// Script `newVoices`: conversation B, Liam and Karan near their saved voices (0.90), Karan for 11.5 s of clean
/// speech. (The spec names `knownVoices`, but Karan speaks only 4.6 s in conversation A, under the 5 s needed to add
/// a sample, so confirming there teaches the Mac nothing.) `ChannelAwareStoreTests.macCrossDeviceFlowThroughTheFakeEngine`
/// runs the same flow in `swift test`.
///
/// Redesign: the "Recognised Liam and Karan" banner is gone. Recognised voices read as their plain names (a filled
/// chip, never "Karan?") in the speakers line and on the turns, and only a concrete question shows: the ask line.
/// Ported to the redesign of 2026-12-16 (tranche 3.3b): the recording list is the home's timeline.
final class MacCrossDeviceTests: FlowTestCase {
    @MainActor private func record(_ app: XCUIApplication, rows: Int) {
        // ⌘N records in the main window's detail pane (glass build of 2026-12-19).
        app.shortcut("n")
        app.waitForRecordingPane()
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.textValue, timeout: 5)
        app.element(AX.Recording.stopButton).click()
        app.waitForGone(AX.Recording.screen)
        app.waitFor(AX.Transcript.screen, timeout: 15)
        // The people chips and the ask's chip menus are on the inspector's Info tab while the inspector is drawn.
        app.showTranscriptInfo()
        app.portBWaitForFinished(row: 0, timeout: 15)
        app.assertCount(rows, of: AX.Home.row)
    }

    @MainActor func testVoiceFromTheIPhoneIsAskedOnceThenLearned() {
        let app = UITestApp.launch(seed: "karanFromIPhone", script: "newVoices", channel: "mac")
        app.portBWaitForHome()
        app.assertCount(3, of: AX.Home.row)

        // First Mac recording: Liam (learned on this Mac too) is recognised; Karan, learned only on the iPhone, is
        // asked about and not auto-labelled.
        record(app, rows: 4)
        Wait.label(app.waitFor(AX.Transcript.askBanner, timeout: 15), contains: "Karan")
        // The line says why it asks: Karan was named on the iPhone.
        Wait.label(app.waitFor(AX.Transcript.askDetail), contains: "iPhone")
        Wait.label(app.element(AX.Transcript.turnChip(0)), equals: "Liam")
        // The people chips (redesign: `transcript.chip.<i>`, in order of first speaking; label "Liam, recognised
        // automatically", "Karan?, suggested").
        Wait.label(app.element(AX.Transcript.chip(0)), contains: "Liam")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Karan?")
        Wait.label(app.element(AX.Transcript.chip(1)), contains: "Karan?")

        // The name sheet says the same: Karan was named on the iPhone.
        app.element(AX.Transcript.chip(1)).click()
        app.waitFor(AX.NamingPopover.moreButton).click()   // the naming popover, then its "More…"
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.askPrompt), contains: "Karan was named on your iPhone")
        app.element(AX.NameSpeaker.closeButton).click()
        app.waitForGone(AX.NameSpeaker.sheet)

        // Confirm: this stores a Mac sample for Karan.
        app.element(AX.Transcript.askYes).click()
        app.waitForGone(AX.Transcript.askBanner)
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")
        Wait.label(app.element(AX.Transcript.chip(1)), equals: "Karan")

        // Second Mac recording: Karan is now auto-labelled, with nothing to confirm and no banner about it.
        record(app, rows: 5)
        Wait.label(app.waitFor(AX.Transcript.chip(0), timeout: 15), contains: "Liam")
        Wait.label(app.element(AX.Transcript.chip(1)), equals: "Karan, recognised automatically")
        Wait.label(app.element(AX.Transcript.turnChip(0)), equals: "Liam")
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")
        XCTAssertFalse(app.element(AX.Transcript.askBanner).exists, "Karan is no longer asked about")
        XCTAssertFalse(app.element(RetiredAX.recognisedBanner).exists, "No “Recognised” banner")
    }
}
