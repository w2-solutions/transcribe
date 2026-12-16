import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// What the timeline's rows ask of the column, and the questions and sheets that follow: Delete…, Share…, Rename…
/// (when the transcript cannot take it in place), Move to Space, Stop Receiving from Sam…, and the inline ask's
/// answer with its toast. One per column (`MacTimelineColumn`), shown by `MacTimelineActionsHost`, so a row holds no
/// alerts of its own (a row can be redrawn or leave the screen while its question is up).
@MainActor @Observable
final class MacTimelineActions {
    /// The recording whose Delete… asks.
    var pendingDelete: UUID?
    /// Share… (`ShareWithSheet`).
    var shareRequest: ShareRequest?
    /// The Rename alert, for a recording whose transcript cannot rename in place.
    var renaming: Renaming?
    /// The sender whose Stop Receiving… asks.
    var leaving: Leaving?
    var errorText: String?
    /// The inline ask's toast ("Saved as Priya", "Not Priya").
    var askToast: String?

    struct Renaming: Identifiable {
        let id: UUID
        var title: String
        let autoTitle: String?
        let dateTitle: String
        var placeholder: String { TranscriptHeading.placeholder(autoTitle: autoTitle, dateTitle: dateTitle) }
    }

    struct Leaving: Identifiable, Equatable {
        let ownerKey: String
        let name: String
        var id: String { ownerKey }
    }

    // MARK: The inline ask

    /// Yes names the voice as the suggested person (Remember on), No rejects the suggestion; then the toast. A stale ask
    /// (answered or changed elsewhere) changes nothing and says nothing; the row redraws from the store.
    func answer(_ ask: RowAsk, _ answer: RowAsk.Answer, env: AppEnvironment) {
        do {
            let result = try ask.answer(answer, using: env.store)
            // No returns nil too; Yes returns nil only for a stale ask.
            guard answer == .no || result != nil else { return }
            showToast(ask.toast(for: answer))
        } catch {
            errorText = LibraryErrors.message(for: error)
        }
    }

    private func showToast(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
        askToast = nil
        Task { @MainActor in
            await Task.yield()
            askToast = text
        }
    }

    // MARK: Move, rename, delete, leave

    func move(_ recordingID: UUID, to spaceID: UUID?, env: AppEnvironment) {
        do { try env.store.moveRecording(recordingID, toSpace: spaceID) } catch {
            errorText = LibraryErrors.message(for: error)
        }
    }

    /// Rename… selects the recording and turns its transcript's title into a field in place (as the old rows); a
    /// recording with no transcript to show falls back to the Rename alert. Return or Esc then gives the keyboard focus
    /// back to the timeline (`MacSelection.renameFromList`).
    func rename(_ recording: Recording, selection: MacSelection) {
        let id = recording.id
        selection.renameFromList = id
        if TranscriptCommands.requestRename(recordingID: id) { return }
        let fallback = Renaming(id: id, title: recording.title ?? "", autoTitle: recording.autoTitle,
                                dateTitle: DisplayFormat.cardDate(recording.createdAt))
        guard recording.stage != .capturing else { selection.renameFromList = nil; renaming = fallback; return }
        selection.showLibraryRecording(id)
        Task { @MainActor in
            // The transcript appears a frame or two after the selection changes.
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(25))
                if TranscriptCommands.requestRename(recordingID: id) { return }
            }
            selection.renameFromList = nil
            renaming = fallback
        }
    }

    func saveRename(env: AppEnvironment) {
        guard let renaming else { return }
        let title = renaming.title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.renaming = nil
        do { try env.store.rename(id: renaming.id, title: title.isEmpty ? nil : title) } catch {
            errorText = LibraryErrors.message(for: error)
        }
    }

    func delete(_ id: UUID, env: AppEnvironment, selection: MacSelection) {
        pendingDelete = nil
        let fileName = env.libraryRecording(id)?.audioFileName
        if let fileName, env.player.loadedURL == env.paths.audioURL(fileName: fileName) { env.player.stop() }
        if selection.recording == id { selection.recording = nil }
        if selection.tagPickerRequest == id { selection.tagPickerRequest = nil }
        Task { @MainActor in
            await env.coordinator.cancel(id)
            do { try env.store.delete(id: id) } catch { errorText = LibraryErrors.message(for: error) }
        }
    }

    /// Stop Receiving from every zone of that sender (usually one); the window then says "You stopped receiving
    /// recordings from Sam." (`SharingNavigation.showLeft`) and their copies leave the timeline.
    func leave(_ leaving: Leaving, env: AppEnvironment) {
        self.leaving = nil
        guard let shared = env.sharedWithMe else { return }
        let zones = shared.sections().first { $0.ownerKey == leaving.ownerKey }?.zoneNames ?? []
        Task { @MainActor in
            do {
                var left = false
                for zone in zones {
                    if try await shared.leave(ownerKey: leaving.ownerKey, zoneName: zone) { left = true }
                }
                if left { SharingNavigation.shared.showLeft(leaving.name) }
            } catch {
                errorText = SharingCopy.couldntLeave
            }
        }
    }
}

