import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import UniformTypeIdentifiers

/// The Mac main window: the redesign's home (`MacHomeView`: Recordings with the transcript pane, or People), the only
/// content since the swap (2026-12-16, tranche 3.1, which removed the sidebar, the lists and the detail column), with
/// the window's sheets, alerts, importer, exporter and toasts.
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

    /// The title and subtitle the transcript pane asks for (`macWindowTitle`); nil shows "Transcribe".
    @State private var windowTitle: MacWindowTitle?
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

    var body: some View {
        @Bindable var router = router
        @Bindable var starter = starter
        @Bindable var selection = selection
        MacHomeView()
        // The window's title is the transcript's (redesign §3.1): its title and its date and length, or "Transcribe"
        // with nothing selected. The transcript hands it up as a preference.
        .navigationTitle(windowTitle?.title ?? "Transcribe")
        .navigationSubtitle(windowTitle?.subtitle ?? "")
        .onPreferenceChange(MacWindowTitleKey.self) { windowTitle = $0 }
        // The window keeps that title for the Window menu, Mission Control and VoiceOver, but does not draw it: the
        // transcript draws its own title in its pane.
        .toolbar(removing: .title)
        // No container of its own here: `MacHomeView` is one (`mac.home`), and a `.contain` wrapped round another
        // `.contain` as its only child folds the two into one element with the outer id, so `mac.home` never reached
        // the accessibility tree and every Mac UI test waiting for it timed out (G3b). `AX.Mac.main` is unused.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .sheet(item: $router.sheet) { sheet in
            switch sheet {
            case .nameSpeaker(let ctx):
                NameSpeakerSheet(context: ctx).id(ctx.id).sheetSizing(minWidth: 440, minHeight: 610)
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
        // The first Mac audio recording from inside the app, or the Now card's one-time OK (redesign §3.5.4). Esc and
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
        // After an accept (an invitation or a pasted link): that sender selected on Recordings, once it exists, else
        // the user's own recordings; the main window comes forward too (a paste from the Settings window).
        .sharingPrompts(onAccepted: { accepted in
            Self.showShared(copyKey: nil, ownerKey: accepted.ownerKey, selection: selection, env: env)
            opener.showApp()
        })
        // A w2solutions.ai invite link (a universal link) opens Accept. `PushDelegate` gets it too when SwiftUI passes
        // it on; the inbox takes one tap once (contact-sharing.md "Release 2: the link, the invite page and accepting").
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { _ = ShareInviteInbox.shared.receive(link: url) }
        }
        // Always-on's toasts (saves from the menu bar while Transcribe is in front, Keep going's parts): Open selects
        // the saved recording. Quiet while the Now card's panel is open: it shows its own.
        .alwaysOnToast(isSuppressed: selection.alwaysOnPanelOpen, onOpen: { show(recording: $0) })
        .onChange(of: router.isRecordingPresented) { _, presented in
            if presented { openWindow(id: "recording") } else { dismissWindow(id: "recording") }
        }
        // The Recording window can be open but covered or minimised: bring it to the front.
        .onChange(of: router.recordingFocusRequest) { _, _ in openWindow(id: "recording") }
        .onChange(of: router.path) { _, path in absorb(path) }
        // People's "Shared With You" rows and a person page's "Show All" (`Router.showRecordings`): Recordings with
        // only that sender or person in the search.
        .onChange(of: router.searchRequest, initial: true) { _, filter in
            guard let filter else { return }
            router.searchRequest = nil
            Self.showOnly(filter, selection: selection, env: env)
        }
        .modifier(WithdrawnNoticeReset(sidebar: selection.sidebar, sharedCopy: selection.sharedCopy))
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
    /// Screenshot hooks, read only with the fake engine: `TRANSCRIBE_MAC_SIDEBAR` = `voices` (People) or `tag:<title>`
    /// (a tag's title, with or without its emoji: the home's search by that tag); `TRANSCRIBE_APPEARANCE=dark` or
    /// `light` draws every window so (the app's appearance, not the setting), whatever the Mac's own appearance. In
    /// UI-test runs only, whose settings are a fresh suite: `TRANSCRIBE_MAC_AUDIO_FALLBACK_SEEN=1` shows "Mac audio needs
    /// a one-time OK". `TRANSCRIBE_MAC_SELECT=<index>` selects that recording (newest first), so its transcript shows
    /// beside the timeline; `TRANSCRIBE_MAC_TAGS=<index>` opens the tag picker on that recording's row. (The old
    /// Library's `TRANSCRIBE_GROUP_BY_TAG`, `TRANSCRIBE_COLLAPSED_TAGS` and `TRANSCRIBE_UNNAMED_EXPANDED` went with it at
    /// the swap, 2026-12-16.)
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
            // As after a shortcut start that fell back to the microphone: the Now card's one-time OK.
            if environment["TRANSCRIBE_MAC_AUDIO_FALLBACK_SEEN"] == "1" { env.settings.macAudioFallbackSeen = true }
        }
        if let item = environment["TRANSCRIBE_MAC_SIDEBAR"] {
            if item == "voices" {
                MacHomeState.shared.show(.people)
            } else if item.hasPrefix("tag:"), let t = tag(named: String(item.dropFirst(4))) {
                MacHomeState.shared.query.add(.library(.tag(t.id)))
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

    // MARK: Routes

    /// The shared views navigate as on the iPhone (`showTranscript`, `path.append(.person(id))` …). The Mac's window
    /// has no navigation stack: a transcript or a person is a selection in the home, a space a sheet, and Settings its
    /// own window, so every push becomes one of those here and the path is cleared.
    private func absorb(_ path: [Route]) {
        guard let first = path.first else { return }
        router.path = []
        switch first {
        case .transcript(let id):
            show(recording: id)
        case .person(let id):
            // People shows the person page in its right pane (tranche 2.13).
            selection.voice = id
            MacHomeState.shared.show(.people)
        case .manageSpaces:
            if case .space(let id)? = path.last { spacesSheet = .space(id) } else { spacesSheet = .manage }
        case .space(let id):
            spacesSheet = .space(id)
        case .settingsPage(let page):
            // "Speaker settings" and the other shared links that name a page land on its pane.
            navigator.show(page)
            openSettings()
        case .sharePerson(let id):
            navigator.tab = .sharing
            navigator.sharePerson = id
            openSettings()
        case .sharedRecording(let key):
            showShared(copyKey: key)
        case .settings, .modelSettings, .language, .attributions:
            if first == .modelSettings || first == .language { navigator.tab = .recording }
            if first == .attributions { navigator.tab = .about }
            openSettings()
        }
    }

    /// One of the user's own recordings, on Recordings with its transcript in the pane.
    private func show(recording id: UUID) {
        selection.showLibraryRecording(id)
        MacHomeState.shared.show(.recordings)
        router.path = []
    }

    /// A shared copy: that copy selected (and marked seen), or with no copy the first sender (by name).
    private func showShared(copyKey: String?) {
        Self.showShared(copyKey: copyKey, ownerKey: nil, selection: selection, env: env)
    }

    /// The copies shared with this account, on Recordings at All (shared copies show only there): a copy selected in
    /// the timeline (its sender and it, marked seen), else a sender with nothing selected yet and the timeline at
    /// Whose → Shared with me (an accepted share, People's "Shared With You", the `shared` route; product pick of
    /// 2026-12-16); the user's own recordings when there is no such sender. The search is cleared, since a person, tag
    /// or When choice would hide the copies.
    static func showShared(copyKey: String?, ownerKey: String?, selection: MacSelection, env: AppEnvironment) {
        let home = MacHomeState.shared
        home.show(.recordings)
        guard let shared = env.sharedWithMe else { selection.sidebar = .all; return }
        env.settings.selectedSpaceID = nil
        home.clearSearch()
        if copyKey == nil { home.query.add(.whose(.sharedWithMe)) }
        let sections = shared.sections()
        if let copyKey, let copy = shared.copy(key: copyKey) {
            selection.sidebar = .sharedFrom(copy.ownerKey)
            selection.sharedCopy = copyKey
            selection.showsLiveRecording = false
            shared.markSeen(key: copyKey)
        } else if let owner = ownerKey ?? sections.first?.ownerKey, sections.contains(where: { $0.ownerKey == owner }) {
            selection.sidebar = .sharedFrom(owner)
        } else {
            selection.sidebar = .all
        }
    }

    /// Recordings at All with only `filter` in the header's search: a sender's copies (2026-12-17, Liam: People →
    /// Shared With You → a name shows just their recordings; `search-tab.md` "Shared by one sender") or the recordings
    /// a voice is named in (a person page's "Show All"). The switcher goes to All (a space hides the copies, and a
    /// person's recordings are in every space) and the search starts over. A sender also becomes the selection's
    /// sender, as `showShared` makes it, so the pane waits for a copy to be chosen.
    static func showOnly(_ filter: SearchTabFilter, selection: MacSelection, env: AppEnvironment) {
        let home = MacHomeState.shared
        home.show(.recordings)
        env.settings.selectedSpaceID = nil
        home.clearSearch()
        home.query.add(filter)
        if case .sender(let owner) = filter, selection.sidebar.sharedOwnerKey != owner,
           env.sharedWithMe?.sections().contains(where: { $0.ownerKey == owner }) == true {
            selection.sidebar = .sharedFrom(owner)
        }
    }

    // MARK: Import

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
