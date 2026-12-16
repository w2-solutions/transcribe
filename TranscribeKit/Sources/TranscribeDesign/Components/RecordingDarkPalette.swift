import SwiftUI

/// The recording screen's colours and type (redesign of 2026-12-16, `transcript-redesign.md` "Recording"; boards
/// R-iPhone-Recording and R-Mac-Recording): dark always, in both appearances. Ink ground, white text, controls on 10
/// to 14 % white; record red only for the status dot and the live caret. Give the screen `.environment(\.colorScheme,
/// .dark)` as well, so system controls and menus on it are drawn dark.
public enum RecordingDarkPalette {
    /// The screen: ink #0E1116 in light and dark mode.
    public static let background = Color(hex: 0x0E1116)
    /// Live text, titles, symbols.
    public static let text = Color.white
    /// The note under the live text ("Transcribed on this iPhone. …"), the labels under the buttons ("Pause", "Mark"),
    /// the meters' names on the Mac: 72 % white (about 10:1 on the ground).
    public static let secondaryText = Color.white.opacity(secondaryOpacity)
    /// Older live lines, dimmed as newer words arrive: 72 % white.
    public static let olderText = Color.white.opacity(secondaryOpacity)
    /// Live text not yet settled.
    public static let tentativeText = Color.white.opacity(0.45)
    /// The chips (language, space, "+ Tag") and the centre status capsule: 12 % white.
    public static let chipFill = Color.white.opacity(0.12)
    /// The round buttons (Minimise, More options, Pause, Mark): 14 % white.
    public static let controlFill = Color.white.opacity(0.14)
    /// Behind the 84 pt stop key: 10 % white.
    public static let keyFill = Color.white.opacity(0.10)
    /// Hairlines and meter tracks (Mac): 16 % white.
    public static let hairline = Color.white.opacity(0.16)
    /// The status dot and the caret after the newest word.
    public static let record = DS.Colour.record

    /// The opacity of `secondaryText` and `olderText`, for their contrast test.
    static let secondaryOpacity = 0.72

    /// Live text: 26 pt medium on a 35 pt line, tracking -0.2 (Mac 18 on 26).
    #if os(macOS)
    public static let liveTextSize: CGFloat = 18
    public static let liveLineSpacing: CGFloat = 4.5
    #else
    public static let liveTextSize: CGFloat = 26
    public static let liveLineSpacing: CGFloat = 4
    #endif
}

/// The recording screen's live text (R-iPhone-Recording, R-Mac-Recording): large, bottom-aligned, the newest words at
/// the bottom with a red caret after the last one; earlier lines dimmed to 72 % white, 10 pt above. Display only:
/// no speaker labels (CLAUDE.md "Speech stack"). The caller scrolls it and keeps it at the bottom.
///
/// For VoiceOver it is one static text, all of it, without the caret. `id` is `AX.Recording.liveText`.
public struct RecordingLiveText: View {
    let earlier: String
    let current: String
    let showsCaret: Bool
    let id: String?

    /// - Parameters:
    ///   - earlier: what was said before the current line (dimmed); empty for none.
    ///   - current: the newest words.
    ///   - showsCaret: the red caret after the newest word (off while paused).
    public init(earlier: String, current: String, showsCaret: Bool = true, id: String? = nil) {
        self.earlier = earlier; self.current = current; self.showsCaret = showsCaret; self.id = id
    }

    /// The caret: a one-eighth block (about 3 pt wide at 26 pt), in record red.
    static let caret = "\u{258F}"

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !earlier.isEmpty {
                Text(earlier)
                    .foregroundStyle(RecordingDarkPalette.olderText)
            }
            if showsCaret {
                Text("\(current)\(Text(Self.caret).foregroundStyle(RecordingDarkPalette.record))")
                    .foregroundStyle(RecordingDarkPalette.text)
            } else {
                Text(current)
                    .foregroundStyle(RecordingDarkPalette.text)
            }
        }
        .modifier(LiveTextFont())
        .tracking(-0.2)
        .lineSpacing(RecordingDarkPalette.liveLineSpacing)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .bottomLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([earlier, current].filter { !$0.isEmpty }.joined(separator: " "))
        .modifier(OptionalAccessibilityID(id: id))
    }
}

private struct LiveTextFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: RecordingDarkPalette.liveTextSize, weight: .medium))
        #else
        content.scaledFont(size: RecordingDarkPalette.liveTextSize, weight: .medium, relativeTo: .title)
        #endif
    }
}

#Preview("Recording, dark") {
    VStack(spacing: 18) {
        HStack(spacing: 8) {
            Circle().fill(RecordingDarkPalette.record).frame(width: 9, height: 9)
            Text("Recording").font(.subheadline.weight(.semibold))
            Text("12:04").font(.subheadline).monospacedDigit()
        }
        .foregroundStyle(RecordingDarkPalette.text)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Capsule().fill(RecordingDarkPalette.chipFill))
        Spacer()
        RecordingLiveText(earlier: "Morning. Before we start, can everyone see the agenda? Good. First item is the handover on Monday.",
                          current: "Karan has the checklist, so I’ll let him walk us through what’s still")
            .padding(.horizontal, 24)
        Text("Transcribed on this iPhone. Speakers are separated when you stop.")
            .font(.footnote)
            .multilineTextAlignment(.center)
            .foregroundStyle(RecordingDarkPalette.secondaryText)
            .padding(.horizontal, 24)
        HStack(spacing: 34) {
            Circle().fill(RecordingDarkPalette.controlFill).frame(width: 52, height: 52)
            Circle().fill(RecordingDarkPalette.keyFill).frame(width: 84, height: 84)
            Circle().fill(RecordingDarkPalette.controlFill).frame(width: 52, height: 52)
        }
        .padding(.bottom, 30)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(RecordingDarkPalette.background.ignoresSafeArea())
    .environment(\.colorScheme, .dark)
}
