import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import UniformTypeIdentifiers

/// The Mac main window (§5): sidebar, a recordings or voices list, and the transcript or voice in the detail column.
struct MacRootView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacSelection.self) private var selection
    @Environment(MacWindowOpener.self) private var opener
    @Environment(MacShortcuts.self) private var shortcuts
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openSettings) private var openSettings

    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacSettingsNavigator.self) private var navigator

    @State private var columns = NavigationSplitViewVisibility.all
    /// The title and subtitle the detail column asks for (`macWindowTitle`); nil shows "Transcribe".
    @State private var windowTitle: MacWindowTitle?
    /// The transcript in the detail column has keyboard focus: Space plays and pauses. Set by clicking a turn.
    @FocusState private var transcriptFocused: Bool
    @State private var isImporterPresented = false
    @State private var importAfterMicSheet = false
    @State private var macAudioAfterMicSheet = false
    @State private var alert: MacAlert?
    /// Export Transcript… (⇧⌘E): the file the exporter writes.
    @State private var pendingExport: TranscriptExport?

    private struct MacAlert: Identifiable { let id = UUID(); let title: String; let message: String }
    /// The redesign's Spaces screens, which the Mac shows as sheets (`spaces.md` "The screens as built").
    private enum SpacesSheet: Identifiable, Equatable {
        case manage
        case space(UUID)
        var id: String {
            switch self {
            case .manage: "manage"
            case .space(let id): id.uuidString
            }
        }
    }
    @State private var spacesSheet: SpacesSheet?

    /// The window's content: the redesign's home, or the three columns. A property of its own, so `body`'s long
    /// modifier chain type-checks against one opaque type.
    @ViewBuilder private var mainContent: some View {
        @Bindable var router = router
        // The redesign of 2026-12-16 (`-newHome` or the Debug setting, Debug builds only; `redesign-skeleton.md`)
        // shows its home in the same window, under the same menus, sheets and commands.
        Group {
            if env.usesNewHome {
                MacHomeView()
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    MacSidebar()
                        .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
                } content: {
                    contentColumn
                        .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 440)
                        // The record control floats at the bottom centre of the list column (round 2, D6: the Voice Memos
                        // place, and the iPhone's), so it stays with the sidebar collapsed; while recording the live strip
                        // takes its place. A bar, not an overlay: the list's content is inset and its last row never hides
                        // behind it. The detail column owns the toolbar's items (Share, ⋯, Copy).
                        .safeAreaBar(edge: .bottom, spacing: 0) {
                            MacRecordDock(onRecord: record, onPick: pick, onImport: { isImporterPresented = true })
                        }
                        // The list column's toolbar is empty now, but it must still claim its width: without an item of its
                        // own, the detail column's leading items (the transcript's title) slide over the list column.
                        .toolbar { ToolbarSpacer(.flexible, placement: .primaryAction) }
                } detail: {
                    NavigationStack(path: $router.path) {
                        detailRoot
                            .navigationDestination(for: Route.self) { route in destination(route) }
                    }
                }
            }
        }
    }

    var body: some View {
        @Bindable var router = router
        @Bindable var starter = starter
        @Bindable var selection = selection
        mainContent
        // The window's title is the detail's (redesign §3.1): the transcript's title and its date and length, or
        // "Transcribe" with nothing selected. A title set inside the detail column never reaches the window, so the
        // transcript hands it up as a preference and the split view sets it.
        .navigationTitle(windowTitle?.title ?? "Transcribe")
        .navigationSubtitle(windowTitle?.subtitle ?? "")
        .onPreferenceChange(MacWindowTitleKey.self) { windowTitle = $0 }
        // The window keeps that title for the Window menu, Mission Control and VoiceOver, but does not draw it: the
        // toolbar put it over the list column, squeezed beside the record control. The transcript draws its own title
        // over the detail column (`MacTranscriptTitle`).
        .toolbar(removing: .title)
        // `.contain` gives the split view its own element, so the identifier reaches the accessibility tree.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Mac.main)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .sheet(item: $router.sheet) { sheet in
            switch sheet {
            case .nameSpeaker(let ctx):
                NameSpeakerSheet(context: ctx).id(ctx.id).sheetSizing(minWidth: 440, minHeight: 560)
            }
        }
        // Outside the sheet, so the Undo toast outlives the Name sheet's close (`people.md`, tranche 2.5).
        .discardUndoHost(bottomInset: 16)
        .sheet(item: $spacesSheet) { sheet in
            switch sheet {
            case .manage: ManageSpacesSheet()
            case .space(let id): SpaceDetailSheet(spaceID: id)
            }
        }
        // A start from inside the app met a denied microphone (MacRecordingStarter).
        .sheet(item: $starter.micDenied, onDismiss: {
            if importAfterMicSheet { importAfterMicSheet = false; isImporterPresented = true }
            if macAudioAfterMicSheet {
                macAudioAfterMicSheet = false
                starter.recordMacAudioOnlyAfterDenial()
            }
        }) { request in
            MicDeniedSheet(onImportInstead: { importAfterMicSheet = true },
                           onMacAudioOnly: request.duringBoth ? { macAudioAfterMicSheet = true } : nil)
                .sheetSizing(minWidth: 480, minHeight: 360)
        }
        // The first Mac audio recording from inside the app, or the sidebar's one-time OK (redesign §3.5.4). Esc and
        // a dismissal by any other means are Cancel.
        .sheet(item: Binding(get: { starter.explainer }, set: { if $0 == nil { starter.explainerCancel() } })) { _ in
            MacAudioExplainerSheet(onContinue: { starter.explainerContinue() },
                                   onMicrophoneOnly: { starter.explainerMicrophoneOnly() },
                                   onCancel: { starter.explainerCancel() })
        }
        .alert("Can't record", isPresented: Binding(get: { starter.failure != nil }, set: { if !$0 { starter.failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(starter.failure ?? "")
        }
        // "Always-On Listening…" from the record control's menu or the menu bar item, the first time.
        .sheet(isPresented: $selection.alwaysOnConsentRequested) { AlwaysOnConsentSheet() }
        .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.audio, .movie],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await runImport(urls) }
            case .failure(let error): alert = MacAlert(title: "Couldn't import", message: LibraryErrors.message(for: error))
            }
        }
        .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }),
               presenting: alert) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
        .alert(env.recorder.systemStop.map { RecordingStatus.systemStopTitle($0.reason) } ?? "Recording stopped",
               isPresented: Binding(get: { env.recorder.systemStop != nil && !router.isRecordingPresented },
                                    set: { if !$0 { env.recorder.acknowledgeSystemStop() } }),
               presenting: env.recorder.systemStop) { stop in
            Button("Show") {
                env.recorder.acknowledgeSystemStop()
                if let id = stop.recordingID { show(recording: id) }
            }
            Button("OK", role: .cancel) { env.recorder.acknowledgeSystemStop() }
        } message: { stop in
            Text(RecordingStatus.systemStopMessage(stop.reason))
        }
        .fileExporter(isPresented: Binding(get: { pendingExport != nil }, set: { if !$0 { pendingExport = nil } }),
                      item: pendingExport, contentTypes: [.plainText],
                      defaultFilename: pendingExport?.fileName) { result in
            pendingExport = nil
            if case .failure(let error) = result {
                alert = MacAlert(title: "Couldn't export", message: LibraryErrors.message(for: error))
            }
        }
        .onChange(of: selection.exportRequest, initial: true) { _, id in
            guard let id else { return }
            selection.exportRequest = nil
            guard let r = env.libraryRecording(id) else { return }
            pendingExport = TranscriptCommands.export(r, hideFillers: env.settings.removeFillers)
        }
        // Copies no open transcript shows (a row's Copy Transcript for a recording other than the selected one).
        .copyFeedbackToast()
        // "Open Ollama when Transcribe needs it?", once per app, while Transcribe is in front and not recording (D23).
        .modifier(ServerAppQuestion())
        .onAppear { opener.fill(open: openWindow, dismiss: dismissWindow, settings: openSettings) }
        // While this window is closed the Settings window asks about held removals (`HeldRemovalsPrompt`).
        .onAppear { SharingNavigation.shared.mainWindowShown = true }
        .onDisappear { SharingNavigation.shared.mainWindowShown = false }
        #if DEBUG
        .background { dictationProbes }
        #endif
        .modifier(AutoCopyObserver())
        .modifier(GoneModelObserver())
        .syncPrompts()
        // After an accept (an invitation or a pasted link): that sender in the sidebar, once its row exists, else
        // All Recordings; the main window comes forward too (a paste from the Settings window).
        .sharingPrompts(onAccepted: { accepted in
            Self.showShared(copyKey: nil, ownerKey: accepted.ownerKey, selection: selection, env: env)
            opener.showApp()
        })
        // Always-on's toasts (saves from the menu bar while Transcribe is in front, Keep going's parts): Open selects
        // the saved recording. Quiet while the sidebar chip's panel is open: it shows its own.
        .alwaysOnToast(isSuppressed: selection.alwaysOnPanelOpen, onOpen: { show(recording: $0) })
        .onChange(of: router.isRecordingPresented) { _, presented in
            if presented { openWindow(id: "recording") } else { dismissWindow(id: "recording") }
        }
        // The Recording window can be open but covered or minimised: bring it to the front.
        .onChange(of: router.recordingFocusRequest) { _, _ in openWindow(id: "recording") }
        .onChange(of: router.path) { _, path in absorb(path) }
        .onChange(of: selection.sidebar) { _, _ in router.path = [] }
        .modifier(WithdrawnNoticeReset(sidebar: selection.sidebar, sharedCopy: selection.sharedCopy))
        .onChange(of: selection.recording) { _, _ in router.path = [] }
        .onChange(of: selection.voice) { _, _ in router.path = [] }
        // `initial`: ⌘O and ⌘N also reopen this window, which then sees the request as it appears.
        .onChange(of: selection.importRequested, initial: true) { _, requested in
            guard requested else { return }
            selection.importRequested = false
            isImporterPresented = true
        }
        .task {
            await env.onLaunch()
            #if DEBUG
            applyScreenshotHooks()
            #endif
            if let route = env.config.route {
                MacLaunchRouting.apply(await LaunchRouting.resolve(route, env: env), raw: route, selection: selection,
                                       starter: starter, navigator: navigator, router: router, env: env,
                                       openSettings: { openSettings() })
            }
        }
    }

    #if DEBUG
    /// Simulated shortcuts only, as hidden elements' values: the text the last dictation delivered, so UI tests never
    /// read a pasteboard, and the HUD title of its outcome, which stays after the notice hides (a 1 s "Cancelled" is
    /// gone before XCUITest has finished clicking the menu item that caused it).
    @ViewBuilder private var dictationProbes: some View {
        if let output = shortcuts.simulatedOutput {
            let outcome = shortcuts.dictation.lastOutcome.map {
                DictationHUD.message(for: $0, bindings: shortcuts.settings.bindings).title
            }
            ZStack {
                probe(AX.Dictation.lastDelivered, value: output.lastDelivered)
                probe(AX.Dictation.lastOutcome, value: outcome ?? "")
            }
        }
    }

    private func probe(_ id: String, value: String) -> some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            // Without a role SwiftUI publishes no value (AXUnknown, value nil), so a test only ever read "".
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier(id)
            .accessibilityValue(value)
    }
    #endif

    #if DEBUG
    /// Screenshot hooks, read only with the fake engine: `TRANSCRIBE_MAC_SIDEBAR` = `voices` or `tag:<title>` (a tag's
    /// title, with or without its emoji) selects a sidebar item; `TRANSCRIBE_APPEARANCE=dark` or `light` draws every
    /// window so (the app's appearance, not the setting), whatever the Mac's own appearance. Some change settings, so
    /// only in UI-test runs, whose settings are a fresh suite: `TRANSCRIBE_GROUP_BY_TAG=1` turns on Group by tag,
    /// `TRANSCRIBE_COLLAPSED_TAGS=<title>,…` collapses those tag sections (`untagged` is "No tag"),
    /// `TRANSCRIBE_UNNAMED_EXPANDED=1` opens "Unnamed voices", `TRANSCRIBE_MAC_AUDIO_FALLBACK_SEEN=1` shows "Mac audio
    /// needs a one-time OK". `TRANSCRIBE_MAC_SELECT=<index>` selects that recording (newest first), so its transcript
    /// shows beside the list; `TRANSCRIBE_MAC_TAGS=<index>` opens the tag picker on that recording's row.
    private func applyScreenshotHooks() {
        guard env.config.useFakeEngine || env.config.uiTesting else { return }
        DebugWindowSnapshot.scheduleIfAsked()
        let environment = ProcessInfo.processInfo.environment
        switch environment["TRANSCRIBE_APPEARANCE"] {
        case "dark": NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApplication.shared.appearance = NSAppearance(named: .aqua)
        default: break
        }
        let tags = (try? env.container.mainContext.fetch(FetchDescriptor<Tag>())) ?? []
        func tag(named name: String) -> Tag? { tags.first { Folder.sameTag($0.name, name) } }
        if env.config.uiTesting {
            if environment["TRANSCRIBE_GROUP_BY_TAG"] == "1" { env.settings.libraryGroupByTag = true }
            if let list = environment["TRANSCRIBE_COLLAPSED_TAGS"] {
                for name in list.split(separator: ",").map(String.init) {
                    if name == "untagged" { env.collapsedTagSections.setCollapsed(nil, true) }
                    else if let t = tag(named: name) { env.collapsedTagSections.setCollapsed(t.id, true) }
                }
            }
            if environment["TRANSCRIBE_UNNAMED_EXPANDED"] == "1" { env.settings.unnamedVoicesExpanded = true }
            // As after a shortcut start that fell back to the microphone: the sidebar's one-time OK.
            if environment["TRANSCRIBE_MAC_AUDIO_FALLBACK_SEEN"] == "1" { env.settings.macAudioFallbackSeen = true }
        }
        if let item = environment["TRANSCRIBE_MAC_SIDEBAR"] {
            if item == "voices" {
                selection.sidebar = .voices
            } else if item.hasPrefix("tag:"), let t = tag(named: String(item.dropFirst(4))) {
                selection.sidebar = .tag(t.id)
            }
        }
        func recording(at raw: String?) -> UUID? {
            guard let raw, let index = Int(raw) else { return nil }
            var d = FetchDescriptor<Recording>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            d.fetchLimit = index + 1
            let recordings = (try? env.container.mainContext.fetch(d)) ?? []
            return recordings.indices.contains(index) ? recordings[index].id : nil
        }
        if let id = recording(at: environment["TRANSCRIBE_MAC_SELECT"]) { selection.recording = id }
        // The tag picker on that recording's row, as its row menu's Tags… opens it.
        if let id = recording(at: environment["TRANSCRIBE_MAC_TAGS"]) { selection.tagPickerRequest = id }
    }
    #endif

    // MARK: Columns

    @ViewBuilder private var contentColumn: some View {
        if selection.sidebar == .voices {
            MacVoiceList()
        } else if let ownerKey = selection.sidebar.sharedOwnerKey {
            MacSharedList(ownerKey: ownerKey)
        } else {
            MacRecordingList(onImport: { urls in Task { await runImport(urls) } })
        }
    }

    @ViewBuilder private var detailRoot: some View {
        if let owner = selection.sidebar.sharedOwnerKey {
            // A copy shared with this account, from the sender the sidebar shows: the read-only transcript (M25).
            if let key = selection.sharedCopy, env.sharedWithMe?.copy(key: key)?.ownerKey == owner {
                sharedTranscript(key)
            } else if let withdrawn = SharingNavigation.shared.withdrawnHere, withdrawn.ownerKey == owner,
                      selection.sharedCopy == nil || selection.sharedCopy == withdrawn.key {
                // `MacSharedList` deselects the gone copy in the same update that removed it, so the notice matches
                // by its own key and sender, not by the selection.
                // Withdrawn while it was on screen: said in place ("Sam stopped sharing this recording.").
                Text(withdrawn.text)
                    .font(DS.Typo.subheadline)
                    .foregroundStyle(DS.Colour.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .accessibilityIdentifier(AX.SharedTranscript.withdrawn)
                    .staticTextOnMac()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .screenBackground()
                    // The notice belongs to the copy it named: choosing anything else ends it.
                    .onDisappear { SharingNavigation.shared.withdrawnHere = nil }
            } else if env.sharedWithMe?.sections().first(where: { $0.ownerKey == owner })?.items.isEmpty == false {
                // No copy chosen yet: the same hint as the library's (final review: the column was blank).
                Text("Select a recording")
                    .font(DS.Typo.listTitle)
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .screenBackground()
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(AX.Mac.detailEmpty)
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).screenBackground()
            }
        } else if selection.sidebar == .voices, let id = selection.voice {
            VoiceDetailView(profileID: id).id(id)
        } else if selection.sidebar != .voices, let id = selection.recording {
            TranscriptView(recordingID: id).id(id)
                // Clicking a turn plays it and puts keyboard focus here (a click on plain text takes none), so Space
                // pauses and plays again without first clicking the empty part of the column.
                .environment(\.transcriptPlaybackStarted, {
                    selection.renameFromList = nil
                    transcriptFocused = true
                })
                // Return or Esc in the title field leaves no first responder: give the focus back, so Space (or, after
                // a row's Rename…, the arrow keys) works at once.
                .environment(\.transcriptTitleKeyboardEnd, {
                    if selection.renameFromList == id {
                        selection.renameFromList = nil
                        selection.listFocusRequest += 1
                    } else {
                        transcriptFocused = true
                    }
                })
                // The chat inspector stays open across recordings; "Open Settings" under a model not set up lands on
                // the Summaries tab.
                .environment(\.transcriptChatPresented, Binding(get: { selection.chatOpen },
                                                               set: { selection.chatOpen = $0 }))
                .environment(\.transcriptOpenSummariesSettings, {
                    navigator.tab = .summaries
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
        } else {
            emptyDetail
        }
    }

    /// A shared copy's transcript in the detail column, wired as the user's own (`TranscriptView` above): a click on
    /// a turn gives it keyboard focus, Space plays and pauses its audio, the chat inspector stays open across
    /// transcripts, and the menu commands find it through `macSharedCopyKey` (`MacCommands`).
    private func sharedTranscript(_ key: String) -> some View {
        SharedTranscriptView(copyKey: key).id(key)
            .environment(\.transcriptPlaybackStarted, { transcriptFocused = true })
            .environment(\.transcriptChatPresented, Binding(get: { selection.chatOpen },
                                                           set: { selection.chatOpen = $0 }))
            .environment(\.transcriptOpenSummariesSettings, {
                navigator.tab = .summaries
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

    private var emptyDetail: some View {
        EmptyDetailText(voices: selection.sidebar == .voices)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AX.Mac.detailEmpty)
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .transcript(let id): TranscriptView(recordingID: id)
        case .voices: MacVoiceList()
        case .voice(let id): VoiceDetailView(profileID: id)
        // Settings is its own window on the Mac: `absorb` turns these pushes into it at once.
        case .settings, .settingsPage: EmptyView()
        case .modelSettings: ModelSettingsView()
        case .language: LanguagePickerView()
        case .attributions: AttributionsView()
        // The person detail lives in the Settings window's Sharing tab, and Shared with me is a sidebar section:
        // `absorb` turns these pushes into them.
        case .sharePerson, .sharedWithMe, .sharedRecording: EmptyView()
        // The redesign's pages (only the new home pushes them; `redesign-skeleton.md`).
        case .person(let id): PersonView(profileID: id)
        case .space(let id): SpaceDetailView(spaceID: id)
        case .manageSpaces: ManageSpacesView()
        }
    }

    /// The shared views navigate as on the iPhone (`showTranscript`, `path.append(.voices)` …). On the Mac a
    /// transcript, a voice or the voices list is a selection, and Settings is its own window, so those pushes
    /// become selections here instead of stacking up in the detail column.
    private func absorb(_ path: [Route]) {
        guard let first = path.first else { return }
        switch first {
        case .transcript(let id) where path.count == 1:
            show(recording: id)
        case .voices:
            selection.sidebar = .voices
            if case .voice(let id)? = path.dropFirst().first { selection.voice = id }
            router.path = []
        case .voice(let id) where path.count == 1:
            selection.sidebar = .voices
            selection.voice = id
            router.path = []
        case .person(let id) where path.count == 1 && env.usesNewHome:
            // The redesign's People: the person page shows in People's detail pane (tranche 2.13).
            selection.voice = id
            router.path = []
        case .manageSpaces:
            router.path = []
            if case .space(let id)? = path.last { spacesSheet = .space(id) } else { spacesSheet = .manage }
        case .space(let id):
            router.path = []
            spacesSheet = .space(id)
        case .settingsPage(let page):
            // "Speaker settings" and the other shared links that name a page land on its tab.
            router.path = []
            navigator.show(page)
            openSettings()
        case .sharePerson(let id):
            router.path = []
            navigator.tab = .sharing
            navigator.sharePerson = id
            openSettings()
        case .sharedWithMe:
            router.path = []
            showShared(copyKey: nil)
        case .sharedRecording(let key):
            router.path = []
            showShared(copyKey: key)
        case .settings, .modelSettings, .language, .attributions:
            router.path = []
            if first == .modelSettings || first == .language { navigator.tab = .recording }
            if first == .attributions { navigator.tab = .about }
            openSettings()
        default:
            break
        }
    }

    private func show(recording id: UUID) {
        selection.showLibraryRecording(id)
        router.path = []
    }

    /// "Shared with Me": a copy's sender with that copy selected (and marked seen), or with no copy the first sender
    /// (by name); All Recordings when there is no such sender.
    private func showShared(copyKey: String?) {
        Self.showShared(copyKey: copyKey, ownerKey: nil, selection: selection, env: env)
    }

    static func showShared(copyKey: String?, ownerKey: String?, selection: MacSelection, env: AppEnvironment) {
        guard let shared = env.sharedWithMe else { selection.sidebar = .all; return }
        let sections = shared.sections()
        if let copyKey, let copy = shared.copy(key: copyKey) {
            selection.sidebar = .sharedFrom(copy.ownerKey)
            selection.sharedCopy = copyKey
            shared.markSeen(key: copyKey)
        } else if let owner = ownerKey ?? sections.first?.ownerKey, sections.contains(where: { $0.ownerKey == owner }) {
            selection.sidebar = .sharedFrom(owner)
        } else {
            selection.sidebar = .all
        }
    }

    // MARK: Record dock

    /// The record control: records with this Mac's current source.
    private func record() { starter.start(origin: .recordControl) }

    /// Chooses a source from the record control's menu: remembered as this Mac's setting, then recorded with.
    private func pick(_ source: CaptureSources) { starter.record(from: source, origin: .recordControl) }

    private func runImport(_ urls: [URL]) async {
        var lastID: UUID?
        for url in urls {
            do {
                lastID = try await importAudio(from: url, env: env)
            } catch {
                alert = MacAlert(title: "Couldn't import", message: LibraryErrors.message(for: error))
            }
        }
        if let lastID { show(recording: lastID) }
    }
}

/// The empty detail column: "Select a recording" (or "Select a voice") only while there is one to select; with an
/// empty library (or no saved voice) it is plain ground, so the list's own "No recordings yet" is the only message.
private struct EmptyDetailText: View {
    let voices: Bool
    @Query(Self.oneRecording) private var recordings: [Recording]
    @Query(Self.oneVoice) private var profiles: [VoiceProfile]

    private static var oneRecording: FetchDescriptor<Recording> {
        var d = FetchDescriptor<Recording>()
        d.fetchLimit = 1
        return d
    }

    private static var oneVoice: FetchDescriptor<VoiceProfile> {
        var d = FetchDescriptor<VoiceProfile>()
        d.fetchLimit = 1
        return d
    }

    var body: some View {
        if voices ? !profiles.isEmpty : !recordings.isEmpty {
            Text(voices ? "Select a voice" : "Select a recording")
                .font(DS.Typo.listTitle)
                .foregroundStyle(DS.Colour.secondary)
        } else {
            Color.clear
        }
    }
}

/// Ends the Mac's in-place withdrawal notice (`SharingNavigation.withdrawnHere`) once the sidebar moves to another item
/// or another copy is chosen: it belongs to the sender and the copy it named (M25 review).
private struct WithdrawnNoticeReset: ViewModifier {
    let sidebar: SidebarItem
    let sharedCopy: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: sidebar) { _, _ in SharingNavigation.shared.withdrawnHere = nil }
            .onChange(of: sharedCopy) { _, key in
                if let key, key != SharingNavigation.shared.withdrawnHere?.key {
                    SharingNavigation.shared.withdrawnHere = nil
                }
            }
    }
}
