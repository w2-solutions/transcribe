import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Now card at the top of Recordings (redesign of 2026-12-16; board A2-Now-states; `home-timeline.md` "The Now
/// card" and "As built (tranche 2.2)"): what is going on now (a minimised recording, always-on listening or Keep going,
/// setup, an import) and at most one notice. `NowCard.resolve(_:)` decides what it shows; nothing shows when the card
/// is empty.
///
/// `NowCardView()` reads the running app (`NowCard.Input.current(_:app:)`) and wires every control to what the old
/// screens called; `NowCardView(card:)` draws a fixed card with no actions (previews, the skeleton's callers).
struct NowCardView: View {
    private let fixed: NowCard?

    /// The live card: reads the environment, presents the always-on panel, opens what its lines point to.
    init() { fixed = nil }

    /// A fixed card with no actions.
    init(card: NowCard) { fixed = card }

    var body: some View {
        if let fixed {
            NowCardContent(card: fixed)
        } else {
            LiveNowCard()
        }
    }
}

/// Which parts of the card show now ("main", "main+notice", "notice", "" when none), for a host that must lay the
/// card out again when it comes or goes. Home's List keeps the card in one row that is always there (G3's crash fix),
/// and a List row did not grow when the card appeared inside it (G3b: a minimised recording, a sync notice): home
/// gives that row a new identity whenever this changes. Only the parts, never the state: listening turning into Keep
/// going inside the always-on panel must not rebuild the card and close its panel. Draws nothing, and reports only a
/// change, so the recording's ticking time never reaches the host.
struct NowCardKindProbe: View {
    @Binding var kind: String
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.homeIsImporting) private var isImporting
    @Query private var anyRecording: [Recording]

    init(kind: Binding<String>) {
        _kind = kind
        var descriptor = FetchDescriptor<Recording>()
        descriptor.fetchLimit = 1
        _anyRecording = Query(descriptor)
    }

    var body: some View {
        let now = current
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: now, initial: true) { _, new in if kind != new { kind = new } }
    }

    private var current: String {
        // The Mac's own notices (update, Mac audio, shortcuts) are left out: only the iPhone's home is a List.
        let app = NowCard.Input.AppState(libraryIsEmpty: anyRecording.isEmpty,
                                         recordingScreenShown: router.isRecordingPresented, isImporting: isImporting)
        let card = NowCard.resolve(.current(env, app: app))
        return [card.main.map { _ in "main" }, card.notice.map { _ in "notice" }].compactMap { $0 }.joined(separator: "+")
    }
}

/// `NowCardView()`: the card for the app as it is now. Holds no rules: what shows comes from `NowCard.resolve`, what a
/// control does is the call the old Library, sidebar or panel made.
private struct LiveNowCard: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.homeIsImporting) private var isImporting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(AppUpdater.self) private var updater
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacShortcuts.self) private var shortcuts
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(MacSelection.self) private var selection
    @Environment(\.openSettings) private var openSettings
    #endif

    /// One recording at most: only whether the library is empty matters (setup shows on the card only with recordings).
    @Query private var anyRecording: [Recording]
    /// The sync question's sheet (another Apple Account, many items missing), as the old Library opened it.
    @State private var syncQuestion: SyncQuestion?
    /// The setup sheet, opened by a tap on the setting-up card, as the old Library's setup capsule opened it.
    @State private var isShowingSetup = false
    private let presenter = NowCardPresenter.shared

    init() {
        var descriptor = FetchDescriptor<Recording>()
        descriptor.fetchLimit = 1
        _anyRecording = Query(descriptor)
    }

    var body: some View {
        let card = resolve()
        Group {
            if !card.isEmpty {
                // One child for every state, so the sheet or popover below stays put while the card changes (listening
                // to Keep going, a recording minimised over it). The model manager never ticks: while setup shows its
                // percent the card redraws on a timer of its own; otherwise the timer is idle (an hour).
                TimelineView(.periodic(from: .now, by: refreshInterval(card))) { _ in
                    NowCardContent(card: resolve(), actions: actions)
                }
            }
        }
        .sheet(item: $syncQuestion) { SyncQuestionSheet(question: $0) }
        .sheet(isPresented: $isShowingSetup) { NowCardSetupSheet() }
        .modifier(AlwaysOnPanelPresentation(router: router))
        .task(id: env.settings.alwaysOn) {
            // The buffer's minutes come from the disk; the panel refreshes them on its own timer, the card once.
            if env.settings.alwaysOn { env.alwaysOn.refreshBuffer() }
        }
    }

    private func refreshInterval(_ card: NowCard) -> TimeInterval {
        guard case .settingUp? = card.main else { return 3600 }
        return reduceMotion || env.config.uiTesting ? 1 : 0.5
    }

    private func resolve() -> NowCard {
        NowCard.resolve(.current(env, app: appState))
    }

    private var appState: NowCard.Input.AppState {
        #if os(macOS)
        NowCard.Input.AppState(libraryIsEmpty: anyRecording.isEmpty, recordingScreenShown: router.isRecordingPresented,
                               isImporting: isImporting, macAudioAvailable: env.macAudioAvailable,
                               updateVersion: updater.pendingVersion,
                               shortcutsNeedPermission: shortcuts.showsPermissionNote)
        #else
        NowCard.Input.AppState(libraryIsEmpty: anyRecording.isEmpty, recordingScreenShown: router.isRecordingPresented,
                               isImporting: isImporting)
        #endif
    }

    private var actions: NowCardActions {
        var actions = NowCardActions()
        actions.open = { target in open(target) }
        actions.perform = { action in perform(action) }
        actions.save = { choice in
            Task { await env.alwaysOn.save(choice) }
        }
        actions.dismissAudioIntro = { turnOff in env.sync?.audio?.dismissIntro(turnOff: turnOff) }
        if let audio = env.sync?.audio {
            let summary = audio.summary
            actions.audioIntroDetail = SyncCopy.audioIntroBody(uploads: summary.uploadsLeft,
                                                               bytes: summary.uploadBytesLeft, platform: .current)
        }
        #if os(macOS)
        // The update line waits while Sparkle cannot act (as the sidebar's chip did).
        actions.noticeEnabled = !(updater.isStarted && !updater.canCheckForUpdates)
        #endif
        return actions
    }

    private func perform(_ action: NowCardAction) {
        switch action {
        case .options:
            presenter.openAlwaysOnPanel()
        case .stopAndSave:
            Task { await env.alwaysOn.setKeepGoing(false) }
        case .tryAgain:
            Task { await env.models.retry() }
        }
    }

    private func open(_ target: NowCardTarget) {
        switch target {
        case .recording:
            #if os(macOS)
            // Where the recording already shows, the detail pane or its window, never both.
            starter.showRunningRecording()
            #else
            router.presentRecording()
            #endif
        case .alwaysOnPanel:
            presenter.openAlwaysOnPanel()
        case .syncDecision:
            if let status = env.sync?.status, let question = SyncQuestion(status) {
                syncQuestion = question
            } else {
                openICloudSettings()
            }
        case .iCloudSettings:
            openICloudSettings()
        case .updateWindow:
            #if os(macOS)
            updater.checkForUpdates()
            #endif
        case .macAudioExplainer:
            #if os(macOS)
            starter.explainWithoutRecording()
            #endif
        case .shortcutSettings:
            #if os(macOS)
            shortcuts.showShortcutSettings()
            #endif
        case .setupStatus:
            isShowingSetup = true
        }
    }

    private func openICloudSettings() {
        #if os(macOS)
        navigator.tab = .icloud
        openSettings()
        #else
        router.path.append(.settingsPage(.icloud))
        #endif
    }
}

