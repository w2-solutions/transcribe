import AppKit
import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeKit

/// Values the focused main window publishes for the menu commands.
extension FocusedValues {
    /// The transcript showing in the main window's detail column (while the main window is key).
    @Entry var macTranscriptID: UUID?
    /// The transcript, only while keyboard focus is inside the detail column: Find then opens the transcript's find
    /// bar instead of focusing the list's search field.
    @Entry var macTranscriptFocused: UUID?
    /// The shared copy (`SharedCopy.key`) showing in the home's right pane:
    /// Copy, Copy as Text, Export, Find and Play/Pause act on it (`sharing-ui.md` "Mac selection").
    @Entry var macSharedCopyKey: String?
    /// The shared copy, only while keyboard focus is inside the detail column (Find opens its find bar).
    @Entry var macSharedCopyFocused: String?
}

/// The Mac menu commands (glass build of 2026-12-19, board M-AppMenus; `mac-menus.md`). Only commands that exist are
/// here; what the board draws and no call exists for is listed in `mac-menus.md`.
/// - Transcribe: Check for Updates… or Update Available… (after About), Shortcuts… (after Settings; opens Settings →
///   General, where the shortcuts are).
/// - File: New Recording ⌘N, New Space…, Import Audio… ⌘O.
/// - Edit: Find in Transcript ⌘F (the find bar of the transcript on screen, else the search field), Search Library
///   ⌥⌘F (the search field).
/// - View: Recordings ⌘1, People ⌘2, Shared with Me, Hide/Show Sidebar, Hide/Show Inspector, Hide Filler Words,
///   Manage Spaces…, Manage Tags…, Sync Now ⌘R.
/// - Record: New Recording, the three Record verbs with the tick, Pause / Resume, Mark This Moment, Stop Recording ⌘.,
///   Pop Out Recording, the dictation key lines, Copy Last Dictation…, Always-On ▸, Ask to Record Calls, Import Audio….
/// - Recording: Rename…, Tags… ⌘T, Move to Space ▸, Copy Transcript ⇧⌘C (always with speakers and times), Copy
///   Transcript as Text ⌥⇧⌘C, Export Transcript… ⇧⌘E, Show Summary, Show Info, Show Chat / Hide Chat ⌘J, Redo Summary,
///   Tags and Space, Download Audio Now.
/// - Speakers: Name Next Unnamed Speaker ⇧⌘N, Show People.
/// - Playback: Play / Pause.
///
/// A command that is in two menus (New Recording, Import Audio…, People) carries its key in one of them only: File
/// and View keep the keys they had. Copy, Export and Find go through `TranscriptCommands`, the path the transcript's
/// own Copy control uses, so the text, the glyph, the toast and what VoiceOver hears are the same however the user
/// asked. ⌘J is one item: while a recording shows in the main window's pane it opens the chat over the live text
/// (`MacHomeState.liveChatOpen`), otherwise the transcript's Chat tab.
///
/// Every start goes through `MacRecordingStarter`. Space plays and pauses from the transcript itself (`onKeyPress` in
/// `MacRootView`), so typing a space in a text field never toggles playback; the Play / Pause item therefore carries
/// no key equivalent. Delete (⌫) is the recording list's `onDeleteCommand`; Settings (⌘,) is the system's.
struct MacCommands: Commands {
    let env: AppEnvironment
    let router: Router
    let selection: MacSelection
    let updater: AppUpdater
    let shortcuts: MacShortcuts
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @FocusedValue(\.macTranscriptID) private var focusedTranscript
    /// The transcript on screen offers chat: its Chat tab shows (the ready layout, failed with turns included, with
    /// turns). Published by the transcript from the turns it decoded, so the menu bar decodes nothing.
    @FocusedValue(\.transcriptOffersChat) private var transcriptOffersChat
    @FocusedValue(\.macSharedCopyKey) private var focusedSharedCopy

