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
    /// The shared copy (`SharedCopy.key`) showing in the detail column while the sidebar is a "Shared with Me" sender:
    /// Copy, Copy as Text, Export, Find and Play/Pause act on it (`sharing-ui.md` "Mac selection").
    @Entry var macSharedCopyKey: String?
    /// The shared copy, only while keyboard focus is inside the detail column (Find opens its find bar).
    @Entry var macSharedCopyFocused: String?
}

/// The Mac menu commands (redesign §3.8):
/// - Transcribe: Check for Updates… or Update Available… (after About), Shortcuts… (after Settings, at the Shortcuts
///   tab).
/// - File: New Recording ⌘N, Record From ▸, Stop Recording ⌘., Import Audio… ⌘O, Tags… ⌘T, Export Transcript… ⇧⌘E.
/// - Edit: Copy Transcript ⇧⌘C (always with speakers and times), Copy Transcript as Text ⌥⇧⌘C, Copy Last Dictation…
///   (opens `LastDictationPanel`), Find ⌘F (the transcript's find bar while it has focus, else the list's search field).
///
/// Copy, Export and Find go through `TranscriptCommands`, the path the transcript's own Copy control uses, so the text,
/// the glyph, the toast and what VoiceOver hears are the same however the user asked.
/// - View: Group by Tag ⌃⌘G, Hide Filler Words, Show Chat / Hide Chat ⌘J (while the transcript on screen offers
///   chat), Sync Now ⌘R.
/// - Playback: Play / Pause.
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
    @FocusedValue(\.macTranscriptFocused) private var transcriptHasFocus
    /// The transcript on screen offers chat: its toolbar's Chat shows (the ready layout, failed with turns included,
    /// with turns). Published by the transcript from the turns it decoded, so the menu bar decodes nothing.
    @FocusedValue(\.transcriptOffersChat) private var transcriptOffersChat
    @FocusedValue(\.macSharedCopyKey) private var focusedSharedCopy
    @FocusedValue(\.macSharedCopyFocused) private var sharedCopyHasFocus

    /// The recording a command acts on: the transcript on screen, else the list's selection (none while the sidebar
    /// shows Voices or a "Shared with Me" sender, whose list holds no recording of the user's).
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
        // Settings at its Shortcuts tab: the global shortcuts are otherwise easy to miss.
        CommandGroup(after: .appSettings) {
            Button(ShortcutCopy.menuItem) {
                shortcuts.navigator.tab = .shortcuts
                openSettings()
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Recording") { shortcuts.starter.start(origin: .menuCommand) }
                .keyboardShortcut("n")
            if env.macAudioAvailable {
                // File → Record From: picks this Mac's source (the setting) and records with it. ⌘N uses the current one.
                Menu(RecordingSourceCopy.recordFromTitle) {
                    ForEach(RecordSourceOrder.all, id: \.self) { source in
                        Toggle(RecordingSourceCopy.title(source), isOn: Binding(
                            get: { env.settings.recordingSource == source },
                            set: { if $0 { shortcuts.starter.record(from: source, origin: .menuCommand) } }))
                    }
                }
                .disabled(env.recorder.isActive)
            }
            Button("Stop Recording") { Task { await shortcuts.starter.stop() } }
                .keyboardShortcut(".")
                .disabled(!env.recorder.isActive)
            Divider()
            Button("Import Audio…") {
                openWindow(id: "main")
                selection.importRequested = true
            }
            .keyboardShortcut("o")
            Divider()
            Button("Tags…") { showTags() }
                .keyboardShortcut("t")
                .disabled(taggable == nil)
            Button("Export Transcript…") { export() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(readyRecording == nil && sharedCopy == nil)
        }
        CommandGroup(after: .pasteboard) {
            Button("Copy Transcript") { copy(textOnly: false) }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(readyRecording == nil && sharedCopy == nil)
            Button("Copy Transcript as Text") { copy(textOnly: true) }
                .keyboardShortcut("c", modifiers: [.command, .option, .shift])
                .disabled(readyRecording == nil && sharedCopy == nil)
            // The last dictation's text, kept in memory for 10 minutes: a paste into an app that ignored ⌘V, or a
            // clipboard replaced since, can be recovered, and a misheard word fixed first (LastDictationPanel).
            Button(ShortcutCopy.copyLastDictation) { openWindow(id: LastDictationPanel.windowID) }
                .disabled(shortcuts.dictation.lastText == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Find") { find() }
                .keyboardShortcut("f")
        }
        CommandGroup(before: .toolbar) {
            // The redesign's home has its own Group By (⌃⌘1–4, `MacHomeCommands`).
            if !env.usesNewHome {
                Toggle("Group by Tag", isOn: Binding(get: { env.settings.libraryGroupByTag },
                                                     set: { env.settings.libraryGroupByTag = $0 }))
                    .keyboardShortcut("g", modifiers: [.command, .control])
            }
            Toggle("Hide Filler Words", isOn: Binding(get: { env.settings.removeFillers },
                                                      set: { env.settings.removeFillers = $0 }))
            Button(selection.chatOpen ? SummaryCopy.hideChat : SummaryCopy.showChat) { selection.chatOpen.toggle() }
                .keyboardShortcut("j")
                .disabled(transcriptOffersChat != true)
                .accessibilityIdentifier(AX.Mac.menuChat)
            Divider()
        }
        CommandGroup(after: .toolbar) {
            Button("Sync Now") { Task { await env.sync?.refreshNow() } }
                .keyboardShortcut("r")
                .disabled(env.sync == nil || !env.settings.syncEnabled)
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

    // MARK: Recording commands

    /// A recording that can be tagged now: any stage but capturing.
    private var taggable: Recording? {
        guard let id = recordingID, let r = env.libraryRecording(id), r.stage != .capturing else { return nil }
        return r
    }

    /// The shared copy on screen, when it has a transcript to copy or export (the sidebar is its sender).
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

    /// Find: the transcript's find bar while the transcript has focus, else the list's search field. A sender's list
    /// has no search field ("no search in v1"), so there Find opens the find bar of the copy on screen, focused or
    /// only chosen in the list (final review: ⌘F did nothing after a click on a shared row).
    private func find() {
        if let id = transcriptHasFocus, TranscriptCommands.requestFind(recordingID: id) { return }
        if selection.sidebar.sharedOwnerKey != nil, let key = sharedCopyHasFocus ?? selection.sharedCopy,
           SharedTranscriptCommands.requestFind(key) { return }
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
