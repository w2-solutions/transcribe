import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The redesigned recording screen's chips, captions, note and the Mac's meters (`transcript-redesign.md`
/// "Recording"; `RecordingScreen`).
@Suite("RecordingScreen")
struct RecordingScreenTests {
    static let work = UUID(), personal = UUID(), footy = UUID()
    static let mac = "mac-device", phone = "phone-device"

    /// Work, Personal, Footy club, in that order; Work's rules name the Mac, Personal's the phone.
    static let spaces: [SpaceItem] = [
        SpaceItem(id: work, name: "Work", order: 0, rules: SpaceRules(filingDeviceIDs: [mac])),
        SpaceItem(id: personal, name: "Personal", order: 1, rules: SpaceRules(filingDeviceIDs: [phone])),
        SpaceItem(id: footy, name: "Footy club", order: 2),
    ]

    // MARK: Language

    @Test func theLanguageChipNamesTheLanguage() {
        #expect(RecordingScreen.languageTitle(.automatic) == "Automatic")
        #expect(RecordingScreen.languageTitle(.language("fr")) == "French")
        #expect(RecordingScreen.languageTitle(.language("xx")) == "xx")
    }

    // MARK: Space

    @Test func noSpacesMeansNoChip() {
        #expect(RecordingScreen.spaceChip(currentSpaceID: nil, setByHand: false, spaces: [], deviceID: Self.mac) == nil)
    }

    @Test func theDeviceRulePreviewsTheSpace() {
        let chip = RecordingScreen.spaceChip(currentSpaceID: nil, setByHand: false, spaces: Self.spaces, deviceID: Self.mac)
        #expect(chip == RecordingScreen.SpaceChip(title: "Work", spaceID: Self.work, isSetByHand: false))
        let phone = RecordingScreen.spaceChip(currentSpaceID: nil, setByHand: false, spaces: Self.spaces,
                                              deviceID: Self.phone)
        #expect(phone?.spaceID == Self.personal)
    }

    @Test func noRuleForThisDeviceReadsNoSpace() {
        let chip = RecordingScreen.spaceChip(currentSpaceID: nil, setByHand: false, spaces: Self.spaces,
                                             deviceID: "another")
        #expect(chip == RecordingScreen.SpaceChip(title: "No space", spaceID: nil, isSetByHand: false))
        let unknown = RecordingScreen.spaceChip(currentSpaceID: nil, setByHand: false, spaces: Self.spaces, deviceID: "")
        #expect(unknown?.title == "No space")
    }

    @Test func aSpaceChosenByHandWinsOverTheDeviceRule() {
        let chip = RecordingScreen.spaceChip(currentSpaceID: Self.footy, setByHand: true, spaces: Self.spaces,
                                             deviceID: Self.mac)
        #expect(chip == RecordingScreen.SpaceChip(title: "Footy club", spaceID: Self.footy, isSetByHand: true))
    }

    @Test func noSpaceChosenByHandStaysNoSpace() {
        let chip = RecordingScreen.spaceChip(currentSpaceID: nil, setByHand: true, spaces: Self.spaces, deviceID: Self.mac)
        #expect(chip == RecordingScreen.SpaceChip(title: "No space", spaceID: nil, isSetByHand: true))
    }

    @Test func aDeletedSpaceIsNotNamed() {
        let gone = UUID()
        let byHand = RecordingScreen.spaceChip(currentSpaceID: gone, setByHand: true, spaces: Self.spaces,
                                               deviceID: Self.mac)
        #expect(byHand?.title == "No space")
        let filed = RecordingScreen.spaceChip(currentSpaceID: gone, setByHand: false, spaces: Self.spaces,
                                              deviceID: Self.mac)
        #expect(filed?.spaceID == Self.work, "Falls back to the device rule")
    }

    // MARK: Tags, captions, note

    @Test func theTagChipSaysAddOrNamesTheTags() {
        #expect(RecordingScreen.tagChipTitle([]) == "+ Tag")
        #expect(RecordingScreen.tagChipTitle(["  "]) == "+ Tag")
        #expect(RecordingScreen.tagChipTitle(["Clients"]) == "Clients")
        #expect(RecordingScreen.tagChipTitle(["Clients", "Site", "Q4"]) == "Clients +2")
    }

    @Test func captionsUnderTheButtons() {
        #expect(RecordingScreen.pauseCaption(isPaused: false) == "Pause")
        #expect(RecordingScreen.pauseCaption(isPaused: true) == "Resume")
        #expect(RecordingScreen.stopCaption == "Stop")
        #expect(RecordingScreen.markCaption(0) == "Mark")
        #expect(RecordingScreen.markCaption(1) == "1 mark")
        #expect(RecordingScreen.markCaption(3) == "3 marks")
    }

    @Test func theNoteNamesTheDevice() {
        #expect(RecordingScreen.note(.iPhone) == "Transcribed on this iPhone. Speakers are separated when you stop.")
        #expect(RecordingScreen.note(.mac) == "Transcribed on this Mac. Speakers are separated when you stop.")
    }

    // MARK: Meters

    @Test func theMeterLightsTheLoudestRecentLevel() {
        #expect(RecordingScreen.litSegments([]) == 0)
        #expect(RecordingScreen.litSegments([0]) == 0)
        #expect(RecordingScreen.litSegments([0.1, 0.5, 0.2]) == 8)
        #expect(RecordingScreen.litSegments([1]) == 16)
        #expect(RecordingScreen.litSegments([3]) == 16)
        #expect(RecordingScreen.litSegments([-1, .nan, .infinity]) == 0)
        #expect(RecordingScreen.litSegments([0.5], count: 0) == 0)
    }
}
