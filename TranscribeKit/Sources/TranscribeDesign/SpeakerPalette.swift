import SwiftUI
import TranscribeCore

public struct SpeakerColour: Sendable {
    public let dot: Color     // dots, bars, avatar ring
    public let fill: Color    // chip/avatar background (dot at 12% light, 22% dark)
    public let text: Color    // chip text / initial
    public init(dot: Color, fill: Color, text: Color) { self.dot = dot; self.fill = fill; self.text = text }
}

/// The 12 speaker colours (redesign round 2, decision D4). Slots 0 to 5 are the app icon's six prism colours
/// (`design/AppIcon.svg`, gradient "prism"; `RecordKeyGeometry.prismGradient`), ordered so that consecutive speakers
/// contrast (cyan, orange, purple, green, yellow, red: red last, so it rarely sits next to the record red); they are the
/// only ones assigned by default. Slots 6 to 11 are six more a person's colour can be set to.
///
/// Every slot has its own light and dark values: the dot is the icon colour, deepened in light mode only as far as a
/// 3:1 contrast on the ground needs (yellow, orange, mint, lime); the text reaches at least 4.5:1 on the grounds, on
/// cards, on its own chip fill and on its avatar disc (`SpeakerPaletteTests` computes it).
public enum SpeakerPalette {
    /// One slot's values, as 0xRRGGBB.
    public struct Entry: Sendable, Equatable {
        /// The plain colour name, for accessibility labels and the colour picker ("Cyan").
        public let name: String
        /// The colour as the app icon draws it (slots 0 to 5), or the extra colour's base (6 to 11).
        public let base: UInt32
        public let dotLight: UInt32
        public let dotDark: UInt32
        public let textLight: UInt32
        public let textDark: UInt32
    }

    /// The chip fill's opacity of the dot, in light and dark mode.
    public static let fillOpacityLight = 0.12
    public static let fillOpacityDark = 0.22
    /// The avatar disc: white mixed with the dot (light), the dark card mixed with the dot (dark).
    public static let discMixLight = 0.12
    public static let discMixDark = 0.30
    static let discBaseDark: UInt32 = 0x1A1E25

    public static let entries: [Entry] = [
        Entry(name: "Cyan", base: 0x0094B8, dotLight: 0x0094B8, dotDark: 0x0094B8, textLight: 0x046B86, textDark: 0x50B4CD),
        Entry(name: "Orange", base: 0xE07020, dotLight: 0xD96D1F, dotDark: 0xE07020, textLight: 0x9A501C, textDark: 0xE69963),
        Entry(name: "Purple", base: 0x7E5BB8, dotLight: 0x7E5BB8, dotDark: 0x7E5BB8, textLight: 0x7152A5, textDark: 0xAA95D0),
        Entry(name: "Green", base: 0x2E9E5B, dotLight: 0x2E9E5B, dotDark: 0x2E9E5B, textLight: 0x247246, textDark: 0x6BB98B),
        Entry(name: "Yellow", base: 0xFFC72C, dotLight: 0xAB851D, dotDark: 0xFFC72C, textLight: 0x7A611B, textDark: 0xFFC72C),
        Entry(name: "Red", base: 0xC42A2F, dotLight: 0xC42A2F, dotDark: 0xC42A2F, textLight: 0xB7282D, textDark: 0xD77F83),
        Entry(name: "Pink", base: 0xD6336C, dotLight: 0xD6336C, dotDark: 0xD6336C, textLight: 0xB02D5C, textDark: 0xE17EA2),
        Entry(name: "Indigo", base: 0x5048E5, dotLight: 0x5048E5, dotDark: 0x5048E5, textLight: 0x5048E5, textDark: 0x9490ED),
        Entry(name: "Mint", base: 0x12A594, dotLight: 0x119B8B, dotDark: 0x12A594, textLight: 0x107067, textDark: 0x55BDB2),
        Entry(name: "Lime", base: 0x7CB518, dotLight: 0x689814, dotDark: 0x7CB518, textLight: 0x4C6E15, textDark: 0x95C247),
        Entry(name: "Brown", base: 0xA0673A, dotLight: 0xA0673A, dotDark: 0xA0673A, textLight: 0x875834, textDark: 0xBE9A7E),
        Entry(name: "Slate", base: 0x607089, dotLight: 0x607089, dotDark: 0x607089, textLight: 0x55647A, textDark: 0x97A2B3),
    ]

    /// The slots a person's colour can be set to, in picker order (0 to 11).
    public static var allSlots: Range<Int> { 0..<entries.count }

    /// A stored slot brought into the palette (`SpeakerSlots.wrapped`: 0 to 11 as is, others wrap).
    static func slotIndex(_ slot: Int) -> Int { SpeakerSlots.wrapped(slot) }

    /// The slot's entry (wrapped into the palette).
    public static func entry(slot: Int) -> Entry { entries[slotIndex(slot)] }

    /// "Cyan", "Orange", …: the slot's colour name for VoiceOver ("Colour, Cyan, selected").
    public static func name(slot: Int) -> String { entry(slot: slot).name }

    private static let colours: [SpeakerColour] = entries.map { e in
        SpeakerColour(
            dot: Color.adaptive(light: Color(hex: e.dotLight), dark: Color(hex: e.dotDark)),
            fill: Color.adaptive(light: Color(hex: e.dotLight, opacity: fillOpacityLight),
                                 dark: Color(hex: e.dotDark, opacity: fillOpacityDark)),
            text: Color.adaptive(light: Color(hex: e.textLight), dark: Color(hex: e.textDark)))
    }

    /// The slot's colours (wrapped into the palette).
    public static func colour(slot: Int) -> SpeakerColour { colours[slotIndex(slot)] }

    static func discHex(_ e: Entry, dark: Bool) -> UInt32 {
        dark ? mixHex(discBaseDark, e.dotDark, discMixDark) : mixHex(0xFFFFFF, e.dotLight, discMixLight)
    }

    private static let discs: [Color] = entries.map { e in
        Color.adaptive(light: Color(hex: discHex(e, dark: false)), dark: Color(hex: discHex(e, dark: true)))
    }

    /// Avatar disc fill for VoiceRingAvatar: white mixed with the dot at 12% (light), the dark card with the dot at 30%.
    public static func avatarDisc(slot: Int) -> Color { discs[slotIndex(slot)] }

    /// A mark drawn on the dot (the colour picker's checkmark): white while it reads at 3:1 or better on the dot in that
    /// mode, else near-black (#0E1116), as on dark mode's yellow (#FFC72C, where white is about 1.6:1).
    static func markHex(_ e: Entry, dark: Bool) -> UInt32 {
        let dot = dark ? e.dotDark : e.dotLight
        return contrast(0xFFFFFF, dot) >= 3 ? 0xFFFFFF : markDark
    }

    static let markDark: UInt32 = 0x0E1116

    private static let marks: [Color] = entries.map { e in
        Color.adaptive(light: Color(hex: markHex(e, dark: false)), dark: Color(hex: markHex(e, dark: true)))
    }

    /// The colour of a checkmark on the slot's dot (`markHex`).
    public static func mark(slot: Int) -> Color { marks[slotIndex(slot)] }

    /// WCAG contrast ratio of two sRGB colours.
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            func channel(_ shift: UInt32) -> Double {
                let v = Double((hex >> shift) & 0xFF) / 255
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
