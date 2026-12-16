import SwiftUI

/// The Now card's surface (redesign of 2026-12-16, `home-timeline.md` "The Now card"; board A2-Now-states): a red card
/// while recording, ink while listening or keeping, grey while paused, white for setup, import and notices.
///
/// SKELETON (workstream 0.3): a plain rounded card; tranche 1.10 draws it as the board does.
public struct NowCardShell<Content: View>: View {
    public enum Tone: Sendable, Equatable { case recording, ink, grey, white }

    let tone: Tone
    let content: Content

    public init(tone: Tone, @ViewBuilder content: () -> Content) {
        self.tone = tone; self.content = content()
    }

    private var fill: Color {
        switch tone {
        case .recording: DS.Colour.recordStrong
        case .ink: DS.Colour.ink
        case .grey: DS.Colour.ink.opacity(0.08)
        case .white: DS.Colour.cardFill
        }
    }

    private var foreground: Color {
        switch tone {
        case .recording: Color.white
        case .ink: DS.Colour.onInk
        case .grey, .white: DS.Colour.ink
        }
    }

    public var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(foreground)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(fill))
    }
}
