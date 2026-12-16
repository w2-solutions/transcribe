import AppKit
import SwiftUI
import TranscribeCloudKit
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import TranscribeMCPHost

@main struct TranscribeMacApp: App {
    @State private var env: AppEnvironment
    /// "Let Claude read transcripts": created and started here, before any window, so a background launch by the
    /// Claude helper serves straight away.
    @State private var claude: ClaudeAccess
    /// In-app updates (Sparkle): created here, started the first time the app is active with the main window, or from
    /// Settings or Check for Updates…. A background launch by the Claude helper opens the main window behind other
    /// apps but does not start it. Off in Debug, fake-engine and UI-test runs. A scheduled update never opens a window:
    /// it shows as a quiet reminder (sidebar, app menu, Settings), hidden during a recording; the updater follows the
    /// recorder itself, whichever windows are open (D23).
    @State private var updater: AppUpdater
    @State private var router: Router
    @State private var selection: MacSelection
    /// Global shortcuts and dictation (Mac only): created here, so they work with every window closed. Shortcuts are
    /// refused until `env.isLaunched`, which this init's task also starts.
    @State private var shortcuts: MacShortcuts
    /// Keeps the Mac awake while a meeting or a dictation captures audio, or a recording plays. Started once here, not
    /// from a window.
    @State private var captureActivity: CaptureActivity
    /// Tells macOS that always-on listens (idle sleep still allowed) while it holds the microphone and no recording
    /// runs. Started once here, not from a window.
    @State private var listeningActivity: ListeningActivity
    /// Sleep and wake, fast user switching, the other copy quitting and display changes, for always-on. Always-on
    /// itself arms at the end of `env.onLaunch()` below; another copy's check is `env.otherCopyRunning` (MacShortcuts).
    @State private var alwaysOnWatcher: MacAlwaysOnWatcher
    /// Notices when another app starts or ends a call and hands it to the call prompt. Started from this init's task
    /// with the shortcuts.
    @State private var callDetection: MacCallDetection
    /// Asks whether to record a call another app starts (Settings → Recording → Ask to record calls).
    @State private var callPrompt: MacCallPrompt
    @Environment(\.scenePhase) private var scenePhase
    @NSApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate

