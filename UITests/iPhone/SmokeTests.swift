import XCTest

/// Skeleton smoke test: launches with the fake engine and the `library` seed and finds home in the tab shell.
final class SmokeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The tab shell: Recordings, People, the record key, Search and Settings from left to right in the bar at the
    /// bottom, the key in the middle; home shows the seed's three recordings newest first.
    @MainActor func testLibraryLaunchesWithFakeEngine() {
        let app = UITestApp.launch(seed: "library")
        app.portBWaitForHome(timeout: 20)
        let window = app.windows.firstMatch.frame
        let order = [AX.Tabs.recordings, AX.Tabs.people, AX.Home.recordKey, AX.Tabs.search, AX.Tabs.settings]
        for id in order {
            let e = app.waitFor(id)
            XCTAssertGreaterThan(e.frame.minY, window.height * 0.75, "\(id) sits in the bar at the bottom")
        }
        for (left, right) in zip(order, order.dropFirst()) {
            XCTAssertLessThan(app.element(left).frame.midX, app.element(right).frame.midX, "\(left) is left of \(right)")
        }
        XCTAssertEqual(app.element(AX.Home.recordKey).frame.midX, window.midX, accuracy: 4, "The key is centred")
        // The library seed has three recordings, newest first.
        app.waitFor(AX.Home.row(0), timeout: 20)
        app.waitFor(AX.Home.row(2))
        XCTAssertFalse(app.element(AX.Home.row(3)).exists)
    }

    /// A row opens its transcript: the turns, the speakers' chips (Liam, then Karan), the turn's name and Copy.
    @MainActor func testCardOpensTranscript() {
        let app = UITestApp.launch(seed: "library")
        app.portBOpenRow(1)
        app.waitFor(AX.Transcript.turn(0))
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Karan")
        // A chip's label is the name, with ", recognised automatically" when it was auto-labelled.
        Wait.until(app.waitFor(AX.Transcript.chip(0)), "label BEGINSWITH %@", "Liam")
        Wait.until(app.waitFor(AX.Transcript.chip(1)), "label BEGINSWITH %@", "Karan")
        app.waitFor(AX.Transcript.copyButton)
    }
}
