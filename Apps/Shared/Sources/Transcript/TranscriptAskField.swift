import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The iPhone's way into the chat from the transcript's bottom bar (glass build of 2026-12-19, board P-Transcript):
/// "Ask", a glass capsule beside the player, as tall as it; a button that opens the chat sheet (`ChatPanel` owns the
/// real field). It keeps the id and the spoken label of the "Ask about this conversation" field it replaces
/// (`compact` false still draws that field, for a place with the whole width).
struct TranscriptAskField: View {
    let onOpen: () -> Void
    var compact: Bool = true

    static let placeholder = "Ask about this conversation"
    static let compactTitle = "Ask"

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: compact ? 6 : 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(compact ? DS.Colour.ink : DS.Colour.secondary)
                Text(compact ? Self.compactTitle : Self.placeholder)
                    .font(compact ? DS.Typo.callout14.weight(.semibold) : DS.Typo.callout14)
                    .foregroundStyle(compact ? DS.Colour.ink : DS.Colour.secondary)
                    .lineLimit(1)
                if !compact {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: compact ? DS.Size.playerHeight : 44)
            .contentShape(Capsule(style: .continuous))
            .glassCapsule(interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.placeholder)
        .accessibilityHint("Opens the chat about this recording")
        .accessibilityIdentifier(AX.Transcript.askField)
    }
}
