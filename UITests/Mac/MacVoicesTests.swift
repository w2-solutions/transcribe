import XCTest

/// People → Voices on the Mac with the `askKaran` seed (Liam and Karan saved; recording D's Speaker 2 suggested as
/// Karan and recording C's Speaker 2 waiting for a name): the list (saved voices, then the collapsed "Unnamed voices"
/// group, with no badge anywhere), search, a profile in the detail column, rename, merge and Add Sample.
final class MacVoicesTests: FlowTestCase {
    @MainActor private func launchVoices() -> XCUIApplication {
        let app = UITestApp.launch(seed: "askKaran", route: "voices")
        app.waitFor(AX.Mac.voiceList, timeout: 20)
        return app
    }

    /// Saved voices by name, then "Unnamed voices · 2" collapsed (D's suggested Speaker 2 reads "Karan?", then C's
    /// Speaker 2), the privacy line, and no badge or count on the sidebar's Voices (redesign §1.3: nothing nags).
    @MainActor func testListShowsSavedAndWaitingVoices() {
        let app = launchVoices()
        app.waitFor(AX.Voices.profile("liam"))
        app.waitFor(AX.Voices.profile("karan"))
        Wait.label(app.waitFor(AX.Voices.privacyCard), contains: "this Mac only")
        app.waitFor(AX.Mac.detailEmpty)
        XCTAssertTrue(app.text("2 saved", in: app.waitFor(AX.Mac.listHeader)).exists, "The header counts saved voices")

        // The sidebar's Voices has no badge, and its label counts nothing.
        let sidebar = app.waitFor(AX.Mac.sidebarVoices)
        XCTAssertFalse(app.element(RetiredAX.sidebarVoicesBadge).exists, "No badge on Voices")
        XCTAssertFalse(sidebar.label.contains("waiting"), "The Voices item counts nothing: \(sidebar.label)")

        // The unnamed group starts collapsed and says how many it holds.
        Wait.label(app.waitFor(AX.Voices.waitingSection), equals: "Unnamed voices · 2")
        XCTAssertFalse(app.element(AX.Voices.waiting(0)).exists, "Collapsed until opened")
        app.openUnnamedVoices()
        app.waitFor(AX.Voices.waiting(1))
        XCTAssertFalse(app.element(AX.Voices.waiting(2)).exists)
        Wait.label(app.waitFor(AX.Voices.waitingName(0)), equals: "Name Karan?")
        Wait.label(app.waitFor(AX.Voices.waitingName(1)), equals: "Name Speaker 2")

        // "Name" on a waiting voice opens the name sheet over the main window.
        app.element(AX.Voices.waitingName(0)).click()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        app.element(AX.NameSpeaker.closeButton).click()
        app.waitForGone(AX.NameSpeaker.sheet)
    }

    /// The search field narrows the saved voices.
    @MainActor func testSearchNarrowsTheSavedVoices() {
        let app = launchVoices()
        app.waitFor(AX.Voices.profile("liam"))
        let field = app.waitFor(AX.Mac.voiceSearch)
        field.click()
        field.typeText("kar")
        app.waitFor(AX.Voices.profile("karan"))
        app.waitForGone(AX.Voices.profile("liam"))
    }

    @MainActor func testSelectingAVoiceShowsItsProfile() {
        let app = launchVoices()
        app.waitFor(AX.Voices.profile("karan")).click()
        app.waitFor(AX.VoiceDetail.screen)
        Wait.label(app.waitFor(AX.VoiceDetail.name), equals: "Karan")
        app.waitFor(AX.VoiceDetail.sample(0))

        app.element(AX.Voices.profile("liam")).click()
        Wait.label(app.element(AX.VoiceDetail.name), equals: "Liam")
    }

