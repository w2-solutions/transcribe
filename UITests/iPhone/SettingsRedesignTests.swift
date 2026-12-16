import XCTest

/// The redesigned iPhone Settings (redesign of 2026-12-16, tranche 2.10; `settings-redesign.md` "As built (tranche
/// 2.10)"): the Settings tab of the new home (`-newHome`) over the canvas seed and the fake iCloud's canvas sharing
/// scenario (sync on, Sam accepted this account's share, Sam shares one recording with it). Never CloudKit.
final class SettingsRedesignTests: FlowTestCase {
    @MainActor private func launchSettings() -> XCUIApplication {
        // Automatic summaries off: the fake model would retitle recordings while the pages are read.
        let app = UITestApp.launch(seed: "canvas", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "canvas", "TRANSCRIBE_SUMMARIES": "off"],
                                   extraArguments: ["-newHome"])
        app.waitFor(AX.Tabs.settings, timeout: 30).press()
        app.waitFor(AX.Settings.root, timeout: 20)
        return app
    }

    /// The root: "Where your recordings are" with This iPhone, iCloud and Sharing, then the area rows with their
    /// states (`SettingsOverview`).
    @MainActor func testRootShowsWhereCardAndRows() {
        let app = launchSettings()
        app.waitFor(AX.Settings.whereCard)
        Wait.value(app.waitFor(AX.Settings.whereStep("device")), equals: "All audio is processed on this device.")
        Wait.value(app.waitFor(AX.Settings.whereStep("icloud")), in: ["On · Up to date", "On · Syncing…"], timeout: 30)
        Wait.value(app.waitFor(AX.Settings.whereStep("sharing")), equals: "1 person · Receiving from Sam", timeout: 30)
        Wait.value(app.scrollTo(AX.Settings.row("recording")), equals: "Language and speakers")
        Wait.value(app.scrollTo(AX.Settings.row("general")), equals: "Appearance and copying")
        XCTAssertTrue(app.scrollTo(AX.Settings.row("about")).exists, "About")
    }

    /// This iPhone opens Recording: Language, the two switches, and the speech models with their state.
    @MainActor func testThisIPhoneOpensRecordingWithSpeechModels() {
        let app = launchSettings()
        app.waitFor(AX.Settings.whereStep("device")).press()
        app.waitFor(AX.Settings.screen)
        XCTAssertTrue(app.navigationBars["Recording"].waitForExistence(timeout: 5), "The Recording page")
        app.waitFor(AX.Settings.languageRow)
        app.waitFor(AX.Settings.identifySpeakers)
        app.waitFor(AX.Settings.recogniseVoices)
        app.scrollTo(AX.Settings.modelRow)
        Wait.label(app.scrollTo(AX.Settings2.separationRow), contains: "Included · Ready", timeout: 30)
        XCTAssertFalse(app.element(AX.Settings2.speechModelsTryAgain).exists, "No Try Again while the models are ready")
    }

    /// General holds the appearance, copy and filler rows and Tag icons; About holds the version, Acknowledgements and
    /// the troubleshooting rows, and copying the matching log shows the toast.
    @MainActor func testGeneralAndAboutPages() {
        let app = launchSettings()
        app.scrollTo(AX.Settings.row("general")).press()
        XCTAssertTrue(app.navigationBars["General"].waitForExistence(timeout: 5), "The General page")
        app.waitFor(AX.Settings.appearanceRow)
        app.waitFor(AX.Settings.autoCopyRow)
        app.waitFor(AX.Settings.removeFillers)
        app.scrollTo(AX.Settings.tagIconsRow)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.scrollTo(AX.Settings.row("about")).press()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5), "The About page")
        app.waitFor(AX.Settings.versionRow)
        app.waitFor(AX.Settings.acknowledgementsRow)
        app.scrollTo(AX.Settings.copyMatchLogRow).press()
        app.waitFor(AX.Settings.copiedToast)
    }

    /// iCloud opens the iCloud page: the switches, Sync Now and Remove iCloud Copy… alone at the end.
    @MainActor func testICloudStepOpensTheICloudPage() {
        let app = launchSettings()
        app.waitFor(AX.Settings.whereStep("icloud")).press()
        app.waitFor(AX.Sync.section, timeout: 20)
        Wait.value(app.waitFor(AX.Sync.master), equals: "1")
        app.waitFor(AX.Sync.audio)
        app.scrollTo(AX.Sync.now)
        app.scrollTo(AX.Sync.removeCloud)
    }

    /// Sharing lists Sam (accepted) under the people shared with and as a sender; Sam's row opens the person page.
    @MainActor func testSharingStepOpensThePersonPage() {
        let app = launchSettings()
        app.waitFor(AX.Settings.whereStep("sharing")).press()
        app.waitFor(AX.Sharing.section, timeout: 20)
        let sam = app.waitFor(AX.Sharing.person(0), timeout: 20)
        Wait.value(sam, equals: "Accepted", timeout: 30)
        Wait.label(sam, contains: "Sam")
        app.scrollTo(AX.Sharing.sender(0))
        app.scrollTo(AX.Sharing.addPerson)
        app.scrollTo(AX.Sharing.person(0)).press()
        app.waitFor(AX.Sharing.PersonDetail.screen, timeout: 10)
        app.waitFor(AX.Sharing.PersonDetail.senderName)
    }
}