    init() {
        if LaunchConfig.current.uiTesting {
            // UI tests run without window and view animations (glass still renders).
            NSAnimationContext.current.duration = 0
            NSWindow.allowsAutomaticWindowTabbing = false
            UserDefaults.standard.set(false, forKey: "NSAutomaticWindowAnimationsEnabled")
        }
        let env = Composition.makeEnvironment()
        #if DEBUG
        // Session-only (never saved): UI tests bind port 0 (or a test port); the smoke script and the helper's fake
        // launch pass TRANSCRIBE_MCP=on with a throwaway port, and TRANSCRIBE_MCP_AUTO_ALLOW=on to allow every
        // pairing request at once. Release builds ignore all of these (D19).
        let options = ClaudeAccessOptions(ephemeralPort: env.config.uiTesting, startOn: env.config.mcpOn,
                                          autoAllow: env.config.mcpAutoAllow, fixedPort: env.config.mcpTestPort)
        #else
        let options = ClaudeAccessOptions()
        #endif
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        // What others share with this account, read where it is, for the pair the app is showing.
        var shared: SharedRecordingsSource?
        if let sharingStore = env.sharingStore, let sharedWithMe = env.sharedWithMe {
            shared = SharedRecordingsSource(container: sharingStore.context.container) { [weak sharedWithMe] in
                await sharedWithMe?.scope
            }
        }
        let claude = ClaudeAccess(container: env.container, shared: shared,
            readsNoSpace: { [settings = env.settings] in await settings.claudeReadsNoSpace }, root: env.paths.root, serverVersion: version,
            options: options,
            otherCopyRunning: {
                NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                    .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            })
        claude.onEnabledChange = { [env] on in env.claudeAccessOn = on }
        // A Claude app asked to read transcripts: bounce the Dock icon once (nothing happens while Transcribe is in
        // front), without bringing Transcribe forward. The request shows on the main window and in Settings → Claude.
        claude.onNewRequest = { _ = NSApplication.shared.requestUserAttention(.informationalRequest) }
        let availability = UpdateAvailability.resolve(isDebugBuild: Self.isDebugBuild,
            uiTesting: env.config.uiTesting, useFakeEngine: env.config.useFakeEngine,
            feedURL: Bundle.main.infoDictionary?["SUFeedURL"] as? String,
            publicKey: Bundle.main.infoDictionary?["SUPublicEDKey"] as? String)
        let router = Router()
        let selection = MacSelection()
        let shortcuts = MacShortcuts(env: env, router: router, selection: selection, navigator: MacSettingsNavigator())
        let dictation = shortcuts.dictation
        // The reminder follows the recorder only; the permission prompt and a postponed install wait for a dictation
        // too.
        let updater = AppUpdater(availability: availability, isRecording: { [env] in env.recorder.isActive },
                                 isBusy: { [env] in env.recorder.isActive || dictation.isBusy })
        #if DEBUG
        // Session-only: UI tests show the "Update available" reminder with TRANSCRIBE_UPDATE_AVAILABLE=<version>
        // (fake engine and UI tests only). Never starts Sparkle or touches the network; Release builds ignore it.
        if let version = env.config.updateAvailable { updater.showReminderForTesting(version: version) }
        #endif
        env.updatesAvailable = availability == .on
        _env = State(initialValue: env)
        _claude = State(initialValue: claude)
        _updater = State(initialValue: updater)
        _router = State(initialValue: router)
        _selection = State(initialValue: selection)
        _shortcuts = State(initialValue: shortcuts)
        let captureActivity = CaptureActivity()
        captureActivity.follow { [env] in
            KeepAwake.reason(recording: env.recorder.isActive, dictating: dictation.isBusy, playing: env.player.isPlaying,
                             alwaysOnHolds: env.alwaysOn.holdsSession)
        }
        _captureActivity = State(initialValue: captureActivity)
        let listeningActivity = ListeningActivity()
        listeningActivity.follow { [env] in env.alwaysOn.holdsSession && !env.recorder.isActive }
        _listeningActivity = State(initialValue: listeningActivity)
        let alwaysOnWatcher = MacAlwaysOnWatcher(alwaysOn: env.alwaysOn, settings: env.settings)
        alwaysOnWatcher.start()
        _alwaysOnWatcher = State(initialValue: alwaysOnWatcher)
        let callPrompt = MacCallPrompt(env: env, starter: shortcuts.starter, dictation: dictation, hud: shortcuts.hud,
                                       offScreen: env.config.fakeCall?.offScreen == true)
        _callPrompt = State(initialValue: callPrompt)
        let callDetection = MacCallDetection(config: env.config, otherCopyRunning: { [env] in env.otherCopyRunning() },
                                             onEvent: { [callPrompt] event in callPrompt.handle(event) })
        _callDetection = State(initialValue: callDetection)
        // iCloud pushes sync whichever windows are open (a background launch may open none): a private-database push
        // syncs the library, a shared-database push fetches what others share, an unknown one does both.
        PushDelegate.onPush = { [env] target in await env.pushReceived(target) }
        // An invitation from a share link brings Transcribe forward with its main window (activating alone does not
        // open a closed `Window`); the main window's `.sharingPrompts()` then asks.
        ShareInviteInbox.onReceive = { [opener = shortcuts.opener] in opener.showApp() }
        // Sync follows the app becoming and resigning active from here, not from a window: with the main window closed
        // and another window open, a window's observers are gone (M06 review).
        PlatformServices.followAppActivation(env)
        Task { @MainActor in
            // Registration follows "Sync with iCloud" and the senders from here, not from a window: either now
            // registers, and so does either coming later; nothing registers while neither holds. The app delegate
            // exists by now.
            env.followSyncSwitchForPushes { PlatformServices.registerForRemoteNotifications() }
            // After Relaunch Transcribe (the Accessibility setup): wait for the old copy to quit first, so this one
            // registers shortcuts and binds Claude's ports without meeting it.
            await AppRelauncher.waitForPreviousCopy()
            shortcuts.start()
            callPrompt.start()
            callDetection.start()
            await claude.start()
            // Launch does not wait for a window: a shortcut works with every window closed, and the seed of the smoke
            // script and the helper's fake launch must not depend on one appearing (a background launch opens the main
            // window behind other apps, and state restoration may open none). It runs once; the main window's task
            // waits for the same run.
            await env.onLaunch()
        }
    }