    private var home: MacHomeState { MacHomeState.shared }

    /// The recording a command acts on: the transcript on screen, else the timeline's selection (none while a shared
    /// copy is selected).
    private var recordingID: UUID? {
        focusedTranscript ?? (selection.sidebar.libraryFilter == nil ? nil : selection.recording)
    }

    var body: some Commands {
        // Always present; disabled while updates are off (Debug, test runs) or a check is already running. "Update
        // Available…" while an update waits (D23): it brings up Sparkle's window for that update.
        CommandGroup(after: .appInfo) {
            Button(UpdateCopy.checkTitle(pendingVersion: updater.pendingVersion)) { updater.checkForUpdates() }
                .disabled(!updater.controlsEnabled)
        }
        // Settings at General, which holds the global shortcuts since the glass build: they are otherwise easy to miss.
        CommandGroup(after: .appSettings) {
            Button(ShortcutCopy.menuItem) {
                shortcuts.navigator.show(MacSettingsPane.general)
                openSettings()
            }
        }
        CommandGroup(replacing: .newItem) {
            Button(MenuBarCopy.newRecording) { shortcuts.starter.start(origin: .menuCommand) }
                .keyboardShortcut("n")
            Button(Self.newSpace) { ask { home.newSpaceRequested = true } }
            Button(Self.importAudioTitle) { importAudio() }
                .keyboardShortcut("o")
        }
        CommandGroup(after: .textEditing) {
            Button(Self.findInTranscript) { find() }
                .keyboardShortcut("f")
            Button(Self.searchLibraryTitle) { searchLibrary() }
                .keyboardShortcut("f", modifiers: [.command, .option])
        }
        CommandGroup(before: .toolbar) {
            viewPlaces
            viewPanels
            viewManage
        }
        CommandMenu(Self.recordMenu) {
            recordStart
            recordRunning
            recordDictation
            recordRest
        }
        CommandMenu(Self.recordingMenu) {
            recordingEdit
            recordingCopy
            recordingInspector
            recordingAI
        }
        CommandMenu(Self.speakersMenu) {
            Button(Self.nameNextSpeakerTitle) { nameNextSpeaker() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(nextUnnamed == nil)
            Divider()
            // People's key (⌘2) is on View → People.
            Button(Self.showPeople) { ask { home.show(.people) } }
        }
        CommandMenu("Playback") {
            Button(env.player.isPlaying ? "Pause" : "Play") {
                if let id = focusedTranscript {
                    env.togglePlayback(of: id)
                } else if let key = focusedSharedCopy {
                    env.toggleSharedPlayback(of: key)
                }
            }
            .disabled(!env.hasLocalAudio(focusedTranscript) && !sharedCopyHasAudio)
        }
    }

    // MARK: Titles new in the glass build (the others are the kit's)

    static let recordMenu = "Record"
    static let recordingMenu = "Recording"
    static let speakersMenu = "Speakers"
    static let newSpace = "New Space…"
    static let importAudioTitle = "Import Audio…"
    static let findInTranscript = "Find in Transcript"
    static let searchLibraryTitle = "Search Library"
    static let sharedWithMe = "Shared with Me"
    static let hideSidebar = "Hide Sidebar"
    static let showSidebar = "Show Sidebar"
    static let hideInspector = "Hide Inspector"
    static let showInspectorTitle = "Show Inspector"
    static let pause = "Pause"
    static let resume = "Resume"
    static let markThisMoment = "Mark This Moment"
    static let popOutRecording = "Pop Out Recording"
    static let renameTitle = "Rename…"
    static let showSummary = "Show Summary"
    static let showInfo = "Show Info"
    static let downloadAudioNow = "Download Audio Now"
    static let nameNextSpeakerTitle = "Name Next Unnamed Speaker"
    static let showPeople = "Show People"

    // MARK: View

    @ViewBuilder private var viewPlaces: some View {
        Button(MacHomePane.recordings.title) { ask { home.show(.recordings) } }
            .keyboardShortcut("1")
        Button(MacHomePane.people.title) { ask { home.show(.people) } }
            .keyboardShortcut("2")
        Button(Self.sharedWithMe) {
            ask { MacRootView.showShared(copyKey: nil, ownerKey: nil, selection: selection, env: env) }
        }
        .disabled(env.sharedWithMe?.hasSenders != true)
        Divider()
    }

    @ViewBuilder private var viewPanels: some View {
        Button(env.settings.macSidebarHidden ? Self.showSidebar : Self.hideSidebar) {
            env.settings.macSidebarHidden.toggle()
        }
        Button(selection.inspector.isOpen ? Self.hideInspector : Self.showInspectorTitle) {
            selection.inspector.isOpen.toggle()
        }
        .disabled(focusedTranscript == nil && focusedSharedCopy == nil)
        Toggle("Hide Filler Words", isOn: Binding(get: { env.settings.removeFillers },
                                                  set: { env.settings.removeFillers = $0 }))
        Divider()
    }

    @ViewBuilder private var viewManage: some View {
        Button("Manage Spaces…") { ask { home.manageSpacesRequested = true } }
        Button(SearchTabCopy.manageTagsMenu) { ask { home.manageTagsRequested = true } }
        Button("Sync Now") { Task { await env.sync?.refreshNow() } }
            .keyboardShortcut("r")
            .disabled(env.sync == nil || !env.settings.syncEnabled)
        Divider()
    }

    // MARK: Record

    /// New Recording (its key, ⌘N, is on File → New Recording) and the three verbs, each of which makes its source
    /// this Mac's and records with it.
    @ViewBuilder private var recordStart: some View {
        Button(MenuBarCopy.newRecording) { shortcuts.starter.start(origin: .menuCommand) }
        MacRecordFromMenu(env: env, starter: shortcuts.starter, origin: .menuCommand, asSubmenu: false)
        Divider()
    }

    /// For a recording in progress; greyed otherwise.
    @ViewBuilder private var recordRunning: some View {
        Button(isPaused ? Self.resume : Self.pause) {
            Task { isPaused ? await env.recorder.resume() : await env.recorder.pause() }
        }
        .disabled(!canPauseOrMark)
        Button(Self.markThisMoment) { Task { await env.recorder.markMoment() } }
            .disabled(!canPauseOrMark)
        Button(MenuBarCopy.stopRecording) { Task { await shortcuts.starter.stop() } }
            .keyboardShortcut(".")
            .disabled(!env.recorder.isActive)
        Button(Self.popOutRecording) { shortcuts.starter.popOut() }
            .disabled(!env.recorder.isActive || home.recordingPlacement != .pane)
        Divider()
    }

    @ViewBuilder private var recordDictation: some View {
        MacDictationKeyLines(bindings: shortcuts.settings.bindings)
        // The last dictation's text, kept in memory for 10 minutes: a paste into an app that ignored ⌘V, or a
        // clipboard replaced since, can be recovered, and a misheard word fixed first (LastDictationPanel).
        Button(ShortcutCopy.copyLastDictation) { openWindow(id: LastDictationPanel.windowID) }
            .disabled(shortcuts.dictation.lastText == nil)
        Divider()
    }

    @ViewBuilder private var recordRest: some View {
        Menu(MenuBarCopy.alwaysOnMenu) {
            if menuBarState.alwaysOnStatusLine != nil {
                MacAlwaysOnMenuItems(env: env, shortcuts: shortcuts, state: menuBarState)
            } else {
                // The consent sheet in the main window the first time, otherwise straight on.
                Button(AlwaysOnMenuItem.title) {
                    if !env.settings.alwaysOnConsentShown { openWindow(id: "main") }
                    AlwaysOnMenuItem.choose(env: env, selection: selection)
                }
                .disabled(!AlwaysOnMenuItem.isOffered(env))
            }
        }
        MacAskToRecordCallsToggle(settings: env.settings)
        Divider()
        // Its key, ⌘O, is on File → Import Audio….
        Button(Self.importAudioTitle) { importAudio() }
    }

    private var isPaused: Bool {
        if case .paused = env.recorder.state { return true }
        return false
    }

    private var canPauseOrMark: Bool {
        switch env.recorder.state {
        case .recording, .paused: true
        case .idle, .starting, .stopping: false
        }
    }

    /// Always-on's lines, as the menu bar item's menu has them.
    private var menuBarState: MenuBarState {
        MenuBarState.resolve(recorder: env.recorder.state, dictationBusy: shortcuts.dictation.isBusy,
                             launched: env.isLaunched, alwaysOn: env.settings.alwaysOn ? env.alwaysOn.menuInput : nil)
    }

    // MARK: Recording

    @ViewBuilder private var recordingEdit: some View {
        Button(Self.renameTitle) { rename() }
            .disabled(taggable == nil)
        Button("Tags…") { showTags() }
            .keyboardShortcut("t")
            .disabled(taggable == nil)
        moveToSpace
        Divider()
    }

    /// Move to Space ▸: the spaces with the recording's own ticked, then No Space; filed by hand, as the row's menu
    /// does. One plain disabled item with no recording or no space (`.disabled` on a Menu greys only its items, G4).
    @ViewBuilder private var moveToSpace: some View {
        let spaces = Spaces.items((try? env.store.spaces()) ?? [])
        if let recording = taggable, !spaces.isEmpty {
            Menu(HomeScreen.moveToSpaceTitle) {
                ForEach(spaces) { space in
                    Toggle(space.name, isOn: Binding(get: { recording.spaceID == space.id },
                                                     set: { if $0 { move(recording.id, to: space.id) } }))
                }
                Divider()
                Toggle(HomeScreen.noSpaceTitle, isOn: Binding(get: { recording.spaceID == nil },
                                                              set: { if $0 { move(recording.id, to: nil) } }))
            }
        } else {
            Button(HomeScreen.moveToSpaceTitle) {}
                .disabled(true)
        }
    }

    @ViewBuilder private var recordingCopy: some View {
        Button("Copy Transcript") { copy(textOnly: false) }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(readyRecording == nil && sharedCopy == nil)
        Button("Copy Transcript as Text") { copy(textOnly: true) }
            .keyboardShortcut("c", modifiers: [.command, .option, .shift])
            .disabled(readyRecording == nil && sharedCopy == nil)
        Button("Export Transcript…") { export() }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(readyRecording == nil && sharedCopy == nil)
        Divider()
    }

    /// The inspector's tabs. A shared copy has Summary and Chat only.
    @ViewBuilder private var recordingInspector: some View {
        Button(Self.showSummary) { showInspector(.summary) }
            .disabled(focusedTranscript == nil && focusedSharedCopy == nil)
        Button(Self.showInfo) { showInspector(.info) }
            .disabled(focusedTranscript == nil)
        Button(chatShows ? SummaryCopy.hideChat : SummaryCopy.showChat) { toggleChat() }
            .keyboardShortcut("j")
            .disabled(!liveRecordingInPane && transcriptOffersChat != true)
            .accessibilityIdentifier(AX.Mac.menuChat)
        Divider()
    }

    @ViewBuilder private var recordingAI: some View {
        // The summary again, then tags, space and sections picked again, with this Mac's first ready model (the
        // transcript's ⋯ offers the choice of model).
        Button(AIPassCopy.redo) {
            if let recording = redoable { env.summaries?.redoAll(recording.id) }
        }
        .disabled(redoable == nil)
        Button(Self.downloadAudioNow) {
            if let recording = downloadable { env.sync?.audio?.downloadNow(recording.id) }
        }
        .disabled(downloadable == nil)
    }

    // MARK: Recording commands

    /// A recording that can be tagged, renamed or moved now: any stage but capturing.
    private var taggable: Recording? {
        guard let id = recordingID, let r = env.libraryRecording(id), r.stage != .capturing else { return nil }
        return r
    }

    /// The shared copy on screen, when it has a transcript to copy or export.
    private var sharedCopy: SharedCopy? {
        guard selection.sidebar.sharedOwnerKey != nil, let key = focusedSharedCopy ?? selection.sharedCopy,
              let copy = env.sharedWithMe?.copy(key: key), copy.transcriptData != nil else { return nil }
        return copy
    }

    /// The shared copy on screen has its audio here.
    private var sharedCopyHasAudio: Bool {
        guard let key = focusedSharedCopy, let shared = env.sharedWithMe else { return false }
        return shared.audioState(copyKey: key).playableURL != nil
    }

    /// A recording with a transcript to copy or export.
    private var readyRecording: Recording? {
        guard let id = recordingID, let r = env.libraryRecording(id), r.stage == .ready, r.transcript != nil else { return nil }
        return r
    }

    /// The recording ⋯ Redo Summary, Tags and Space would be offered for (`SummaryJobs.offersRedo`).
    private var redoable: Recording? {
        guard let recording = readyRecording, let jobs = env.summaries, jobs.offersRedo(recording) else { return nil }
        return recording
    }

    /// A recording whose audio is in iCloud and not here: what the transcript's Download Now or Try Again acts on.
    private var downloadable: Recording? {
        guard let id = recordingID, let recording = env.libraryRecording(id), let audio = env.sync?.audio else { return nil }
        switch audio.state(of: recording) {
        case .inICloud, .failed: return recording
        case .local, .checking, .downloading, .notInICloud, .syncAudioOffHere, .syncOffHere, .needsUpdate: return nil
        }
    }

    /// The first voice of the recording on screen that still needs a name, for the Name sheet.
    private var nextUnnamed: NameSpeakerContext? {
        guard let recording = readyRecording, let speaker = recording.speakersNeedingName.first else { return nil }
        return NameSpeakerContext(recordingID: recording.id, key: speaker.key, mode: .name)
    }

    /// The recording shows in the main window's pane while it runs: ⌘J is its chat over the live text.
    private var liveRecordingInPane: Bool {
        env.recorder.isActive && selection.showsLiveRecording && home.recordingPlacement == .pane
    }

    private var chatShows: Bool {
        liveRecordingInPane ? home.liveChatOpen : selection.chatOpen
    }

    /// Brings the main window forward (it may be closed or behind Settings), then asks it.
    private func ask(_ request: () -> Void) {
        openWindow(id: "main")
        request()
    }

    private func importAudio() {
        openWindow(id: "main")
        selection.importRequested = true
    }

    /// Show Chat / Hide Chat (⌘J): the live chat while a recording shows in the pane, else the transcript's Chat tab.
    private func toggleChat() {
        if liveRecordingInPane {
            home.liveChatOpen.toggle()
        } else {
            selection.chatOpen.toggle()
        }
    }

    private func showInspector(_ tab: TranscriptInspectorTab) {
        selection.inspector = TranscriptInspectorState(isOpen: true, tab: tab)
    }

    /// Name Next Unnamed Speaker (⇧⌘N): the Name sheet for the first voice without a name, over the main window.
    private func nameNextSpeaker() {
        guard let context = nextUnnamed else { return }
        openWindow(id: "main")
        router.nameSpeaker(context)
    }

    /// Rename…: the transcript's title turns into a field in place. With no transcript of the recording on screen it
    /// is selected first; the transcript appears a frame or two later.
    private func rename() {
        guard let recording = taggable else { return }
        let id = recording.id
        if TranscriptCommands.requestRename(recordingID: id) { return }
        openWindow(id: "main")
        selection.showLibraryRecording(id)
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(25))
                if TranscriptCommands.requestRename(recordingID: id) { return }
            }
        }
    }

    /// Filed by hand. A move the store refuses changes nothing, and the Mac beeps.
    private func move(_ recordingID: UUID, to spaceID: UUID?) {
        do {
            try env.store.moveRecording(recordingID, toSpace: spaceID)
        } catch {
            NSSound.beep()
        }
    }

    /// Tags… (⌘T): the tag picker, anchored to the transcript's "Add tag" when the transcript is on screen, else to
    /// the recording's row in the list.
    private func showTags() {
        guard let r = taggable else { return }
        if TranscriptCommands.requestTags(recordingID: r.id) { return }
        openWindow(id: "main")
        selection.showLibraryRecording(r.id)
        selection.tagPickerRequest = r.id
    }

    /// Export Transcript… (⇧⌘E): the transcript on screen opens its save panel (as Copy ▸ Export…); with no transcript
    /// of it showing (the main window was closed), the main window's own exporter writes the same file.
    private func export() {
        if readyRecording == nil, let copy = sharedCopy {
            SharedTranscriptCommands.requestExport(copy.key)
            return
        }
        guard let r = readyRecording else { return }
        if TranscriptCommands.requestExport(recordingID: r.id) { return }
        openWindow(id: "main")
        selection.exportRequest = r.id
    }

    /// Copy Transcript always copies with speakers and times; as Text, the words only. Hide filler words applies.
    private func copy(textOnly: Bool) {
        if readyRecording == nil, let copy = sharedCopy {
            SharedTranscriptCommands.copy(copy, style: textOnly ? .textOnly : .withSpeakersAndTimes,
                                          hideFillers: env.settings.removeFillers)
            return
        }
        guard let r = readyRecording else { return }
        TranscriptCommands.copy(r, style: textOnly ? .textOnly : .withSpeakersAndTimes,
                                hideFillers: env.settings.removeFillers)
    }

    /// Find in Transcript (⌘F): the find bar of the transcript on screen, whether or not it has the keyboard focus
    /// (decision 6 of the glass build), and of the shared copy on screen or chosen in the list. With no transcript
    /// shown, the search field.
    private func find() {
        if let id = focusedTranscript, TranscriptCommands.requestFind(recordingID: id) { return }
        if selection.sidebar.sharedOwnerKey != nil, let key = focusedSharedCopy ?? selection.sharedCopy,
           SharedTranscriptCommands.requestFind(key) { return }
        selection.searchFocusRequest += 1
    }

    /// Search Library (⌥⌘F): the main window's search field.
    private func searchLibrary() {
        openWindow(id: "main")
        selection.searchFocusRequest += 1
    }
}

extension AppEnvironment {
    /// The recording with this id, when it is in the library.
    func libraryRecording(_ id: UUID) -> Recording? {
        var descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? container.mainContext.fetch(descriptor).first
    }

    /// The transcript on screen has its audio on this Mac (a synced recording's audio may not be: not in iCloud, not
    /// downloaded yet, or not syncing here). Reads audio sync's `revision`, so Playback → Play turns on when a download
    /// lands.
    func hasLocalAudio(_ id: UUID?) -> Bool {
        _ = sync?.audio?.revision
        guard let id, let recording = libraryRecording(id) else { return false }
        return store.hasLocalAudio(recording)
    }

    /// Space and Playback → Play/Pause: plays or pauses this recording's own audio, never a file another transcript
    /// left loaded. False (nothing happens) when the recording has no audio on this Mac.
    @discardableResult
    func togglePlayback(of id: UUID) -> Bool {
        guard let recording = libraryRecording(id), store.hasLocalAudio(recording) else { return false }
        let url = paths.audioURL(fileName: recording.audioFileName)
        if player.loadedURL != url {
            guard (try? player.load(url: url)) != nil else { return false }
        }
        player.toggle()
        return true
    }
}
