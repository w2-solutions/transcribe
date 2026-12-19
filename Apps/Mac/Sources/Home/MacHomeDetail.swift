import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac home's detail pane (glass build of 2026-12-19, board Main; `home-timeline-built.md` "Mac window shell (glass
/// build)"). It shows, the first that applies: the running recording in place (`MacRecordingPane`, while the recording
/// lives in the pane and is the one shown); the selected row's transcript, the user's own (`TranscriptView`) or a copy
/// shared with them (`SharedTranscriptView`, read where it is in `Sharing.store`); the first-launch pane
/// (`MacFirstLaunchPane`) while the library is empty or after Help → Get Started; else "Select a recording". A copy
/// withdrawn while it was on screen says so in place ("Sam stopped sharing this recording.").
///
/// It draws no white card round a transcript any more: the transcript's own layout (`MacTranscriptPaneLayout`) draws
/// the toolbar strip, the white pane and the inspector, and this pane hands it the inspector's state
/// (`\.transcriptInspector`, `MacSelection.inspector`) and whether the window has room for it
/// (`\.transcriptInspectorFits`, `MacHomeLayout.fit`). Everything else sits under the top bar's strip.
///
/// Wired as before: a click on a turn gives the transcript the keyboard focus, Space plays and pauses, and the menu
/// commands find the transcript through `macTranscriptID` / `macSharedCopyKey`. Selection stays in `MacSelection` (a
/// shared copy as its sender's sidebar item and `sharedCopy`), so `MacCommands` (Copy, Export, Find, Tags…, Play) work
/// unchanged.
struct MacHomeDetail: View {
    /// The window is wide enough for the transcript's inspector (`MacHomeLayout.fit`).
    var inspectorFits = true

    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(\.openSettings) private var openSettings
    @FocusState private var transcriptFocused: Bool
    @Query(Self.oneRecording) private var anyRecording: [Recording]
    @State private var home = MacHomeState.shared

    private static var oneRecording: FetchDescriptor<Recording> {
        var d = FetchDescriptor<Recording>()
        d.fetchLimit = 1
        return d
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.MacHome.pane)
    }

    /// The recording runs, lives in the pane (not popped out to its window) and is what the pane shows.
    private var showsLiveRecording: Bool {
        env.recorder.isActive && selection.showsLiveRecording && home.recordingPlacement == .pane
    }

    private var libraryIsEmpty: Bool {
        anyRecording.isEmpty && env.sharedWithMe?.hasSenders != true
    }

    @ViewBuilder private var content: some View {
        if showsLiveRecording {
            // Fills the pane and draws its own rounded dark surface (W4); kept under the top bar's strip.
            underTopBar { MacRecordingPane() }
        } else if let owner = selection.sidebar.sharedOwnerKey {
            if let key = selection.sharedCopy, env.sharedWithMe?.copy(key: key)?.ownerKey == owner {
                sharedTranscript(key)
            } else if let withdrawn = SharingNavigation.shared.withdrawnHere, withdrawn.ownerKey == owner,
                      selection.sharedCopy == nil || selection.sharedCopy == withdrawn.key {
                underTopBar {
                    Text(withdrawn.text)
                        .font(DS.Typo.subheadline)
                        .foregroundStyle(DS.Colour.secondary)
                        .multilineTextAlignment(.center)
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier(AX.MacHome.withdrawn)
                        .staticTextOnMac()
                        // The notice belongs to the copy it named: choosing anything else ends it.
                        .onDisappear { SharingNavigation.shared.withdrawnHere = nil }
                }
            } else {
                nothingChosen
            }
        } else if selection.sidebar.libraryFilter != nil, let id = selection.recording,
                  env.libraryRecording(id) != nil {
            ownTranscript(id)
        } else {
            nothingChosen
        }
    }

    /// With no transcript to show: the first-launch pane while there is nothing to select (or after Help → Get
    /// Started), else "Select a recording".
    @ViewBuilder private var nothingChosen: some View {
        if libraryIsEmpty || home.getStartedRequested {
            underTopBar { MacFirstLaunchPane() }
        } else {
            underTopBar {
                Text("Select a recording")
                    .font(DS.Typo.listTitle)
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier(AX.MacHome.detailEmpty)
                    .staticTextOnMac()
            }
        }
    }

    /// A pane that is not a transcript: under the top bar's strip, with the window's gap at the trailing and bottom
    /// edges (a transcript's layout keeps the same gaps itself).
    private func underTopBar<Pane: View>(@ViewBuilder _ pane: () -> Pane) -> some View {
        pane()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, MacHomeMetrics.topBarHeight)
            .padding(.trailing, MacHomeMetrics.paneInset)
            .padding(.bottom, MacHomeMetrics.paneInset)
    }

    /// The inspector's state, kept across recordings (`MacSelection.inspector`; saved by `MacHomeView`).
    private var inspector: Binding<TranscriptInspectorState> {
        Binding(get: { selection.inspector }, set: { selection.inspector = $0 })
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
            .environment(\.transcriptInspector, inspector)
            .environment(\.transcriptInspectorFits, inspectorFits)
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
            .environment(\.transcriptInspector, inspector)
            .environment(\.transcriptInspectorFits, inspectorFits)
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
