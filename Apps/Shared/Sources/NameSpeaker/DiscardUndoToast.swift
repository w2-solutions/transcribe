import OSLog
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

private let discardLog = Logger(subsystem: "ai.w2solutions.transcribe", category: "naming")

// Discard Voice's Undo (`people.md` "Discard Voice"): "Discarded “Speaker 3”" with Undo for 5 s. The Name sheet closes
// when it discards, so the toast lives outside it: the root applies `discardUndoHost()` (outside its `.sheet`), which
// puts `showDiscardUndo` in the environment the sheet inherits and draws the toast over the screen below. Anything
// else that discards (People's swipe, the transcript chip's menu) can call `showDiscardUndo` too, so there is one
// toast for every discard.

extension EnvironmentValues {
    /// Shows the Undo toast for a discard. Set by `discardUndoHost()`; nil where no host is above.
    @Entry var showDiscardUndo: (@MainActor (DiscardUndo) -> Void)? = nil
}

extension View {
    /// Hosts the Undo toast for Discard Voice. Apply it outside the `.sheet` that presents the Name sheet, so the sheet
    /// inherits `showDiscardUndo`. `bottomInset` lifts the toast clear of what sits at the bottom of the screen (the
    /// tab bar on the iPhone's new root); the ids default to the Name sheet's.
    func discardUndoHost(bottomInset: CGFloat = 0, toastID: String = AX.NameSpeaker.discardToast,
                         undoID: String = AX.NameSpeaker.discardUndo) -> some View {
        modifier(DiscardUndoHost(bottomInset: bottomInset, toastID: toastID, undoID: undoID))
    }
}

private struct DiscardUndoHost: ViewModifier {
    let bottomInset: CGFloat
    let toastID: String
    let undoID: String
    @Environment(AppEnvironment.self) private var env
    @Environment(\.toastDuration) private var toastDuration
    @State private var shown: DiscardUndo?
    @State private var generation = 0

    func body(content: Content) -> some View {
        content
            .environment(\.showDiscardUndo, { (undo: DiscardUndo) in show(undo) })
            .overlay(alignment: .bottom) {
                if let shown {
                    DiscardUndoToast(text: shown.toast, toastID: toastID, undoID: undoID) { undo(shown) }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12 + bottomInset)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .task(id: generation) {
                guard generation > 0 else { return }
                // 5 s, or longer when a UI test holds toasts longer (`LaunchConfig.toastHold`).
                let hold = max(Duration.seconds(NameSpeakerCopy.undoSeconds), toastDuration)
                try? await Task.sleep(for: hold)
                guard !Task.isCancelled else { return }
                withAnimation(.snappy) { shown = nil }
            }
    }

    private func show(_ undo: DiscardUndo) {
        withAnimation(.snappy) { shown = undo }
        generation += 1
        AccessibilityNotification.Announcement(undo.toast).post()
    }

    private func undo(_ undo: DiscardUndo) {
        do {
            try env.store.undoDiscardSpeaker(undo.voice)
        } catch {
            discardLog.error("Undo discard failed: \(String(describing: error), privacy: .public)")
        }
        withAnimation(.snappy) { shown = nil }
    }
}

/// "Discarded “Speaker 3”" and Undo, in a glass capsule (it floats over the content).
struct DiscardUndoToast: View {
    let text: String
    let toastID: String
    let undoID: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(text)
                .scaledFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(2)
                .accessibilityIdentifier(toastID)
            Button(action: onUndo) {
                Text(NameSpeakerCopy.undoTitle)
                    .scaledFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(DS.Colour.accentText)
                    .frame(minWidth: DS.Space.hit, minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NameSpeakerCopy.undoTitle)
            .accessibilityIdentifier(undoID)
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .contain)
    }
}

#Preview("Discard Undo toast") {
    DiscardUndoToast(text: NameSpeakerCopy.discardedToast("Speaker 3"), toastID: "toast", undoID: "undo") {}
        .padding()
}