    var body: some Scene {
        Window("Transcribe", id: "main") {
            MacRootView()
                .frame(minWidth: 960, minHeight: 600)
                .modifier(ClaudePairingAlert())
                .modifier(SceneEnvironment(env: env, claude: claude, updater: updater, router: router, selection: selection,
                                           shortcuts: shortcuts))
                // Only once Transcribe is in front: a background launch by the Claude helper also opens this window
                // (behind other apps), and must not show Sparkle's prompt or start a scheduled check (D11). The
                // activation below starts it otherwise.
                .task { if NSApp.isActive { updater.startIfNeeded() } }
                #if DEBUG
                // `-seedCloudSchema`: complete the Development iCloud schema before a deploy (CloudSchemaSeeder).
                .task {
                    if ProcessInfo.processInfo.arguments.contains("-seedCloudSchema") { await CloudSchemaSeeder.seed() }
                }
                #endif
                // Sync follows activation from `App.init` (`PlatformServices.followAppActivation`), whichever windows
                // are open.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    updater.startIfNeeded()
                }
        }
        .defaultSize(width: 1280, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
            MacCommands(env: env, router: router, selection: selection, updater: updater, shortcuts: shortcuts)
            if env.usesNewHome { MacHomeCommands(env: env) }
            #if DEBUG
            if shortcuts.availability == .simulated { ShortcutSimulationCommands(center: shortcuts.center) }
            #endif
        }
        .onChange(of: scenePhase) { _, p in Task { await env.onPhase(Self.appPhase(p)) } }

        Window("Recording", id: "recording") {
            MacRecordingWindow()
                .modifier(SceneEnvironment(env: env, claude: claude, updater: updater, router: router, selection: selection,
                                           shortcuts: shortcuts))
                #if DEBUG
                // `-seedCloudSchema`: complete the Development iCloud schema before a deploy (CloudSchemaSeeder).
                .task {
                    if ProcessInfo.processInfo.arguments.contains("-seedCloudSchema") { await CloudSchemaSeeder.seed() }
                }
                #endif
        }
        .defaultSize(width: 420, height: 540)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        // Never reopened at launch: the window only makes sense while a recording runs.
        .restorationBehavior(.disabled)

        // Edit → Copy Last Dictation…: fix a misheard word in the last dictation, then copy it (LastDictationPanel).
        Window(DictationWordsCopy.panelTitle, id: LastDictationPanel.windowID) {
            LastDictationPanel()
                .modifier(SceneEnvironment(env: env, claude: claude, updater: updater, router: router, selection: selection,
                                           shortcuts: shortcuts))
        }
        .windowResizability(.contentSize)
        // Never reopened at launch: the last dictation is kept in memory only.
        .restorationBehavior(.disabled)
        // Opened only from the Edit menu (which is disabled without a last dictation), never from the Window menu.
        .commandsRemoved()

        // Settings (⌘, and the toolbar gear): tabs, each 600 × 560 (MacSettingsWindow).
        Settings {
            // The redesign's sidebar window under `-newHome` (tranche 2.11); the tabbed window otherwise.
            Group {
                if env.usesNewHome { MacSettingsSidebarWindow() } else { MacSettingsWindow() }
            }
                .modifier(SceneEnvironment(env: env, claude: claude, updater: updater, router: router, selection: selection,
                                           shortcuts: shortcuts))
                .task { updater.startIfNeeded() }
        }

        // The menu bar item: start or stop a recording from any app, open Transcribe or Settings, quit (MacMenuBar).
        MenuBarExtra {
            MacMenuBarMenu(env: env, shortcuts: shortcuts, selection: selection)
        } label: {
            MacMenuBarLabel(env: env, dictation: shortcuts.dictation)
        }
    }

    /// Debug builds never run the updater, whatever their Info.plist says (D10).
    private static let isDebugBuild: Bool = {
        #if DEBUG
        true
        #else
        false
        #endif
    }()

    private static func appPhase(_ p: ScenePhase) -> AppPhase {
        switch p {
        case .active: .active
        case .background: .background
        default: .inactive
        }
    }
}

/// What every scene gets: the app environment, Claude access, the updater, the router, the Mac selection, the
/// shortcuts and dictation services, the SwiftData container, tint, appearance and tag icons, and (UI tests) no
/// animations.
private struct SceneEnvironment: ViewModifier {
    let env: AppEnvironment
    let claude: ClaudeAccess
    let updater: AppUpdater
    let router: Router
    let selection: MacSelection
    let shortcuts: MacShortcuts

    func body(content: Content) -> some View {
        content
            .environment(env)
            .environment(claude)
            .environment(updater)
            .environment(router)
            .environment(selection)
            .environment(shortcuts)
            .environment(shortcuts.center)
            .environment(shortcuts.settings)
            .environment(shortcuts.permissions)
            .environment(shortcuts.dictation)
            .environment(shortcuts.opener)
            .environment(shortcuts.starter)
            .environment(shortcuts.navigator)
            .environment(\.toastDuration, env.config.toastHold.map { .seconds($0) } ?? .seconds(2))
            .modelContainer(env.container)
            .tint(DS.Colour.accent)
            .preferredColorScheme(env.settings.appearance == .light ? .light : env.settings.appearance == .dark ? .dark : nil)
            .environment(\.tagIconStyle, env.settings.tagIconStyle)
            .transaction { if env.config.uiTesting { $0.disablesAnimations = true } }
    }
}
