import XCTest

/// Settings → iCloud on the iPhone (§8.6; a page of its own, opened by the where card's iCloud step or the route
/// `settings:icloud`), over the fake iCloud (`TRANSCRIBE_SYNC=fake:<scenario>`; never CloudKit):
/// the switch is off by default and says what syncs, turning it on joins, turning it off asks whether to keep the
/// iCloud copy, and the paused states read plainly. Sync audio (on by default, acting only while sync is on) moves
/// the audio of recordings made on another device: it downloads on Wi-Fi, waits on mobile data until Download Now,
/// and a device that synced before audio sync came in is told once.
final class SyncSettingsFlowTests: FlowTestCase {
    @MainActor private func launchSettings(sync: String, seed: String = "library",
                                           extraEnvironment: [String: String] = [:]) -> XCUIApplication {
        let app = UITestApp.launch(seed: seed, route: "settings:icloud", sync: sync, extraEnvironment: extraEnvironment)
        app.waitFor(AX.Sync.master, timeout: 20)
        XCTAssertTrue(app.navigationBars["iCloud"].exists, "The iCloud page")
        return app
    }

    /// The privacy text is on the About page (its first sentence, then "More"): from the iCloud page, back to the
    /// Settings root, into About, and the text shown whole.
    @MainActor private func privacyOnAbout(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        app.goBack()
        app.waitFor(AX.Settings.root, file: file, line: line)
        app.portBOpenSettingsRow("about", file: file, line: line)
        let privacy = app.scrollTo(AX.Settings.privacyDetail, file: file, line: line)
        if (privacy.value as? String) == "collapsed" {
            privacy.press()
            Wait.value(privacy, equals: "expanded", file: file, line: line)
        }
        return privacy
    }

    /// From the About page back to the iCloud page, through the Settings root's iCloud step.
    @MainActor private func backToICloud(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.goBack()
        app.waitFor(AX.Settings.root, file: file, line: line)
        app.portBOpenSettingsStep("icloud", file: file, line: line)
        app.waitFor(AX.Sync.master, file: file, line: line)
    }

    @MainActor func testSwitchIsOffByDefaultAndSaysWhatSyncs() {
        let app = launchSettings(sync: "fresh")
        let master = app.scrollTo(AX.Sync.master)
        XCTAssertFalse(master.isOn, "Sync with iCloud is off until the user turns it on")
        // Sync audio shows its stored value (on) while sync is off, but cannot be changed until sync is on.
        let audio = app.scrollTo(AX.Sync.audio)
        Wait.switchState(audio, on: true)
        Wait.check(audio, "Sync audio disabled while sync is off") { !$0.toggleControl.isEnabled }
        let explanation = app.scrollTo(AX.Sync.explanation)
        // The footnote shows its first two sentences; a tap shows the rest (`SettingsPagesModel.iCloudFootnote`).
        Wait.value(explanation, equals: "collapsed")
        explanation.press()
        Wait.value(explanation, equals: "expanded")
        for part in ["Transcripts, summaries, audio, speaker labels, tags and voice profiles sync through your private iCloud",
                     "Audio moves on Wi-Fi as a compressed copy",
                     "A voice learned on another device is asked about first"] {
            Wait.label(explanation, contains: part)
        }
        XCTAssertFalse(app.element(AX.Sync.status).exists, "No status line while sync is off")
        XCTAssertFalse(app.element(AX.Sync.audioStatus).exists, "No audio status line while sync is off")
        XCTAssertFalse(app.element(AX.Sync.now).exists)
        XCTAssertFalse(app.element(AX.Sync.removeCloud).exists)
    }

    @MainActor func testSyncAudioFollowsTheMasterSwitchAndChangesTheExplanation() {
        let app = launchSettings(sync: "fresh")
        app.scrollTo(AX.Sync.master).flipSwitch()
        Wait.label(app.waitFor(AX.Sync.status), contains: "Up to date", timeout: 15)
        let audio = app.scrollTo(AX.Sync.audio)
        Wait.check(audio, "Sync audio enabled while sync is on") { $0.toggleControl.isEnabled }
        Wait.switchState(audio, on: true)
        app.waitFor(AX.Sync.audioStatus, timeout: 15)

        // Off: nothing is deleted anywhere, and the explanation says what that means.
        audio.flipSwitch()
        Wait.switchState(audio, on: false)
        app.waitForGone(AX.Sync.audioStatus)
        Wait.label(app.scrollTo(AX.Sync.explanation), contains: "With Sync audio off")
        Wait.label(privacyOnAbout(app), contains: "With Sync audio off, new audio stays on this iPhone")

        // On again.
        backToICloud(app)
        let again = app.scrollTo(AX.Sync.audio)
        again.flipSwitch()
        Wait.switchState(again, on: true)
        Wait.label(app.scrollTo(AX.Sync.explanation), contains: "Transcripts, summaries, audio, speaker labels")
    }

