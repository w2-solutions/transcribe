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
            router.presentRecording()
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
/// - iPhone: a sheet bound to `NowCardPresenter.alwaysOnPanelOpen`; Open in its toast shows the saved transcript.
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
                AlwaysOnPanel(onOpen: { id in selection.showLibraryRecording(id) })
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
        @Bindable var presenter = presenter
        content
            .sheet(isPresented: $presenter.alwaysOnPanelOpen) {
                AlwaysOnPanel(onOpen: { id in router.showTranscript(id, replacingPath: true) })
            }
            .onChange(of: env.settings.alwaysOn) { _, on in
                if !on { presenter.alwaysOnPanelOpen = false }
            }
            .onDisappear { presenter.alwaysOnPanelOpen = false }
        #endif
    }
}