/// The always-on panel, opened by the card's options button, a tap on Keep going's or the grey card's heading, or
/// home's ⋯ menu (`NowCardPresenter.openAlwaysOnPanel()`).
///
/// - iPhone: a sheet bound to `NowCardPresenter.alwaysOnPanelOpen`, presented by home outside its List (`HomeSheets`),
///   so a new identity for the card's row never closes it; Open in its toast shows the saved transcript.
/// - Mac: a popover from the card, bound to `MacSelection.alwaysOnPanelOpen` (the flag `MacRootView`'s toast host
///   already reads), as the sidebar chip opened it; the presenter's flag is only the request.
///
/// Either flag is cleared when the card goes or always-on turns off: a popover or sheet whose anchor leaves the view tree
/// may never write its binding back, and a stale flag would open the panel by itself the next time the card shows.
/// Attached to the card's one child, so it is only in the tree while the card shows (always, while always-on is on).
private struct AlwaysOnPanelPresentation: ViewModifier {
    let router: Router
    private let presenter = NowCardPresenter.shared
    @Environment(AppEnvironment.self) private var env
    #if os(macOS)
    @Environment(MacSelection.self) private var selection
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        @Bindable var selection = selection
        content
            .popover(isPresented: $selection.alwaysOnPanelOpen, arrowEdge: .trailing) {
                MacAlwaysOnPopover(onOpen: { id in selection.showLibraryRecording(id) })
            }
            .onChange(of: presenter.alwaysOnPanelOpen, initial: true) { _, wanted in
                guard wanted else { return }
                presenter.alwaysOnPanelOpen = false
                selection.alwaysOnPanelOpen = true
            }
            .onChange(of: env.settings.alwaysOn) { _, on in
                if !on { selection.alwaysOnPanelOpen = false }
            }
            .onDisappear {
                selection.alwaysOnPanelOpen = false
                presenter.alwaysOnPanelOpen = false
            }
        #else
        // The iPhone's sheet is presented by home itself (`HomeSheets`), outside the List: the card lives in a List row
        // whose identity changes when the empty state comes or goes (a save from the panel adds the first row; Delete
        // in its toast takes it away), and a sheet on the card closed with it, and so did this `onDisappear` (G4 reruns:
        // the panel's Close and Keep going were gone after a save).
        content
        #endif
    }
}

#if os(macOS)
/// The always-on panel in the Mac popover, holding the keyboard focus so that Esc closes it. With nothing in the popover
/// taking the focus (every control disabled while another copy owns the buffer, and the custom-minutes field never
/// focused by itself), the popover never became key, so Esc went to the main window and the panel stayed (T5). The
/// iPhone's sheet is untouched: `AlwaysOnPanel` itself is unchanged.
private struct MacAlwaysOnPopover: View {
    let onOpen: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        AlwaysOnPanel(onOpen: onOpen)
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onExitCommand { dismiss() }
            .task { focused = true }
    }
}
#endif

/// The setup sheet (`NowCardTarget.setupStatus`): the full setup card (`ModelsCard`, bare, with the once-only and
/// keep-open notes and how many recordings wait), titled "Speech models", with Done. It closes itself 1 s after setup
/// reaches Ready, as the old Library's did (moved here at the swap, 2026-12-16).
private struct NowCardSetupSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Query private var recordings: [Recording]

    var body: some View {
        NavigationStack {
            ScrollView {
                ModelsCard(waitingCount: ModelsCard.waitingCount(recordings), framed: false)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 20)
            }
            .navigationTitle("Speech models")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .sheetSizing(minWidth: 440, minHeight: 340)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.NowCard.setupSheet)
        .task(id: env.models.isReady) {
            guard env.models.isReady else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }
}