    @MainActor func testTurnOnThenOffKeepingTheICloudCopy() {
        let app = launchSettings(sync: "fresh")
        let master = app.scrollTo(AX.Sync.master)
        master.flipSwitch()
        Wait.switchState(master, on: true)
        Wait.label(app.waitFor(AX.Sync.status), contains: "Up to date", timeout: 15)
        app.scrollTo(AX.Sync.now)
        app.scrollTo(AX.Sync.removeCloud)

        // Off asks first, offering both choices. (The iOS 27 dialog is a popover: no Cancel button, a tap outside
        // dismisses it. The Mac test covers Cancel.)
        app.scrollTo(AX.Sync.master).flipSwitch()
        app.waitFor(AX.Sync.Leave.remove)
        app.waitFor(AX.Sync.Leave.keep).press()
        Wait.switchState(master, on: false)
        app.waitForGone(AX.Sync.status)
    }

    @MainActor func testTurnOffAndRemoveTheICloudCopy() {
        let app = launchSettings(sync: "fresh")
        let master = app.scrollTo(AX.Sync.master)
        master.flipSwitch()
        Wait.label(app.waitFor(AX.Sync.status), contains: "Up to date", timeout: 15)

        app.scrollTo(AX.Sync.master).flipSwitch()
        app.waitFor(AX.Sync.Leave.remove).press()
        Wait.switchState(master, on: false)
        app.waitForGone(AX.Sync.status)

        // On again: this device's library goes up to the (now empty) iCloud again.
        master.flipSwitch()
        Wait.label(app.waitFor(AX.Sync.status), contains: "Up to date", timeout: 15)
    }

    @MainActor func testSignedOutReadsPlainly() {
        let app = launchSettings(sync: "signedOut")
        let master = app.scrollTo(AX.Sync.master)
        Wait.switchState(master, on: true)
        Wait.label(app.waitFor(AX.Sync.status), contains: "Not signed in to iCloud")
    }

    @MainActor func testAccountChangeAsksBeforeUploading() {
        let app = launchSettings(sync: "accountSwitched")
        // The question comes up by itself at launch; keeping sync paused leaves a way back in Settings.
        app.waitFor(AX.Sync.Account.sheet, timeout: 15)
        app.waitFor(AX.Sync.Account.keepPaused).press()
        app.waitForGone(AX.Sync.Account.sheet)
        Wait.label(app.scrollTo(AX.Sync.status), contains: "different iCloud account")

        app.scrollTo(AX.Sync.review).press()
        app.waitFor(AX.Sync.Account.merge).press()
        app.waitForGone(AX.Sync.Account.sheet)
        Wait.label(app.scrollTo(AX.Sync.status), contains: "Up to date", timeout: 15)
    }

    /// Sync trouble shows on home as the Now card's notice line (`home-timeline.md` "The Now card"; it replaces the
    /// Library's capsule above the dock), never a banner: with the account question kept for later it reads "iCloud
    /// needs a decision" and opens the question again; answered, it goes. Healthy sync shows no card.
    @MainActor func testSyncQuestionShowsTheLibraryCapsule() {
        let app = UITestApp.launch(seed: "library", sync: "accountSwitched")
        app.waitFor(AX.Sync.Account.sheet, timeout: 20)
        app.waitFor(AX.Sync.Account.keepPaused).press()
        app.waitForGone(AX.Sync.Account.sheet)
        app.portBWaitForHome()
        let notice = app.waitFor(AX.NowCard.notice)
        Wait.value(notice, equals: "syncQuestion")
        Wait.label(notice, contains: "iCloud needs a decision")
        XCTAssertLessThan(notice.frame.maxY, app.element(AX.Home.row(0)).frame.minY, "The card sits above the rows")
        notice.press()
        app.waitFor(AX.Sync.Account.sheet)
        app.waitFor(AX.Sync.Account.merge).press()
        app.waitForGone(AX.Sync.Account.sheet)
        app.waitForGone(AX.NowCard.notice, timeout: 15)

        // Healthy sync: no card.
        let healthy = UITestApp.launch(seed: "library", sync: "fresh")
        healthy.portBWaitForHome()
        healthy.waitFor(AX.Home.row(2), timeout: 20)
        XCTAssertFalse(healthy.element(AX.NowCard.notice).exists, "No notice while sync is fine")
        XCTAssertFalse(healthy.element(AX.NowCard.card).exists, "No Now card at all")
    }