/// Shows `MacTimelineActions`' questions, sheets and toast over the column.
struct MacTimelineActionsHost: ViewModifier {
    let actions: MacTimelineActions
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection

    private var macCopy: DeviceCopy {
        DeviceCopy(platform: .mac, syncOn: env.copy.syncOn, cloudCopyKept: env.copy.cloudCopyKept)
    }

    func body(content: Content) -> some View {
        @Bindable var actions = actions
        content
            .confirmationDialog(macCopy.deleteRecordingTitle,
                                isPresented: Binding(get: { actions.pendingDelete != nil },
                                                     set: { if !$0 { actions.pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let id = actions.pendingDelete { actions.delete(id, env: env, selection: selection) }
                }
                .accessibilityIdentifier(AX.MacHome.deleteConfirm)
                Button("Cancel", role: .cancel) {}
            } message: {
                // The people who lose their copy of it (`sharing-ui.md` "Removals that ask").
                Text(macCopy.deleteRecordingMessage
                     + (actions.pendingDelete.map { SharingAsks.deleteSuffix(env, recordingIDs: [$0]) } ?? ""))
            }
            .confirmationDialog(actions.leaving.map { SharingCopy.leaveTitle($0.name) } ?? "",
                                isPresented: Binding(get: { actions.leaving != nil },
                                                     set: { if !$0 { actions.leaving = nil } }),
                                titleVisibility: .visible, presenting: actions.leaving) { leaving in
                Button(SharingCopy.stopReceiving, role: .destructive) { actions.leave(leaving, env: env) }
                    .accessibilityIdentifier(AX.SharedWithMe.leaveConfirm)
                Button(SharingCopy.cancel, role: .cancel) {}
            } message: { leaving in
                Text(SharingCopy(platform: .mac).leaveMessage(leaving.name))
            }
            .shareWithSheet($actions.shareRequest)
            .alert("Rename recording", isPresented: Binding(get: { actions.renaming != nil },
                                                            set: { if !$0 { actions.renaming = nil } })) {
                TextField("Title", text: Binding(get: { actions.renaming?.title ?? "" }, set: { actions.renaming?.title = $0 }),
                          prompt: Text(actions.renaming?.placeholder ?? "Title"))
                    .accessibilityIdentifier(AX.Transcript.Menu.renameField)
                Button("Save") { actions.saveRename(env: env) }
                    .accessibilityIdentifier(AX.Transcript.Menu.renameSave)
                Button("Cancel", role: .cancel) { actions.renaming = nil }
            } message: {
                Text(TranscriptHeading.emptyFieldNote(autoTitle: actions.renaming?.autoTitle) + ".")
            }
            .alert("Something went wrong", isPresented: Binding(get: { actions.errorText != nil },
                                                               set: { if !$0 { actions.errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actions.errorText ?? "")
            }
            .toast(actions.askToast, systemImage: "checkmark", id: AX.Home.askToast)
    }
}
