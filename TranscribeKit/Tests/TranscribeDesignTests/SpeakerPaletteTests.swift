import Foundation
import Testing
import TranscribeCore
@testable import TranscribeDesign

/// The 12 speaker colours (redesign round 2, D4): slots 0 to 5 are the app icon's prism colours, and every slot's text
/// reads at 4.5:1 or better wherever it is drawn.
@Suite struct SpeakerPaletteTests {
    static func luminance(_ hex: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let v = Double((hex >> shift) & 0xFF) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// `fg` at `opacity` over `bg`, as a flat colour.
    static func over(_ fg: UInt32, _ opacity: Double, _ bg: UInt32) -> UInt32 { mixHex(bg, fg, opacity) }

    static let groundLight: UInt32 = 0xEEF1F5, groundDark: UInt32 = 0x0D1015
    static let cardLight: UInt32 = 0xFFFFFF, cardDark: UInt32 = 0x1A1E25

    @Test func twelveSlotsWithDistinctColoursAndNames() {
        #expect(SpeakerPalette.entries.count == SpeakerSlots.paletteCount)
        #expect(Set(SpeakerPalette.entries.map(\.base)).count == 12)
        #expect(Set(SpeakerPalette.entries.map(\.name)).count == 12)
        #expect(SpeakerPalette.allSlots == 0..<12)
        #expect(SpeakerPalette.name(slot: 0) == "Cyan" && SpeakerPalette.name(slot: 12) == "Cyan")
    }

    /// The default slots are exactly the icon's six prism bands (pinned to `design/AppIcon.svg` by
    /// `RecordKeyGeometryTests`), in the contrast order cyan, orange, purple, green, yellow, red.
    @Test func defaultSlotsAreTheIconsColours() {
        let defaults = SpeakerPalette.entries.prefix(SpeakerSlots.defaultCount).map(\.base)
        #expect(Set(defaults) == Set(RecordKeyGeometry.prismBandHex))
        #expect(defaults == [0x0094B8, 0xE07020, 0x7E5BB8, 0x2E9E5B, 0xFFC72C, 0xC42A2F])
        // In dark mode (the icon's own ground) the dot is the icon colour itself.
        #expect(SpeakerPalette.entries.prefix(6).allSatisfy { $0.dotDark == $0.base })
    }

    @Test(arguments: 0..<12)
    func textReadsAtFourAndAHalfToOne(_ slot: Int) {
        let e = SpeakerPalette.entries[slot]
        let light = [Self.groundLight, Self.cardLight,
                     Self.over(e.dotLight, SpeakerPalette.fillOpacityLight, Self.groundLight),
                     Self.over(e.dotLight, SpeakerPalette.fillOpacityLight, Self.cardLight),
                     SpeakerPalette.discHex(e, dark: false)]
        let dark = [Self.groundDark, Self.cardDark,
                    Self.over(e.dotDark, SpeakerPalette.fillOpacityDark, Self.groundDark),
                    Self.over(e.dotDark, SpeakerPalette.fillOpacityDark, Self.cardDark),
                    SpeakerPalette.discHex(e, dark: true)]
        for bg in light { #expect(Self.contrast(e.textLight, bg) >= 4.5, "\(e.name) light text on \(String(bg, radix: 16))") }
        for bg in dark { #expect(Self.contrast(e.textDark, bg) >= 4.5, "\(e.name) dark text on \(String(bg, radix: 16))") }
    }

    /// Dots, bars and avatar rings are graphics: 3:1 on the ground in both modes.
    @Test(arguments: 0..<12)
    func dotsReadAtThreeToOne(_ slot: Int) {
        let e = SpeakerPalette.entries[slot]
        #expect(Self.contrast(e.dotLight, Self.groundLight) >= 3, "\(e.name) light dot")
        #expect(Self.contrast(e.dotDark, Self.groundDark) >= 3, "\(e.name) dark dot")
    }

    @Test func slotsWrapIntoThePalette() {
        #expect(SpeakerPalette.slotIndex(11) == 11)
        #expect(SpeakerPalette.slotIndex(12) == 0)
        #expect(SpeakerPalette.slotIndex(-1) == 11)
        #expect(SpeakerPalette.entry(slot: 18) == SpeakerPalette.entries[6])
    }

    @Test func tagChipReadsItsTitle() {
        #expect(TagChip.accessibilityLabel(emoji: "💼", title: "Work") == "Tag, Work")
        #expect(TagChip.accessibilityLabel(emoji: "💼", title: "") == "Tag, 💼")
    }

    /// The picker's checkmark on a chosen swatch reads on every dot in both modes (white on most; near-black on a light
    /// dot, such as dark mode's yellow #FFC72C, where white was about 1.6:1).
    @Test func theCheckmarkReadsOnEveryDot() {
        for e in SpeakerPalette.entries {
            for dark in [false, true] {
                let dot = dark ? e.dotDark : e.dotLight
                let mark = SpeakerPalette.markHex(e, dark: dark)
                #expect(Self.contrast(mark, dot) >= 3, "\(e.name) dark=\(dark): \(Self.contrast(mark, dot))")
            }
        }
        let yellow = SpeakerPalette.entry(slot: 4)
        #expect(SpeakerPalette.markHex(yellow, dark: true) == SpeakerPalette.markDark)
        #expect(SpeakerPalette.markHex(SpeakerPalette.entry(slot: 0), dark: false) == 0xFFFFFF)
    }
}