    /// The where card's iCloud step and the About page's privacy text follow the switch.
    @MainActor func testPrivacyFollowsTheSwitch() {
        let app = UITestApp.launch(seed: "library", sync: "fresh")
        app.portBWaitForHome()
        app.portBOpenSettings()
        Wait.value(app.waitFor(AX.Settings.whereStep("icloud"), timeout: 20), equals: "Off")
        app.portBOpenSettingsRow("about")
        let local = app.scrollTo(AX.Settings.privacyDetail)
        Wait.label(local, contains: "Audio, transcripts, summaries and voice profiles are stored only on this iPhone.")
        backToICloud(app)
        app.scrollTo(AX.Sync.master).flipSwitch()
        Wait.label(app.waitFor(AX.Sync.status), contains: "Up to date", timeout: 15)
        // Sync audio is on by default, so audio goes to iCloud too.
        Wait.label(privacyOnAbout(app),
                   contains: "Audio, transcripts, summaries, speaker labels, tags and voice profiles sync through your private iCloud")
        app.goBack()
        Wait.value(app.waitFor(AX.Settings.whereStep("icloud")), equals: "On · Up to date")

        // With Sync audio off, only the audio stays here.
        let off = launchSettings(sync: "fresh", extraEnvironment: ["TRANSCRIBE_SYNC_AUDIO": "off"])
        off.scrollTo(AX.Sync.master).flipSwitch()
        Wait.label(off.waitFor(AX.Sync.status), contains: "Up to date", timeout: 15)
        Wait.switchState(off.scrollTo(AX.Sync.audio), on: false)
        Wait.label(privacyOnAbout(off), contains: "With Sync audio off, new audio stays on this iPhone")
    }

    /// Copy sync log is not on the iCloud page: it is under Troubleshooting, on the About page.
    @MainActor func testCopySyncLogIsUnderTroubleshooting() {
        let app = launchSettings(sync: "fresh")
        app.scrollTo(AX.Sync.explanation)
        XCTAssertFalse(app.element("sync.copyLog").exists, "No Copy sync log on the iCloud page")
        app.goBack()
        app.waitFor(AX.Settings.root)
        app.portBOpenSettingsRow("about")
        app.scrollTo("sync.copyLog").press()
        // Reading the app's log (OSLogStore) can hold the app for a while on a simulator, and the toast then shows for
        // only 2 s, so it is caught in one predicate (exists and reads "Log copied") rather than a wait and a read.
        Wait.until(app.element(AX.Settings.copiedToast), "exists == true AND label CONTAINS %@", "Log copied",
                   timeout: 30, "The Log copied toast")
    }

    /// A library synced from another iPhone whose audio is not in iCloud: the transcript says where the audio is and
    /// shows no player.
    @MainActor func testSyncedTranscriptHasNoPlayer() {
        let app = UITestApp.launch(seed: "empty", sync: "remoteLibrary")
        app.portBWaitForHome()
        app.portBOpenRow(0)
        let banner = app.waitFor(AX.Transcript.audioElsewhere)
        Wait.label(banner, contains: "Audio is on your other iPhone")
        // The audio line takes the player's place in the bottom slot, under the text.
        XCTAssertGreaterThan(banner.frame.minY, app.windows.firstMatch.frame.midY, "The audio line sits at the bottom")
        XCTAssertGreaterThan(banner.frame.minY, app.element(AX.Transcript.turn(0)).frame.minY)
        // Copy is at the top right, with or without audio.
        let copy = app.waitFor(AX.Transcript.copyButton)
        XCTAssertLessThan(copy.frame.midY, app.windows.firstMatch.frame.midY / 2, "Copy sits at the top")
        XCTAssertGreaterThan(copy.frame.midX, app.windows.firstMatch.frame.midX, "Copy sits on the right")
        XCTAssertFalse(app.element(AX.Transcript.player).exists, "No player without local audio")
    }

