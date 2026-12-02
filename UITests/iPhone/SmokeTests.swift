import XCTest

/// Skeleton smoke test: launches with the fake engine and the `library` seed and finds the Library.
final class SmokeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The Library: the "Recordings" title with the Settings gear at the top, the dock (Search, the record key,
    /// Voices) at the bottom, and the seed's three recordings newest first.
    @MainActor func testLibraryLaunchesWithFakeEngine() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.screen, timeout: 20)
        let bar = app.navigationBars["Recordings"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "Library title missing")
        let gear = app.element(AX.Library.settingsButton)
        XCTAssertTrue(gear.exists)
        XCTAssertTrue(bar.frame.intersects(gear.frame), "The Settings gear is in the navigation bar")
        let window = app.windows.firstMatch.frame
        for id in [AX.Library.searchButton, AX.Library.recordButton, AX.Library.voicesButton] {
            let e = app.element(id)
            XCTAssertTrue(e.exists, "\(id) missing")
            XCTAssertGreaterThan(e.frame.minY, window.height * 0.75, "\(id) sits in the dock at the bottom")
        }
        // Search, record, Voices from left to right, the key in the middle.
        XCTAssertLessThan(app.element(AX.Library.searchButton).frame.midX, app.element(AX.Library.recordButton).frame.midX)
        XCTAssertLessThan(app.element(AX.Library.recordButton).frame.midX, app.element(AX.Library.voicesButton).frame.midX)
        XCTAssertEqual(app.element(AX.Library.recordButton).frame.midX, window.midX, accuracy: 4, "The key is centred")
        // The library seed has three recordings, newest first.
        app.waitFor(AX.Library.card(0))
        app.waitFor(AX.Library.card(2))
        XCTAssertFalse(app.element(AX.Library.card(3)).exists)
    }

    @MainActor func testCardOpensTranscript() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.card(1), timeout: 20).press()
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.turn(0))
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Karan")
        Wait.label(app.waitFor(AX.Transcript.speaker(1)), equals: "Liam")
        Wait.label(app.waitFor(AX.Transcript.speaker(2)), equals: "Karan")
        app.waitFor(AX.Transcript.copyButton)
    }
}
