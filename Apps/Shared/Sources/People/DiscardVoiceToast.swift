import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// A discard that can still be undone: what the store returned (`DiscardedVoice`) and the toast's words.
struct PeopleDiscardUndo: Identifiable, Equatable {
    let id = UUID()
    let voice: DiscardedVoice
    /// "Discarded “Speaker 3”" (`PeopleScreen.discardToast`).
    let text: String

    init(voice: DiscardedVoice, ordinal: Int) {
        self.voice = voice
        self.text = PeopleScreen.discardToast(ordinal: ordinal)
    }
}

/// The toast after Discard Voice (`people.md` "Discard Voice"): "Discarded “Speaker 3”" with Undo, for
/// `PeopleScreen.undoSeconds` (longer under VoiceOver, so Undo can be reached). People shows it above the tab bar; the
/// Mac's People list (2.13) and the Name sheet's Discard (2.5) can show it too.
struct DiscardVoiceToast: View {
    let text: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(PeopleScreen.undo, action: onUndo)
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DS.Colour.accentText)
                .frame(minHeight: DS.Space.hit)
                .contentShape(Rectangle())
                .accessibilityIdentifier(AX.People.discardUndo)
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text)
        .accessibilityValue(text)
        .accessibilityIdentifier(AX.People.discardToast)
    }
}

extension View {
    /// Shows the discard toast at the bottom while `undo` is set, and clears it after `PeopleScreen.undoSeconds`
    /// (twice that under VoiceOver). Undo calls `LibraryStoring.undoDiscardSpeaker` and clears it.
    func discardVoiceToast(_ undo: Binding<PeopleDiscardUndo?>, store: any LibraryStoring,
                           onError: @escaping (String) -> Void = { _ in }) -> some View {
        modifier(DiscardVoiceToastHost(undo: undo, store: store, onError: onError))
    }
}

private struct DiscardVoiceToastHost: ViewModifier {
    @Binding var undo: PeopleDiscardUndo?
    let store: any LibraryStoring
    let onError: (String) -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.toastDuration) private var toastDuration

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let current = undo {
                    DiscardVoiceToast(text: current.text) {
                        do {
                            try store.undoDiscardSpeaker(current.voice)
                        } catch {
                            onError(PersonErrors.describe(error))
                        }
                        undo = nil
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .frame(maxWidth: 520)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: current.id) {
                        // 5 s (10 s under VoiceOver), or longer when a UI test holds toasts longer
                        // (`LaunchConfig.toastHold`), as the Name sheet's discard toast does.
                        let seconds = PeopleScreen.undoSeconds * (voiceOver ? 2 : 1)
                        try? await Task.sleep(for: max(.seconds(seconds), toastDuration))
                        guard !Task.isCancelled else { return }
                        if undo?.id == current.id { undo = nil }
                    }
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: undo?.id)
    }
}

/// The words for a store error on People and a person's page (as the old Voice profile said them).
enum PersonErrors {
    static func describe(_ error: any Error) -> String {
        switch error {
        case StoreError.invalidName: "Enter a name."
        case StoreError.notFound: "That voice no longer exists."
        case StoreError.notImplemented: "This isn't available yet."
        case StoreError.invariant(let text): text
        case StoreError.groupChanged: groupChangedText
        default: error.localizedDescription
        }
    }

    static let groupChangedText = "These samples just changed. Try again."
}
