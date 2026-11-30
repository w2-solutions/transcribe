import XCTest

/// First launch: the models ship in the app; only the on-device setup runs (`firstRun`: fake models `missing`, a
/// slow first prepare, 20 s at `demo` speed, short steps first: voice recognition 0.5 s, speaker separation 0.5 s,
/// transcription 19 s). The Library shows the setup card from 1.5 s into setup until it is ready.
final class FirstRunFlowTests: FlowTestCase {
    private let headline = AX.Setup.id(AX.Setup.library, .headline)
    private let step = AX.Setup.id(AX.Setup.library, .step)
    private let progress = AX.Setup.id(AX.Setup.library, .progress)

    /// The setup bar's value, "34%" → 34 (-1 when unreadable).
    @MainActor private func percent(_ element: XCUIElement) -> Int {
        Int(((element.value as? String) ?? "").replacingOccurrences(of: "%", with: "")) ?? -1
    }

    /// The first element with this identifier in an accessibility snapshot.
    private func find(_ id: String, in node: XCUIElementSnapshot) -> XCUIElementSnapshot? {
        if node.identifier == id { return node }
        for child in node.children { if let hit = find(id, in: child) { return hit } }
        return nil
    }

    /// Every query here costs about a second on a simulator clone, and setup lasts 20 s, so each element is read
    /// once (no separate wait before a label check) and the step 3 check, the longest stage (19 s), comes last.
    @MainActor func testFirstLaunchShowsSetupProgress() {
        let app = UITestApp.launch(seed: "firstRun", speed: "demo")
        app.waitFor(AX.Library.modelsCard, timeout: 20)
        Wait.label(app.element(headline), contains: "Getting ready on this iPhone")
        // Steps 1 and 2 last 1 s together, before the card shows; then "Setting up transcription" (no step count).
        Wait.label(app.element(step), contains: "Setting up")
        // A first install has no times measured on this device: the hedged line, never a time left.
        Wait.label(app.element(AX.Setup.id(AX.Setup.library, .typicalTime)), contains: "can take a little while")
        XCTAssertFalse(app.element(AX.Setup.id(AX.Setup.library, .timeLeft)).exists, "No time left on a first install")
        Wait.label(app.element(AX.Setup.id(AX.Setup.library, .recordNote)), contains: "You can record now")
        // The card on the Library is brief: one note; the once-only and keep-open notes are in the setup sheet.
        XCTAssertFalse(app.element(AX.Setup.id(AX.Setup.library, .onceNote)).exists, "No once-only note on the Library")
        XCTAssertFalse(app.element(AX.Setup.id(AX.Setup.library, .keepOpenNote)).exists, "No keep-open note on the Library")
        XCTAssertFalse(app.element(AX.Library.emptyState).label.contains("Tap the record button"),
                       "The empty lines under the card do not repeat \"You can record now\"")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Download")).firstMatch.exists,
                       "Nothing to download")

        let bar = app.element(progress)
        let first = percent(bar)
        XCTAssertGreaterThanOrEqual(first, 0, "The bar reads as a percentage: \(String(describing: bar.value))")
        Wait.check(bar, "the bar moves on from \(first)%", timeout: 6) { self.percent($0) > first }

        Wait.check(app.element(step), "the transcription step, with no step count", timeout: 15) {
            $0.label.contains("Setting up transcription") && !$0.label.contains("Step")
        }

