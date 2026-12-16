import SwiftUI
import TranscribeDesign
import TranscribeKit

/// "Copy" under a finished answer (redesign of 2026-12-16, boards T-iPhone-Chat and T-Mac-Transcript): a quiet
/// secondary label with the copy symbol, which reads "Copied" with a checkmark for 1.5 s once pressed. It copies
/// `ChatPanelRules.copyText` (the answer with each time read without its brackets). Shown only where
/// `ChatPanelRules.offersCopy` says so; the panel decides.
struct ChatCopyButton: View {
    let index: Int
    let answer: String

    @State private var copied = false
    @State private var reset: Task<Void, Never>?

    #if os(macOS)
    private let font = Font.system(size: 11)
    private let drawnHeight: CGFloat = 22
    #else
    private let font = DS.Typo.meta
    private let drawnHeight: CGFloat = 28
    #endif

    var body: some View {
        Button(action: copy) {
            Label(copied ? ChatRedesignCopy.copied : ChatRedesignCopy.copy,
                  systemImage: copied ? "checkmark" : "doc.on.doc")
                .labelStyle(.titleAndIcon)
                .font(font)
                .foregroundStyle(DS.Colour.secondary)
                .contentTransition(.symbolEffect(.replace))
                .frame(minHeight: drawnHeight)
                .phoneHitHeight(drawn: drawnHeight)
        }
        .buttonStyle(.plain)
        .help(ChatRedesignCopy.copyHint)
        .accessibilityLabel(copied ? ChatRedesignCopy.copied : ChatRedesignCopy.copy)
        .accessibilityHint(ChatRedesignCopy.copyHint)
        .accessibilityIdentifier(AX.Chat.answerCopy(index))
        .onDisappear { reset?.cancel() }
    }

    private func copy() {
        Pasteboard.copy(ChatPanelRules.copyText(answer))
        AccessibilityNotification.Announcement(ChatRedesignCopy.copiedAnnouncement).post()
        copied = true
        reset?.cancel()
        reset = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }
}
