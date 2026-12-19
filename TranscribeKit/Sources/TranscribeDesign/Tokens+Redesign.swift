import SwiftUI

// Tokens the redesign of 2026-12-16 needs that `Tokens.swift` did not have (tranche 1.10; boards Main, A2-Now-states,
// A2-Mac, Spaces-Manage, S-iPhone-Settings, SH-iPhone-ShareSheet, P-iPhone-People). Everything else comes from `DS`,
// `SpeakerPalette` and `RecordingDarkPalette`. `RedesignTokensTests` checks the text on each of them.

/// The redesign's new values as 0xRRGGBB (and opacities), for the colours below and their contrast tests.
enum RedesignHex {
    static let surfaceLight: UInt32 = 0xFFFFFF, surfaceDark: UInt32 = 0x1A1E25
    /// The Now card's ink: the ink itself in light mode; a raised charcoal in dark mode, where ink would vanish into
    /// the ground (#0D1015).
    static let nowInkLight: UInt32 = 0x0E1116, nowInkDark: UInt32 = 0x262B34
    /// A person with no voice colour (Dana on P-iPhone-People): a grey disc with secondary text.
    static let neutralDiscLight: UInt32 = 0xE3E7ED, neutralDiscDark: UInt32 = 0x2A2F38
    static let segmentThumbLight: UInt32 = 0xFFFFFF, segmentThumbDark: UInt32 = 0x3A3F48
    static let onAccentLight: UInt32 = 0xFFFFFF, onAccentDark: UInt32 = 0x0E1116
    /// Text on an ink or red card: 74 % white for the second line (board A2-Now-states).
    static let onDarkSecondaryOpacity = 0.74
    static let nowGreyLight = 0.08, nowGreyDark = 0.10
    static let sharedOutlineLight = 0.16, sharedOutlineDark = 0.22
    static let railLight = 0.10, railDark = 0.12

    // The glass build of 2026-12-19 (boards Main, S-Mac-Overview; kit `glass.css`).
    /// The three soft tints of `glassWash()` (the kit's `.g-wash`): the icon's cyan and purple, and the accent.
    static let washCyan: UInt32 = 0x0094B8, washPurple: UInt32 = 0x7E5BB8, washBlue: UInt32 = 0x2457F5
    static let washCyanLight = 0.16, washCyanDark = 0.22
    static let washPurpleLight = 0.15, washPurpleDark = 0.24
    static let washBlueLight = 0.07, washBlueDark = 0.08
    /// The plain surface under a glass sidebar or inspector (55 %), so its words keep their contrast over the wash.
    static let glassUnderlay = 0.55
    /// A status dot that says "on" (the kit's `--ok`); a dot, never text.
    static let statusOnLight: UInt32 = 0x1E7F47, statusOnDark: UInt32 = 0x4CC38A
    /// A destructive pill's own faint fill, under `destructive` text.
    static let destructiveFillLight = 0.08, destructiveFillDark = 0.12
    /// A key cap is `neutralFill`; on a dark screen 14 % white; on the record capsule 18 % black.
    static let keyCapOnDark = 0.14, keyCapOnRecord = 0.18
}

