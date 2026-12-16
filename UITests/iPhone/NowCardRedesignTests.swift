import XCTest

/// The Now card on the new home (`-newHome`; tranche 2.2, `home-timeline.md` "The Now card" and "As built (tranche
/// 2.2)"), driven by the always-on fakes as `AlwaysOnFlowTests` is: absent when nothing is live, listening with its Save
/// pills, the panel from the options button, Keep going and Stop and save, and the grey paused card.
///
/// Every launch runs the real clock (`now: nil`), as `AlwaysOnFlowTests` explains: a 20-minute buffer reads "All 20" or,
/// a few seconds later, "All 21".
///
/// Needs tranche 2.1's home to place `NowCardView()` (not the skeleton's `NowCardView(card: NowCard())`) and to host
/// `homeAlwaysOnToast()`.
final class NowCardRedesignTests: FlowTestCase {
    /// Nothing live or waiting: no card, and the home starts at the list.
    @MainActor func testNoCardWhenNothingIsLive() {
        let app = launchHome()
        app.waitFor(AX.Home.recordKey, timeout: 20)
        XCTAssertFalse(app.element(AX.NowCard.card).waitForExistence(timeout: 2), "No Now card with nothing live")
    }

    /// Always-on listening with a 20-minute buffer: the ink card says so, with 5 min, 15 min and All N. A pill saves
    /// like the panel's button: the toast shows.
    @MainActor func testListeningCardSavesFromItsPills() {
        let app = launchHome(alwaysOn: "on,buffer:20")
        let card = app.waitFor(AX.NowCard.card, timeout: 20)
        Wait.value(card, equals: "listening", timeout: 15)
        Wait.label(app.waitFor(AX.NowCard.heading), contains: "Listening")
        app.waitFor(AX.NowCard.save5)
        app.waitFor(AX.NowCard.save15)
        Wait.label(app.waitFor(AX.NowCard.saveAll), contains: "Save all")

        app.element(AX.NowCard.save5).press()
        app.waitFor(AX.AlwaysOn.toast, timeout: 15)
    }

    /// The options button opens the restyled panel; Keep going turns the card into Keep going, whose Stop and save
    /// saves what it kept and leaves it listening.
    @MainActor func testOptionsOpenThePanelAndKeepGoingStopsAndSaves() {
        let app = launchHome(alwaysOn: "on,buffer:20")
        let card = app.waitFor(AX.NowCard.card, timeout: 20)
        Wait.value(card, equals: "listening", timeout: 15)

        app.waitFor(AX.NowCard.options).press()
        app.waitFor(AX.AlwaysOn.panel)
        Wait.label(app.waitFor(AX.AlwaysOn.panelStatus), contains: "Listening")
        app.waitFor(AX.AlwaysOn.save5)
        let keepGoing = app.scrollTo(AX.AlwaysOn.keepGoing)
        keepGoing.flipSwitch()
        Wait.switchState(app.element(AX.AlwaysOn.keepGoing), on: true)
        app.waitFor(AX.AlwaysOn.panelClose).press()
        app.waitForGone(AX.AlwaysOn.panel)

        Wait.value(app.element(AX.NowCard.card), equals: "keepGoing", timeout: 15)
        Wait.label(app.waitFor(AX.NowCard.heading), contains: "Keep going")
        app.waitFor(AX.NowCard.stopAndSave).press()
        Wait.value(app.element(AX.NowCard.card), equals: "listening", timeout: 20)
        app.waitFor(AX.AlwaysOn.toast, timeout: 15)
    }

    /// Low Power Mode pauses always-on: the grey card names why, and a tap opens the panel.
    @MainActor func testPausedCardOpensThePanel() {
        let app = launchHome(alwaysOn: "on", fact: "lowPower")
        let card = app.waitFor(AX.NowCard.card, timeout: 20)
        Wait.value(card, equals: "paused", timeout: 15)
        let open = app.waitFor(AX.NowCard.open)
        Wait.label(open, contains: "Low Power Mode")
        open.press()
        app.waitFor(AX.AlwaysOn.panel)
        Wait.label(app.waitFor(AX.AlwaysOn.panelStatus), contains: "Low Power Mode")
    }

    // MARK: Helpers

    @MainActor private func launchHome(alwaysOn: String? = nil, fact: String? = nil) -> XCUIApplication {
        var env: [String: String] = [:]
        if let alwaysOn { env["TRANSCRIBE_ALWAYS_ON"] = alwaysOn }
        if let fact { env["TRANSCRIBE_ALWAYS_ON_FACT"] = fact }
        return UITestApp.launch(seed: "empty", now: nil, extraEnvironment: env, extraArguments: ["-newHome"])
    }
}
