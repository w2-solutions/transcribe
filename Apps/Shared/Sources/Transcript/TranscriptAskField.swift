import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The iPhone's "Ask about this conversation" field over the player (`transcript-redesign.md` "Ask", new home only):
/// drawn as a field, a button in fact, which opens the chat sheet (`ChatPanel`, workstream 2.7, owns the real field).
struct TranscriptAskField: View {
    let onOpen: () -> Void

    static let placeholder = "Ask about this conversation"

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colour.secondary)
                Text(Self.placeholder)
                    .font(DS.Typo.callout14)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Capsule(style: .continuous))
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.placeholder)
        .accessibilityHint("Opens the chat about this recording")
        .accessibilityIdentifier(AX.Transcript.askField)
    }
}