public extension DS.Colour {
    /// The redesign's plain, opaque surface: timeline rows, grouped lists, the "Where your recordings are" card, the
    /// share sheet's rows. White in light mode, the dark card in dark mode. Opaque (unlike `cardFill`) so overlapping
    /// discs and a segmented control's thumb read cleanly on it. Not glass.
    static let surface = Color.adaptive(light: Color(hex: RedesignHex.surfaceLight), dark: Color(hex: RedesignHex.surfaceDark))
    /// The Now card while listening or keeping (ink in light mode, a raised charcoal in dark mode). White text on it.
    static let nowInk = Color.adaptive(light: Color(hex: RedesignHex.nowInkLight), dark: Color(hex: RedesignHex.nowInkDark))
    /// The Now card while always-on is paused: 8 % ink (10 % white in dark mode). Ink text on it.
    static let nowGrey = Color.adaptive(light: Color(hex: 0x0E1116, opacity: RedesignHex.nowGreyLight),
                                        dark: Color.white.opacity(RedesignHex.nowGreyDark))
    /// The second line on an ink or red surface (74 % white).
    static let onDarkSecondary = Color.white.opacity(RedesignHex.onDarkSecondaryOpacity)
    /// A shared copy's outlined row (1.5 pt, 16 % ink).
    static let sharedOutline = Color.adaptive(light: Color(hex: 0x0E1116, opacity: RedesignHex.sharedOutlineLight),
                                              dark: Color.white.opacity(RedesignHex.sharedOutlineDark))
    /// The 2 pt lines that join things: the timeline's gutter, the steps of "Where your recordings are".
    static let rail = Color.adaptive(light: Color(hex: 0x0E1116, opacity: RedesignHex.railLight),
                                     dark: Color.white.opacity(RedesignHex.railDark))
    /// A person disc with no voice colour.
    static let neutralDisc = Color.adaptive(light: Color(hex: RedesignHex.neutralDiscLight),
                                            dark: Color(hex: RedesignHex.neutralDiscDark))
    /// The selected segment of `CompactSegmentedControl` (white in light mode, a lifted grey in dark mode).
    static let segmentThumb = Color.adaptive(light: Color(hex: RedesignHex.segmentThumbLight),
                                             dark: Color(hex: RedesignHex.segmentThumbDark))
    /// Text on an `accent` fill (the inline ask's "Yes"): white in light mode (5.6:1); near-black in dark mode, where
    /// white on the lighter accent is only 3.5:1 (ink is 5.5:1).
    static let onAccent = Color.adaptive(light: Color(hex: RedesignHex.onAccentLight), dark: Color(hex: RedesignHex.onAccentDark))
}

public extension DS.Colour {
    /// `glassWash()`'s tints, strongest at their centres (cyan top left, purple bottom left, accent top right).
    static let washCyan = Color.adaptive(light: Color(hex: RedesignHex.washCyan, opacity: RedesignHex.washCyanLight),
                                         dark: Color(hex: RedesignHex.washCyan, opacity: RedesignHex.washCyanDark))
    static let washPurple = Color.adaptive(light: Color(hex: RedesignHex.washPurple, opacity: RedesignHex.washPurpleLight),
                                           dark: Color(hex: RedesignHex.washPurple, opacity: RedesignHex.washPurpleDark))
    static let washBlue = Color.adaptive(light: Color(hex: RedesignHex.washBlue, opacity: RedesignHex.washBlueLight),
                                         dark: Color(hex: RedesignHex.washBlue, opacity: RedesignHex.washBlueDark))
    /// The plain underlay of `GlassSidebar` and `GlassInspector`: `surface` at 55 %.
    static let glassUnderlay = Color.adaptive(light: Color(hex: RedesignHex.surfaceLight, opacity: RedesignHex.glassUnderlay),
                                              dark: Color(hex: RedesignHex.surfaceDark, opacity: RedesignHex.glassUnderlay))
    /// The "on" status dot (green). Only ever a 7 pt dot beside words that say the state: never text, never a fill.
    static let statusOn = Color.adaptive(light: Color(hex: RedesignHex.statusOnLight), dark: Color(hex: RedesignHex.statusOnDark))
    /// A destructive pill's fill (`PillButtonStyle(.destructive)`): `destructive` at 8 % (12 % in dark mode).
    static let destructiveFill = Color.adaptive(light: Color(hex: 0xC62828, opacity: RedesignHex.destructiveFillLight),
                                                dark: Color(hex: 0xFF6B6B, opacity: RedesignHex.destructiveFillDark))
}

public extension DS.Radius {
    /// A timeline row's card and a grouped list (iPhone 20; the Mac's rows are 12).
    #if os(macOS)
    static let timelineRow: CGFloat = 12
    static let nowCard: CGFloat = 16
    static let list: CGFloat = 12
    #else
    static let timelineRow: CGFloat = 20
    static let nowCard: CGFloat = 24
    static let list: CGFloat = 20
    #endif
}

public extension View {
    /// The redesign's plain card: `DS.Colour.surface` with the boards' soft shadow (0, 2, blur 10, 6 %) on the
    /// iPhone, or a 1 pt hairline and no shadow on the Mac. NOT glass. Padding is the caller's.
    func surfaceCard(radius: CGFloat = DS.Radius.list) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            #if os(macOS)
            shape.fill(DS.Colour.surface)
                .overlay { shape.strokeBorder(DS.Colour.divider, lineWidth: 1) }
            #else
            shape.fill(DS.Colour.surface)
                .shadow(color: DS.Colour.shadow.opacity(0.06), radius: 5, x: 0, y: 2)
            #endif
        }
    }
}