    @MainActor func testRename() {
        let app = launchVoices()
        app.waitFor(AX.Voices.profile("karan")).click()
        Wait.label(app.waitFor(AX.VoiceDetail.name), equals: "Karan")

        app.waitFor(AX.VoiceDetail.editButton).click()
        // The sheet's content carries the sheet identifier on the Mac (`macSheetIdentifier`).
        app.waitFor(AX.VoiceDetail.Edit.sheet)
        let field = app.waitFor(AX.VoiceDetail.Edit.nameField)
        field.click()
        field.typeKey(.rightArrow, modifierFlags: .command)     // the end of the name
        field.typeText(" S")
        Wait.check(field, "the name field to read Karan S") { ($0.value as? String) == "Karan S" }
        app.element(AX.VoiceDetail.Edit.saveButton).click()
        app.waitForGone(AX.VoiceDetail.Edit.nameField)

        Wait.label(app.element(AX.VoiceDetail.name), equals: "Karan S")
        app.waitFor(AX.Voices.profile("karan-s"))
        app.waitForGone(AX.Voices.profile("karan"))
    }

    @MainActor func testMergeIntoAnotherVoice() {
        let app = launchVoices()
        app.waitFor(AX.Voices.profile("karan")).click()
        app.waitFor(AX.VoiceDetail.screen)
        app.scrollTo(AX.VoiceDetail.mergeButton).click()

        app.waitFor(AX.VoiceDetail.Merge.sheet)
        app.waitFor(AX.VoiceDetail.Merge.target("liam")).click()
        app.button(AX.VoiceDetail.Merge.confirm, title: "Merge").click()

        // Karan is merged into Liam: one saved voice is left and the detail column is empty again.
        app.waitForGone(AX.VoiceDetail.Merge.target("liam"))
        app.waitForGone(AX.Voices.profile("karan"))
        app.waitFor(AX.Voices.profile("liam"))
        app.waitFor(AX.Mac.detailEmpty)
    }

    @MainActor func testAddSampleSheet() {
        let app = launchVoices()
        app.waitFor(AX.Voices.profile("karan")).click()
        app.waitFor(AX.VoiceDetail.screen)
        app.scrollTo(AX.VoiceDetail.addSample).click()
        app.waitFor(AX.VoiceDetail.AddSample.sheet)
        app.waitFor(AX.VoiceDetail.AddSample.cancelButton).click()
        app.waitForGone(AX.VoiceDetail.AddSample.sheet)
    }
    /// Round 2 (D4): the profile's Colour row offers 12 swatches, the app icon's six first; Karan starts on his default
    /// (Orange) and a click makes Pink his colour, kept when the profile is shown again.
    @MainActor func testChooseAPersonsColour() {
        let app = launchVoices()
        app.waitFor(AX.Voices.profile("karan")).click()
        Wait.label(app.waitFor(AX.VoiceDetail.name), equals: "Karan")
        app.scrollTo(AX.VoiceDetail.colourRow)
        func selected() -> [String] {
            app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier BEGINSWITH %@ AND isSelected == true", "speakerColour.swatch.")).allElementsBoundByIndex
                .map(\.identifier)
        }
        let names = ["Cyan", "Orange", "Purple", "Green", "Yellow", "Red", "Pink", "Indigo", "Mint", "Lime", "Brown", "Slate"]
        for (slot, name) in names.enumerated() {
            Wait.check(app.waitFor(AX.SpeakerColours.swatch(slot)), "swatch \(slot) is \(name)") { $0.label == name }
        }
        Wait.check(app.element(AX.SpeakerColours.swatch(1)), "Orange is Karan's") { _ in selected() == [AX.SpeakerColours.swatch(1)] }
        app.element(AX.SpeakerColours.swatch(6)).click()
        Wait.check(app.element(AX.SpeakerColours.swatch(6)), "Pink is Karan's") { _ in selected() == [AX.SpeakerColours.swatch(6)] }

        app.element(AX.Voices.profile("liam")).click()
        Wait.label(app.element(AX.VoiceDetail.name), equals: "Liam")
        app.element(AX.Voices.profile("karan")).click()
        Wait.label(app.element(AX.VoiceDetail.name), equals: "Karan")
        app.scrollTo(AX.VoiceDetail.colourRow)
        Wait.check(app.waitFor(AX.SpeakerColours.swatch(6)), "still Pink") { _ in selected() == [AX.SpeakerColours.swatch(6)] }
    }
}
