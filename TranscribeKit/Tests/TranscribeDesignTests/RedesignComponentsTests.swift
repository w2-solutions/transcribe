import Foundation
import Testing
@testable import TranscribeDesign

/// The redesign's kit (tranche 1.10, 2026-12-16): the components' small rules, and the text on the new surfaces
/// reading at 4.5:1 or better in both modes.
@MainActor @Suite struct RedesignComponentsTests {
    typealias P = SpeakerPaletteTests
    typealias H = RedesignHex

    static let inkLight: UInt32 = 0x0E1116, inkDark: UInt32 = 0xF2F4F7
    static let secondaryLight: UInt32 = 0x4A5361, secondaryDark: UInt32 = 0xA3ACB9
    static let chevronLight: UInt32 = 0x5E6875, chevronDark: UInt32 = 0x8C95A3

    // MARK: Components

    @Test func thePeopleStackDrawsAtMostThreeDiscs() {
        let discs = (0..<5).map { PeopleStack.Disc(id: "\($0)", initial: "A", slot: $0) }
        #expect(PeopleStack.visible(discs).map(\.id) == ["0", "1", "2"])
        #expect(PeopleStack.visible(Array(discs.prefix(2))).count == 2)
        #expect(PeopleStack.visible([]).isEmpty)
    }

    @Test func discsOverlapByAThird() {
        #expect(PeopleStack.overlap(diameter: 24) == 8)
        #expect(PeopleStack.overlap(diameter: 18) == 6)
    }

    @Test func aDiscDrawsTheFirstLetterOrAQuestionMark() {
        #expect(PersonDisc.letter("karan") == "K")
        #expect(PersonDisc.letter(" L") == "L")
        #expect(PersonDisc.letter(nil) == "?")
        #expect(PersonDisc.letter("  ") == "?")
    }

    @Test func aDiscsInitialFollowsTheBoards() {
        #expect(PersonDisc.initialSize(diameter: 18) == 10)
        #expect(PersonDisc.initialSize(diameter: 22) == 11)
        #expect(PersonDisc.initialSize(diameter: 24) == 11)
        #expect(PersonDisc.initialSize(diameter: 32) == 14)
        #expect(PersonDisc.initialSize(diameter: 40) == 16)
    }

    @Test func theSwitcherScrollsToAllOrTheSpace() {
        let id = UUID()
        #expect(SpaceSwitcher.scrollKey(nil) == "all")
        #expect(SpaceSwitcher.scrollKey(id) == id.uuidString)
    }

    @Test func moreTextOffersMoreOnlyWhenTheTextWasCut() {
        #expect(MoreText.isCut(fullHeight: 72, cutHeight: 36))
        #expect(!MoreText.isCut(fullHeight: 36, cutHeight: 36))
        #expect(!MoreText.isCut(fullHeight: 36.5, cutHeight: 36))
    }

    @Test func theLevelControlReadsItsListsSafely() {
        let lines = ["Summary only", "Transcript", "Audio"]
        #expect(LevelSegmentedControl.entry(lines, 1) == "Transcript")
        #expect(LevelSegmentedControl.entry(lines, 3) == nil)
        #expect(LevelSegmentedControl.entry([], 0) == nil)
    }

    @Test func theNowCardsDarkTonesCarryWhiteText() {
        #expect(NowCardTone.recording.isDark)
        #expect(NowCardTone.ink.isDark)
        #expect(!NowCardTone.grey.isDark)
        #expect(!NowCardTone.white.isDark)
    }

    // MARK: Contrast

    @Test(arguments: [false, true])
    func theNowCardsTextReads(dark: Bool) {
        // Ink card: white and its 74 % second line.
        let ink = dark ? H.nowInkDark : H.nowInkLight
        #expect(P.contrast(0xFFFFFF, ink) >= 4.5)
        #expect(P.contrast(P.over(0xFFFFFF, H.onDarkSecondaryOpacity, ink), ink) >= 4.5)
        // Red card: white on recordStrong.
        #expect(P.contrast(0xFFFFFF, 0xC8363C) >= 4.5)
        // Grey card: ink and secondary on 8 % ink (10 % white) over the ground.
        let ground = dark ? P.groundDark : P.groundLight
        let grey = dark ? P.over(0xFFFFFF, H.nowGreyDark, ground) : P.over(Self.inkLight, H.nowGreyLight, ground)
        #expect(P.contrast(dark ? Self.inkDark : Self.inkLight, grey) >= 4.5)
        #expect(P.contrast(dark ? Self.secondaryDark : Self.secondaryLight, grey) >= 4.5)
    }

    @Test(arguments: [false, true])
    func theSwitchersOtherNamesRead(dark: Bool) {
        let ground = dark ? P.groundDark : P.groundLight
        #expect(P.contrast(dark ? Self.chevronDark : Self.chevronLight, ground) >= 4.5)
    }

    @Test(arguments: [false, true])
    func secondaryTextReadsOnTheNewSurfaces(dark: Bool) {
        let secondary = dark ? Self.secondaryDark : Self.secondaryLight
        #expect(P.contrast(secondary, dark ? H.surfaceDark : H.surfaceLight) >= 4.5)
        #expect(P.contrast(secondary, dark ? H.neutralDiscDark : H.neutralDiscLight) >= 4.5)
        // The segmented control's track (`neutralFill`: 6 % ink, 10 % white) over the ground.
        let ground = dark ? P.groundDark : P.groundLight
        let track = dark ? P.over(0xFFFFFF, 0.10, ground) : P.over(Self.inkLight, 0.06, ground)
        #expect(P.contrast(secondary, track) >= 4.5)
        #expect(P.contrast(dark ? Self.inkDark : Self.inkLight, dark ? H.segmentThumbDark : H.segmentThumbLight) >= 4.5)
    }

    @Test(arguments: [false, true])
    func textOnTheAccentReads(dark: Bool) {
        let accent: UInt32 = dark ? 0x5B82FF : 0x2457F5
        #expect(P.contrast(dark ? H.onAccentDark : H.onAccentLight, accent) >= 4.5)
    }

    @Test func theRecordingScreensDimmedTextReads() {
        let ground: UInt32 = 0x0E1116
        #expect(P.contrast(P.over(0xFFFFFF, RecordingDarkPalette.secondaryOpacity, ground), ground) >= 4.5)
    }
}
