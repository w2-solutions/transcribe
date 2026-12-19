import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// The dark recording screen's own controls (redesign of 2026-12-16, `transcript-redesign.md` "Recording"; boards
// R-iPhone-Recording and R-Mac-Recording). Plain fills on the ink ground, not glass: the screen itself is the surface.
// Colours from `RecordingDarkPalette`; the screen also sets the dark colour scheme, so menus and alerts on it are dark.

/// Sizes of the recording screen: the iPhone board's, scaled with Dynamic Type where the text is; the Mac board's,
/// fixed.
enum RecordingLayout {
    #if os(macOS)
    /// The window's top row keeps the reading column's inset, so Hide and ⋯ end where the meters and the live text do
    /// (board M-PopOut).
    static let sideInset: CGFloat = 20
    static let textInset: CGFloat = 20
    static let topInset: CGFloat = 12
    /// The pane's top row (board M-Recording): 16 in from the dark surface's sides, 14 down from its top.
    static let paneSideInset: CGFloat = 16
    static let paneTopInset: CGFloat = 14
    static let topButton: CGFloat = 30
    /// The status capsule is as tall as the buttons beside it, so the top row has one height.
    static let statusHeight: CGFloat = 30
    /// The column the meter captions' and the hints' symbols are centred in, so their words start on one line.
    static let hintIcon: CGFloat = 14
    static let topSymbol: CGFloat = 12
    static let sideButton: CGFloat = 38
    static let sideSymbol: CGFloat = 15
    static let controlsSpacing: CGFloat = 26
    static let chipHeight: CGFloat = 26
    static let liveTop: CGFloat = 12
    static let noteTop: CGFloat = 10
    static let controlsTop: CGFloat = 12
    static let controlsBottom: CGFloat = 16
    /// The live text, the meters and the chips keep one readable column in a wide pane (board M-Recording).
    static let measure: CGFloat = 640
    #else
    static let sideInset: CGFloat = 16
    static let textInset: CGFloat = 24
    static let topInset: CGFloat = 8
    static let topButton: CGFloat = 44
    static let statusHeight: CGFloat = 36
    static let hintIcon: CGFloat = 16
    static let topSymbol: CGFloat = 18
    static let sideButton: CGFloat = 52
    static let sideSymbol: CGFloat = 19
    static let controlsSpacing: CGFloat = 34
    static let chipHeight: CGFloat = 34
    static let liveTop: CGFloat = 28
    static let noteTop: CGFloat = 18
    static let controlsTop: CGFloat = 18
    static let controlsBottom: CGFloat = 26
    static let measure: CGFloat = .infinity
    #endif
}

extension View {
    /// The recording screen's type: `size` pt on the iPhone, scaled with Dynamic Type relative to `style`; `mac` pt,
    /// fixed, on the Mac.
    func recordingFont(_ size: CGFloat, mac: CGFloat, weight: Font.Weight = .regular,
                       relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(RecordingFont(size: size, mac: mac, weight: weight, style: style))
    }
}

private struct RecordingFont: ViewModifier {
    let size: CGFloat
    let mac: CGFloat
    let weight: Font.Weight
    let style: Font.TextStyle

    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: mac, weight: weight))
        #else
        content.scaledFont(size: size, weight: weight, relativeTo: style)
        #endif
    }
}

/// Dims a plain control while it is pressed.
struct DarkPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A white symbol on a 14 % white disc: Minimise and ⋯ (44 pt, Mac 30), Pause and Mark (52 pt, Mac 38).
struct DarkRoundButton: View {
    let systemImage: String
    let diameter: CGFloat
    let symbolSize: CGFloat
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            DarkRoundFace(systemImage: systemImage, diameter: diameter, symbolSize: symbolSize)
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(DarkPressStyle())
        .accessibilityLabel(label)
        #if os(macOS)
        .help(label)
        #endif
    }
}

/// The face of a `DarkRoundButton`, also the ⋯ menu's label.
struct DarkRoundFace: View {
    let systemImage: String
    let diameter: CGFloat
    let symbolSize: CGFloat

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: symbolSize, weight: .semibold))
            .foregroundStyle(RecordingDarkPalette.text)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(RecordingDarkPalette.controlFill))
            .contentShape(Circle())
    }
}

/// A chip on the dark screen (language, space, tags): 34 high (Mac 26), 12 % white, white 14 pt medium (Mac 12).
struct DarkChipLabel: View {
    let title: String
    var systemImage: String?

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .recordingFont(14, mac: 11, weight: .medium, relativeTo: .subheadline)
                    .accessibilityHidden(true)
            }
            Text(title)
                .recordingFont(14, mac: 12, weight: .medium, relativeTo: .subheadline)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(RecordingDarkPalette.text)
        .padding(.horizontal, 12)
        .frame(minHeight: RecordingLayout.chipHeight)
        .background(Capsule().fill(RecordingDarkPalette.chipFill))
        .contentShape(Capsule())
    }
}

/// The Mac's segmented meter (R-Mac-Recording): `count` 6 pt bars, `lit` of them white, the rest 16 % white.
struct SegmentMeter: View {
    let lit: Int
    var count: Int = RecordingScreen.meterSegmentCount

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(i < lit ? RecordingDarkPalette.text : RecordingDarkPalette.hairline)
                    .frame(height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A worded control on the dark screen's top row (glass build of 2026-12-19, board M-Recording): "Pop Out", "Chat ⌘J",
/// "Show in Transcribe". A symbol and a title in a capsule on 12 % white; accent-filled while `isOn` (the chat is
/// open). `keys` draws key caps after the title. Plain fills, not glass: the dark screen is the surface.
struct DarkPillButton: View {
    let title: String
    let systemImage: String
    var isOn = false
    var keys: String?
    var help: String?
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .recordingFont(14, mac: 12, weight: .medium, relativeTo: .subheadline)
                    .accessibilityHidden(true)
                Text(title)
                    .recordingFont(14, mac: 12, weight: .semibold, relativeTo: .subheadline)
                    .lineLimit(1)
                if let keys {
                    KeyCap(keys, onDark: true)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(isOn ? DS.Colour.onAccent : RecordingDarkPalette.text)
            .padding(.horizontal, 12)
            .frame(minHeight: RecordingLayout.topButton)
            .background(Capsule().fill(isOn ? DS.Colour.accent : RecordingDarkPalette.chipFill))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(DarkPressStyle())
        .fixedSize()
        .accessibilityLabel(title)
        #if os(macOS)
        .help(help ?? title)
        #endif
    }
}