        // Ready: the card says so briefly, then goes.
        app.waitForGone(AX.Library.modelsCard, timeout: 30)
        assertModelsReadyInSettings(app)
    }

    /// Settings → Speech models reads "Ready" (redesign §2.6: the row no longer names the model), and its screen says
    /// both models are included and ready.
    @MainActor private func assertModelsReadyInSettings(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.openSettings(file: file, line: line)
        let row = app.scrollTo(AX.Settings.modelRow, file: file, line: line)
        Wait.check(row, "the models row reads Ready", timeout: 10, file: file, line: line) {
            $0.label.contains("Ready") && !$0.label.contains("Getting ready")
        }
        row.press()
        app.waitFor(AX.ModelSettings.screen, file: file, line: line)
        Wait.label(app.waitFor(AX.ModelSettings.speechRow, file: file, line: line), contains: "Included · Ready",
                   file: file, line: line)
    }

    /// A recording made during setup waits, says so, then finishes on its own once setup is done.
    @MainActor func testRecordingWaitsForFirstPrepare() {
        let app = UITestApp.launch(seed: "firstRun", script: "newVoices", speed: "demo")
        app.waitFor(AX.Library.recordButton, timeout: 20).press()
        app.waitFor(AX.Recording.screen)
        Wait.label(app.waitFor(AX.Recording.liveTextNote), contains: "Live text starts when setup finishes.")
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.label, timeout: 5)
        app.element(AX.Recording.stopButton).press()

        // The processing screen's waiting state is checked in testAWaitingRecordingShowsThatNothingHasStarted: setup
        // lasts 20 s, and every read here (about a second each) brings the Library checks closer to its end.
        app.waitFor(AX.Transcript.screen)

        // Back on the Library the recording's row waits, and setup shows as the status capsule (the library is no
        // longer empty), whose sheet counts the waiting recording. The row is read in one snapshot, at once.
        app.goBack()
        let capsule = app.waitFor(AX.Library.modelsCard)
        guard let screen = try? app.snapshot() else { return XCTFail("No accessibility snapshot") }
        let row = find(AX.Library.cardStatus(0), in: screen)
        XCTAssertEqual(row?.value as? String, "waiting", "The row waits for setup")
        XCTAssertTrue(row?.label.contains("Waiting for setup") == true, row?.label ?? "<no row status>")
        capsule.press()
        app.waitFor(AX.Library.setupSheet)
        Wait.label(app.element(AX.Setup.id(AX.Setup.library, .waitingNote)),
                   contains: "1 recording will be processed when setup finishes.")

        // The setup sheet closes itself once setup is ready, and the waiting recording finishes on its own.
        app.waitForGone(AX.Library.setupSheet, timeout: 45)
        app.waitForFinished(card: 0)
        app.waitForGone(AX.Library.modelsCard, timeout: 10)
        app.openCard(0)
        app.waitFor(AX.Transcript.screen)
        // Two unnamed speakers, named quietly in the header (no banner).
        Wait.label(app.waitFor(AX.Transcript.speaker(1), timeout: 10), equals: "Speaker 1")
        Wait.label(app.waitFor(AX.Transcript.speaker(2)), equals: "Speaker 2")
        XCTAssertFalse(app.element(AX.Transcript.newVoicesBanner).exists, "No new-voices banner")
    }

    /// While a recording waits for setup nothing of it has started: no step row spins, the setup line is labelled
    /// as setup, the transcript placeholder does not promise "a moment", and the leave button says where it goes.
    /// Its own test, so these reads (about a second each) do not delay the Library checks above past the setup.
    @MainActor func testAWaitingRecordingShowsThatNothingHasStarted() {
        let app = UITestApp.launch(seed: "firstRun", script: "newVoices", speed: "demo")
        app.waitFor(AX.Library.recordButton, timeout: 20).press()
        app.waitFor(AX.Recording.screen)
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.label, timeout: 5)
        app.element(AX.Recording.stopButton).press()
        Wait.label(app.waitFor(AX.Processing.heading), contains: "Waiting for setup to finish")
        // One snapshot of the whole screen, read at once: element queries take a second or more each here, and
        // setup would be over before a chain of them finished.
        guard let screen = try? app.snapshot() else { return XCTFail("No accessibility snapshot") }
        func text(_ id: String) -> String { find(id, in: screen).map { "\($0.label)|\($0.value ?? "")" } ?? "<missing>" }
        XCTAssertTrue(text(AX.Processing.heading).contains("Waiting for setup to finish"),
                      "still waiting when read: \(text(AX.Processing.heading))")
        for slug in ["transcribing", "separating", "matching"] {
            XCTAssertEqual(find(AX.Processing.step(slug), in: screen)?.value as? String, "waiting", "\(slug) waits")
        }
        XCTAssertTrue(text(AX.Processing.continueInBackground).contains("Back to Recordings"),
                      text(AX.Processing.continueInBackground))
        XCTAssertTrue(text(AX.Transcript.pendingPlaceholder).contains("Transcribing starts when setup finishes."),
                      text(AX.Transcript.pendingPlaceholder))
        XCTAssertTrue(text(AX.Setup.id(AX.Setup.processing, .step)).contains("Setup in progress"),
                      text(AX.Setup.id(AX.Setup.processing, .step)))
        XCTAssertNotNil(find(AX.Setup.id(AX.Setup.processing, .progress), in: screen), "The setup bar shows while waiting")
        // Then it is processed on its own.
        app.waitForGone(AX.Setup.id(AX.Setup.processing, .progress), timeout: 40)
    }

    /// A relaunch of the same install prepares warm (well under the reveal delay): no card, no flash.
    @MainActor func testWarmLaunchShowsNoSetupCard() {
        let app = UITestApp.launch(seed: "library", speed: "demo")
        app.waitFor(AX.Library.card(0), timeout: 20)
        let card = app.element(AX.Library.modelsCard)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: card)
        XCTAssertEqual(XCTWaiter().wait(for: [appeared], timeout: 3), .timedOut, "No setup card on a warm launch")
        assertModelsReadyInSettings(app)
    }

    /// Leaving mid-setup: setup pauses while away and carries on from where it was on return.
    ///
    /// The app holds a short background task while it prepares, and the simulator grants it (about 30 s), so the
    /// running stage keeps going while the app is away. The simulator build has no Background Inference, so, as on a
    /// phone without it, a Neural Engine stage that ran while the app was away is dropped and setup pauses. The app
    /// leaves during transcription (step 3, 19 s), the long stage, and comes back before it ends; the stage then
    /// ends in front, is dropped, and setup carries on at once, warm ("Carrying on where it left off." shows only
    /// briefly, with the share of the bar earned so far kept), so the card may already be gone when it is checked.
    @MainActor func testSetupCarriesOnAfterLeaving() {
        let app = UITestApp.launch(seed: "firstRun", speed: "demo")
        app.waitFor(AX.Library.modelsCard, timeout: 20)
        Wait.label(app.element(step), contains: "Setting up transcription")
        XCUIDevice.shared.press(.home)
        // Away for a while (the short task keeps the app running meanwhile; it is not suspended).
        _ = app.wait(for: .runningBackgroundSuspended, timeout: 10)
        app.activate()

        let resumed = app.element(AX.Setup.id(AX.Setup.library, .resumedNote))
        let card = app.element(AX.Library.modelsCard)
        let either = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { resumed.exists || !card.exists }
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [either], timeout: 20), .completed, "setup carried on after the return")
        if resumed.exists {
            XCTAssertTrue(resumed.label.contains("Carrying on where it left off."))
            let after = percent(app.element(progress))
            XCTAssertGreaterThanOrEqual(after, 25, "The work done before leaving is kept (\(after)%)")
        }
        app.waitForGone(AX.Library.modelsCard, timeout: 40)
        assertModelsReadyInSettings(app)
    }
}
