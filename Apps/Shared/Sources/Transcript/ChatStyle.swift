import SwiftUI
import TranscribeDesign

/// The chat panel's sizes from the boards (T-iPhone-Chat, T-iPhone-ChatStates; the Mac's from T-Mac-Transcript):
/// the iPhone's text scales with Dynamic Type; the Mac's is fixed, as the Mac's other panels are.
enum ChatStyle {
    #if os(macOS)
    /// Questions and answers (14/20 and 14/21).
    static let body = Font.system(size: 14)
    /// "Answering", "Stopped", why chat can't run, the explainer.
    static let status = Font.system(size: 13)
    /// The empty chat's note.
    static let note = Font.system(size: 12)
    static let pill = Font.system(size: 13, weight: .semibold)
    static let bubbleLineSpacing: CGFloat = 3
    static let answerLineSpacing: CGFloat = 4
    static let fieldHeight: CGFloat = 38
    static let fieldTextInset: CGFloat = 9
    static let disc: CGFloat = 26
    static let discInset: CGFloat = 6
    static let pillHeight: CGFloat = 30
    #else
    /// Questions and answers (16/23).
    static let body = DS.Typo.cardBody
    /// "Answering", "Stopped", why chat can't run, the explainer (15/21).
    static let status = DS.Typo.subheadline
    /// The empty chat's note (14/19).
    static var note: Font { DS.Typo.callout14 }
    static let pill = DS.Typo.subheadline.weight(.semibold)
    static let bubbleLineSpacing: CGFloat = 3
    static let answerLineSpacing: CGFloat = 3
    static let fieldHeight: CGFloat = 44
    static let fieldTextInset: CGFloat = 11
    static let disc: CGFloat = 32
    static let discInset: CGFloat = 6
    static let pillHeight: CGFloat = 44
    #endif

    /// The question's bubble: 7 % ink (10 % white in dark mode).
    static let bubbleFill = Color.adaptive(light: Color(hex: 0x0E1116, opacity: 0.07), dark: Color.white.opacity(0.10))
}

/// A suggestion or "Open Settings": accent text, semibold, on the accent's 10 % fill, in a capsule.
struct ChatPillLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(ChatStyle.pill)
            .foregroundStyle(DS.Colour.accentText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minHeight: ChatStyle.pillHeight)
            .background(Capsule(style: .continuous).fill(DS.Colour.accentFill))
            .contentShape(Capsule(style: .continuous))
    }
}

/// The send or stop disc inside the field: a filled circle with a bold glyph, in a touch area as tall as the field.
struct ChatDisc: View {
    let systemImage: String
    let fill: Color
    let glyph: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: ChatStyle.disc * 0.44, weight: .bold))
            .foregroundStyle(glyph)
            .frame(width: ChatStyle.disc, height: ChatStyle.disc)
            .background(Circle().fill(fill))
            .frame(minWidth: ChatStyle.disc + 4, minHeight: ChatStyle.fieldHeight)
            .contentShape(Rectangle())
            .animation(.snappy(duration: 0.15), value: systemImage)
    }
}
