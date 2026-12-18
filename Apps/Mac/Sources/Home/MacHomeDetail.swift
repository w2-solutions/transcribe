import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac home's right pane (board A2-Mac; `home-timeline.md` "Mac home as built"): white, radius 18, inset 12, with
/// the selected row's transcript, the user's own (`TranscriptView`) or a copy shared with them (`SharedTranscriptView`,
/// read where it is in `Sharing.store`). With nothing selected: "Select a recording" (plain ground with an empty
/// library, where the timeline's own message is the only one). A copy withdrawn while it was on screen says so in
/// place ("Sam stopped sharing this recording.").
///
/// Wired as the old detail column (`MacRootView.detailRoot`): a click on a turn gives the transcript the keyboard focus,
/// Space plays and pauses, the chat inspector stays open across transcripts, and the menu commands find the transcript
/// through `macTranscriptID` / `macSharedCopyKey`. Selection stays in `MacSelection` (a shared copy as its sender's
/// sidebar item and `sharedCopy`), so `MacCommands` (Copy, Export, Find, Tags…, Play) work unchanged.
struct MacHomeDetail: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(\.openSettings) private var openSettings
    @FocusState private var transcriptFocused: Bool
    @Query(Self.oneRecording) private var anyRecording: [Recording]

    private static var oneRecording: FetchDescriptor<Recording> {
        var d = FetchDescriptor<Recording>()
        d.fetchLimit = 1
        return d
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MacHomeMetrics.paneRadius, style: .continuous)
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DS.Colour.surface, in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(DS.Colour.divider, lineWidth: 0.5) }
            .padding([.top, .bottom, .trailing], MacHomeMetrics.paneInset)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.MacHome.pane)
    }

    @ViewBuilder private var content: some View {
        if let owner = selection.sidebar.sharedOwnerKey {
            if let key = selection.sharedCopy, env.sharedWithMe?.copy(key: key)?.ownerKey == owner {
                sharedTranscript(key)
            } else if let withdrawn = SharingNavigation.shared.withdrawnHere, withdrawn.ownerKey == owner,
                      selection.sharedCopy == nil || selection.sharedCopy == withdrawn.key {
                Text(withdrawn.text)
                    .font(DS.Typo.subheadline)
                    .foregroundStyle(DS.Colour.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .accessibilityIdentifier(AX.MacHome.withdrawn)
                    .staticTextOnMac()
                    // The notice belongs to the copy it named: choosing anything else ends it.
                    .onDisappear { SharingNavigation.shared.withdrawnHere = nil }
            } else {
                emptyText
            }
        } else if selection.sidebar.libraryFilter != nil, let id = selection.recording,
                  env.libraryRecording(id) != nil {
            ownTranscript(id)
        } else {
            emptyText
        }
    }

    @ViewBuilder private var emptyText: some View {
        if anyRecording.isEmpty, env.sharedWithMe?.hasSenders != true {
            Color.clear
        } else {
            Text("Select a recording")
                .font(DS.Typo.listTitle)
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityIdentifier(AX.MacHome.detailEmpty)
                .staticTextOnMac()
        }
    }

    private func ownTranscript(_ id: UUID) -> some View {
        TranscriptView(recordingID: id).id(id)
            .environment(\.transcriptPlaybackStarted, {
                selection.renameFromList = nil
                transcriptFocused = true
            })
            // Return or Esc in the title field: the focus goes back to the timeline after a row's Rename…, else here.
            .environment(\.transcriptTitleKeyboardEnd, {
                if selection.renameFromList == id {
                    selection.renameFromList = nil
                    selection.listFocusRequest += 1
                } else {
                    transcriptFocused = true
                }
            })
            .environment(\.transcriptChatPresented, Binding(get: { selection.chatOpen },
                                                           set: { selection.chatOpen = $0 }))
            .environment(\.transcriptOpenSummariesSettings, {
                navigator.show(MacSettingsPane.models)
                openSettings()
            })
            .focusedSceneValue(\.macTranscriptID, id)
            .focusedValue(\.macTranscriptFocused, id)
            .focusable()
            .focused($transcriptFocused)
            .focusEffectDisabled()
            .onKeyPress(.space) {
                // A space typed into a field (Find in transcript, a rename) is text, never Play.
                if Self.textFieldHasFocus { return .ignored }
                return env.togglePlayback(of: id) ? .handled : .ignored
            }
    }

    private func sharedTranscript(_ key: String) -> some View {
        SharedTranscriptView(copyKey: key).id(key)
            .environment(\.transcriptPlaybackStarted, { transcriptFocused = true })
            .environment(\.transcriptChatPresented, Binding(get: { selection.chatOpen },
                                                           set: { selection.chatOpen = $0 }))
            .environment(\.transcriptOpenSummariesSettings, {
                navigator.show(MacSettingsPane.models)
                openSettings()
            })
            .focusedSceneValue(\.macSharedCopyKey, key)
            .focusedValue(\.macSharedCopyFocused, key)
            .focusable()
            .focused($transcriptFocused)
            .focusEffectDisabled()
            .onKeyPress(.space) {
                if Self.textFieldHasFocus { return .ignored }
                return env.toggleSharedPlayback(of: key) ? .handled : .ignored
            }
    }

    /// The key window's first responder is a text field's editor (or a text view): keys are typing there.
    private static var textFieldHasFocus: Bool {
        NSApp.keyWindow?.firstResponder is NSText
    }
}
