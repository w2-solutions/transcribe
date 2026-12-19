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

    // MARK: The glass build (2026-12-19)

    @Test func aKeyCapDrawsOneCapPerPart() {
        #expect(KeyCap.parts("fn Z") == ["fn", "Z"])
        #expect(KeyCap.parts("⌥⌘F") == ["⌥⌘F"])
        #expect(KeyCap.parts("  fn   ⇧ X ") == ["fn", "⇧", "X"])
        #expect(KeyCap.parts("").isEmpty)
    }

    @Test func theTalkTimeBarKeepsItsShareInTheTrack() {
        #expect(TalkTimeBar.clamped(0.4) == 0.4)
        #expect(TalkTimeBar.clamped(-1) == 0)
        #expect(TalkTimeBar.clamped(3) == 1)
        #expect(TalkTimeBar.clamped(.nan) == 0)
        #expect(TalkTimeBar.fillWidth(fraction: 0.5, in: 200) == 100)
        #expect(TalkTimeBar.fillWidth(fraction: 0.001, in: 200) == 2)
        #expect(TalkTimeBar.fillWidth(fraction: 0, in: 200) == 0)
        #expect(TalkTimeBar.fillWidth(fraction: 2, in: 200) == 200)
        #expect(TalkTimeBar.fillWidth(fraction: 0.5, in: 0) == 0)
    }

    /// The wash at each tint's strongest point, over the ground.
    static func washes(dark: Bool) -> [UInt32] {
        let ground = dark ? P.groundDark : P.groundLight
        return [P.over(H.washCyan, dark ? H.washCyanDark : H.washCyanLight, ground),
                P.over(H.washPurple, dark ? H.washPurpleDark : H.washPurpleLight, ground),
                P.over(H.washBlue, dark ? H.washBlueDark : H.washBlueLight, ground)]
    }

    @Test(arguments: [false, true])
    func textReadsOnTheGlassWash(dark: Bool) {
        let ink = dark ? Self.inkDark : Self.inkLight
        let secondary = dark ? Self.secondaryDark : Self.secondaryLight
        let warningText: UInt32 = dark ? 0xF0A060 : 0x8A3F06
        let accentText: UInt32 = dark ? 0x8EA8FF : 0x1B45C9
        for wash in Self.washes(dark: dark) {
            #expect(P.contrast(ink, wash) >= 4.5)
            #expect(P.contrast(secondary, wash) >= 4.5)
            #expect(P.contrast(warningText, wash) >= 4.5)
            #expect(P.contrast(accentText, wash) >= 4.5)
            // A sidebar's or inspector's words: on the 55 % surface underlay over the wash.
            let panel = P.over(dark ? H.surfaceDark : H.surfaceLight, H.glassUnderlay, wash)
            #expect(P.contrast(secondary, panel) >= 4.5)
            #expect(P.contrast(dark ? Self.chevronDark : Self.chevronLight, panel) >= 4.5)
        }
    }

    @Test func theRecordCapsulesTextReads() {
        // White on recordStrong, and on the capsule's key cap (18 % black over it).
        #expect(P.contrast(0xFFFFFF, 0xC8363C) >= 4.5)
        #expect(P.contrast(0xFFFFFF, P.over(0x000000, H.keyCapOnRecord, 0xC8363C)) >= 4.5)
        // A key cap on the dark recording screen: white on 14 % white over ink.
        #expect(P.contrast(0xFFFFFF, P.over(0xFFFFFF, H.keyCapOnDark, 0x0E1116)) >= 4.5)
    }

    @Test(arguments: [false, true])
    func theGlassControlsTextReadsOnThePlainSurface(dark: Bool) {
        let surface = dark ? H.surfaceDark : H.surfaceLight
        // A key cap and a neutral pill: secondary and ink on neutralFill (6 % ink, 10 % white).
        let neutral = dark ? P.over(0xFFFFFF, 0.10, surface) : P.over(Self.inkLight, 0.06, surface)
        #expect(P.contrast(dark ? Self.secondaryDark : Self.secondaryLight, neutral) >= 4.5)
        #expect(P.contrast(dark ? Self.inkDark : Self.inkLight, neutral) >= 4.5)
        // A destructive pill: destructive on its own faint fill.
        let destructive: UInt32 = dark ? 0xFF6B6B : 0xC62828
        let faint = P.over(destructive, dark ? H.destructiveFillDark : H.destructiveFillLight, surface)
        #expect(P.contrast(destructive, faint) >= 4.5)
        // A toolbar button while on: accent text on the accent tint.
        let accent: UInt32 = dark ? 0x5B82FF : 0x2457F5
        let tint = P.over(accent, dark ? 0.18 : 0.10, surface)
        #expect(P.contrast(dark ? 0x8EA8FF : 0x1B45C9, tint) >= 4.5)
    }
}