    /// The other iPhone's audio is in iCloud: on Wi-Fi it downloads by itself, the banner goes and the player plays it.
    @MainActor func testSyncedAudioDownloadsAndPlays() {
        let app = UITestApp.launch(seed: "empty", sync: "remoteLibraryWithAudio")
        app.portBWaitForHome()
        app.portBOpenRow(0)
        app.waitFor(AX.Transcript.player, timeout: 20)
        app.waitForGone(AX.Transcript.audioElsewhere)
        let play = app.waitFor(AX.Player.playButton)
        Wait.label(play, equals: "Play")
        play.press()
        Wait.label(play, equals: "Pause")
        play.press()
        Wait.label(play, equals: "Play")
    }

    /// On mobile data the audio waits for Wi-Fi; Download Now fetches it at once.
    @MainActor func testOnMobileDataAudioWaitsThenDownloadNow() {
        let app = UITestApp.launch(seed: "empty", sync: "remoteLibraryWithAudio",
                                   extraEnvironment: ["TRANSCRIBE_NETWORK": "cellular"])
        app.portBWaitForHome()
        app.portBOpenRow(0)
        Wait.label(app.waitFor(AX.Transcript.audioElsewhere, timeout: 15), contains: "It downloads on Wi-Fi", timeout: 15)
        XCTAssertFalse(app.element(AX.Transcript.player).exists, "No player until the audio is here")
        let action = app.waitFor(AX.Transcript.audioBannerAction)
        Wait.label(action, equals: "Download Now")
        action.press()
        app.waitFor(AX.Transcript.player, timeout: 20)
        app.waitForGone(AX.Transcript.audioElsewhere)
    }

    /// Remove iCloud Copy… with audio only in iCloud offers Download Audio First only while it can download: on mobile
    /// data it does (it goes over any network), with Sync audio off on this iPhone it does not (nothing would download).
    @MainActor func testDownloadAudioFirstOnlyWhenItCanDownload() {
        let app = launchSettings(sync: "remoteLibraryWithAudio", seed: "empty",
                                 extraEnvironment: ["TRANSCRIBE_NETWORK": "cellular"])
        Wait.label(app.scrollTo(AX.Sync.status), contains: "Up to date", timeout: 20)
        app.scrollTo(AX.Sync.removeCloud).press()
        app.waitFor(AX.Sync.removeCloudConfirm)
        app.waitFor(AX.Sync.downloadAudioFirst)

        let off = launchSettings(sync: "remoteLibraryWithAudio", seed: "empty",
                                 extraEnvironment: ["TRANSCRIBE_NETWORK": "cellular", "TRANSCRIBE_SYNC_AUDIO": "off"])
        Wait.label(off.scrollTo(AX.Sync.status), contains: "Up to date", timeout: 20)
        Wait.switchState(off.scrollTo(AX.Sync.audio), on: false)
        off.scrollTo(AX.Sync.removeCloud).press()
        off.waitFor(AX.Sync.removeCloudConfirm)
        XCTAssertFalse(off.element(AX.Sync.downloadAudioFirst).exists, "No Download Audio First while Sync audio is off")
    }

    /// A device that already synced before audio sync came in is told once, on home's Now card, that its audio now
    /// syncs; Turn Off turns Sync audio off on this device.
    @MainActor func testAudioIntroTurnOff() {
        let app = UITestApp.launch(seed: "empty", sync: "remoteLibraryWithAudio",
                                   extraEnvironment: ["TRANSCRIBE_SYNC_AUDIO": "intro"])
        app.portBWaitForHome()
        let card = app.waitFor(AX.NowCard.notice, timeout: 20)
        Wait.value(card, equals: "audioSyncIntro")
        Wait.label(card, contains: "Audio now syncs with iCloud")
        app.waitFor(AX.NowCard.noticeTurnOff).press()
        app.waitForGone(AX.NowCard.notice)

        app.portBOpenSettings()
        app.portBOpenSettingsStep("icloud")
        app.waitFor(AX.Sync.master)
        Wait.switchState(app.scrollTo(AX.Sync.audio), on: false)
        Wait.label(app.scrollTo(AX.Sync.explanation), contains: "With Sync audio off")
    }
}
