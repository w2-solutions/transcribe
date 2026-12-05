import SwiftUI
import TranscribeCore
import TranscribeKit

/// The owner's sharing words that other screens add to their own prompts (`sharing-ui.md` "Removals that ask"), read
/// from the index read now (`ShareOwnerCoordinator.freshIndex()`). Each is empty when nothing is shared, or when no
/// share transport exists (UI-test and fake-engine runs without a sharing scenario).
@MainActor enum SharingAsks {
    private static func index(_ env: AppEnvironment) -> SharingIndex? { env.sync?.sharing?.freshIndex() }

    /// The people a recording is shared with (the row marker).
    static func sharedNames(_ index: SharingIndex?, recordingID: UUID) -> [String] {
        index?.sharedNames(recordingID: recordingID) ?? []
    }

    /// " It's also removed from Sam's devices." for a delete confirmation.
    static func deleteSuffix(_ env: AppEnvironment, recordingIDs: [UUID]) -> String {
        index(env)?.deleteSuffix(recordingIDs: recordingIDs) ?? ""
    }

    /// " Sam stops seeing the recordings shared through this tag." for a tag's delete confirmation.
    static func deleteTagSuffix(_ env: AppEnvironment, tagID: UUID) -> String {
        index(env)?.deleteTagSuffix(tagID: tagID) ?? ""
    }

    /// " What you share through “Work” moves to the merged tag." for a merge confirmation.
    static func mergeSuffix(_ env: AppEnvironment, loser: UUID, into survivor: UUID, loserTitle: String) -> String {
        index(env)?.mergeSuffix(loser: loser, into: survivor, loserTitle: loserTitle) ?? ""
    }
}

/// Removing a tag that shares a recording, asked first in all three untag paths (the tag picker's apply mode, the row
/// menu's tag toggle, the transcript tag chip's Remove Tag): "Removing 💼 Work stops sharing “Weekly sync” with Sam."
/// with Remove Tag and Cancel. Not asked when another rule keeps every level.
struct UntagQuestion: Identifiable, Equatable {
    let tagID: UUID
    let recordingID: UUID
    let prompt: SharingRemovalPrompt
    var id: String { tagID.uuidString + recordingID.uuidString }

    /// What taking `tagID` off `recording` does (`UntagDecision`, from the index read now).
    enum Outcome {
        /// Nobody loses anything: the tag comes off.
        case remove
        case ask(UntagQuestion)
        /// The index could not be read: the tag stays, and the caller says `SharingCopy.couldntChangeLevel` (a
        /// removal never applies without asking).
        case refuse
    }

    @MainActor static func make(env: AppEnvironment, tagID: UUID, recording: Recording) -> Outcome {
        let sharing = env.sync?.sharing, ready = recording.stage == .ready
        // Read only for a ready recording (any other is shared with nobody, so the tag comes off).
        switch UntagDecision.make(sharing: sharing != nil, index: ready ? sharing?.freshIndex() : nil, tagID: tagID,
                                  recordingID: recording.id, isReady: ready, title: recording.displayTitle) {
        case .remove: return .remove
        case .refuse: return .refuse
        case .ask(let prompt): return .ask(UntagQuestion(tagID: tagID, recordingID: recording.id, prompt: prompt))
        }
    }

    /// Shows a question asked from a context menu a beat later, so it does not race the menu's closing (the tag
    /// picker's rename-then-merge waits the same way).
    @MainActor static func ask(_ question: UntagQuestion, _ show: @escaping @MainActor (UntagQuestion) -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            show(question)
        }
    }
}

extension EnvironmentValues {
    /// Where a row's untag question goes: the list sets it and shows the question beside its own alerts, not from
    /// inside a row. Without it the row asks itself.
    @Entry var untagAsker: (@MainActor (UntagQuestion) -> Void)? = nil
}

extension View {
    /// The untag question while `question` is set; Remove Tag runs `onRemove`. An alert, or with `dialog` a
    /// confirmation dialog: the transcript asks with a dialog, as its Delete does.
    @ViewBuilder
    func untagQuestion(_ question: Binding<UntagQuestion?>, dialog: Bool = false,
                       onRemove: @escaping (UntagQuestion) -> Void) -> some View {
        let shown = Binding(get: { question.wrappedValue != nil }, set: { if !$0 { question.wrappedValue = nil } })
        let title = question.wrappedValue?.prompt.title ?? ""
        if dialog {
            confirmationDialog(title, isPresented: shown, titleVisibility: .visible, presenting: question.wrappedValue) { q in
                Button(SharingCopy.removeTag, role: .destructive) { onRemove(q) }
                    .accessibilityIdentifier(AX.Sharing.untagConfirm)
                Button(SharingCopy.cancel, role: .cancel) {}
            } message: { q in
                if !q.prompt.message.isEmpty { Text(q.prompt.message) }
            }
        } else {
            alert(title, isPresented: shown, presenting: question.wrappedValue) { q in
                Button(SharingCopy.removeTag, role: .destructive) { onRemove(q) }
                    .accessibilityIdentifier(AX.Sharing.untagConfirm)
                Button(SharingCopy.cancel, role: .cancel) {}
            } message: { q in
                if !q.prompt.message.isEmpty { Text(q.prompt.message) }
            }
        }
    }
}
