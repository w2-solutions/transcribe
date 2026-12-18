import Foundation
import SwiftUI
import TranscribeCore
import TranscribeKit
import TranscribeFluid
import TranscribeAppleModel
import TranscribeClaudeAPI
#if os(macOS)
import TranscribeLocalModel
#endif
import TranscribeCloudKit
#if DEBUG
import TranscribeFakes
#endif

@MainActor enum Composition {
    static func makeEnvironment() -> AppEnvironment {
        let config = LaunchConfig.current
        let paths = AppPaths(config: config)
        let activity = Self.appActivity()
        // The prepare log is the real library's: never for UI tests or the fake engine.
        let prepareLog = config.uiTesting || config.useFakeEngine ? nil : paths.prepareLogURL
        let fetcher = Self.modelsFetcher(config: config)
        var engine: any SpeechEngine = FluidSpeechEngine(modelsRoot: Self.modelsRoot(),
                                                         fetcher: fetcher,
                                                         prepareLog: prepareLog, activity: activity,
                                                         keywordModelsDirectory: Self.keywordModelsDirectory())
        var seeder: AppEnvironment.Seeder? = nil
        var alwaysOnSeeder: AppEnvironment.AlwaysOnSeeder? = nil
        #if DEBUG
        if config.useFakeEngine {
            // The same start rule as the real engine, so leaving the app mid-setup pauses it here too.
            engine = FakeSpeechEngine(config: config, paths: paths, activity: activity)
            // `TRANSCRIBE_CONTACTS=canvas-linked`: the seeded voice Karan is linked to the fake contact Karan Mehta.
            let linksContacts = Self.fakeContactsScenario(config: config)?.linksCanvasVoices ?? false
            seeder = { seed, context, paths, clock in
                try Seeds.apply(seed, context: context, paths: paths, clock: clock)
                if linksContacts { try Seeds.linkCanvasContacts(context: context) }
            }
        }
        if config.useFakeEngine || config.uiTesting {
            // `TRANSCRIBE_ALWAYS_ON=buffer:<min>`: a synthetic buffer in the run's own root, never the real one.
            alwaysOnSeeder = { minutes, end, directory in
                _ = try AlwaysOnSeed.writeBuffer(minutes: minutes, endingAt: end, directory: directory)
            }
        }
        #endif
        let identity = PlatformServices.deviceIdentity(uiTesting: config.uiTesting)
        let background = PlatformServices.backgroundBridge(uiTesting: config.uiTesting)
        #if DEBUG
        // A fake sharing scenario (`TRANSCRIBE_SHARING`, UI tests only: `LaunchConfig.sharing`) brings its own cloud and
        // sync scenario, and a share transport on it.
        let fakeSharing = config.uiTesting ? config.sharing.map { FakeCloud.sharingScenario($0, clock: config.clock) } : nil
        let fakeSync = fakeSharing?.sync
            ?? ((config.uiTesting || config.useFakeEngine) ? FakeCloud.scenario(config.sync, clock: config.clock) : nil)
        let shareTransport: (any ShareTransport)? = fakeSharing?.shareTransport ?? Self.shareTransport(config: config, paths: paths)
        let transport: (any SyncTransport)? = fakeSync?.transport ?? Self.syncTransport(config: config)
        let audio = fakeSync.map { Self.fakeAudioSync($0, config: config) } ?? Self.audioSync(config: config)
        #else
        let transport = Self.syncTransport(config: config)
        let audio = Self.audioSync(config: config)
        let shareTransport = Self.shareTransport(config: config, paths: paths)
        #endif
        let localPlan = Self.localSourcePlan(config: config)
        let env = try! AppEnvironment(config: config, engine: engine, background: background, deviceIdentity: identity, seeder: seeder,
                                      syncTransport: transport, audio: audio,
                                      syncAudioDefault: Self.syncAudioDefault(config: config), activity: activity,
                                      activityPhase: PlatformServices.activityPhase,
                                      alwaysOnInThisBuild: Self.alwaysOnInThisBuild(config: config),
                                      alwaysOnSeeder: alwaysOnSeeder,
                                      appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
                                      // The Mac's 60 s check runs whenever Transcribe runs (`syncPollsWhileRunning`).
                                      platform: PlatformServices.platform,
                                      languageProvider: Self.languageProvider(config: config),
                                      // Model servers on this Mac and their apps (`LocalSourcePlan`): a fake-engine or
                                      // UI-test run never gets the real detector or the real app opener.
                                      localModelSource: Self.fakeLocalModelSource(localPlan),
                                      localModelSourceFactory: Self.localModelSourceFactory(localPlan),
                                      // Claude with the user's own API key (`claude-summaries.md`): the real one only
                                      // outside fake-engine and UI-test runs, which never reach Anthropic.
                                      hostedModelSource: Self.hostedModelSource(config: config),
                                      serverAppOpener: Self.serverAppOpener(localPlan, config: config),
                                      deviceName: Self.deviceName(config: config),
                                      autoSummariesDefault: Self.autoSummariesDefault(config: config),
                                      shareTransport: shareTransport,
                                      contactsAccess: Self.contactsAccess(config: config))
        // The iPhone's always-on notices (none on the Mac or in UI tests).
        env.alwaysOn.notifier = PlatformServices.alwaysOnNotifier(uiTesting: config.uiTesting)
        // VoiceOver hears "Transcribe is ready." once, when a shown setup card turns to ready.
        env.models.announce = { AccessibilityNotification.Announcement($0).post() }
        // VoiceOver hears every always-on toast ("Saved the last 5 min") as it is shown.
        env.alwaysOn.announce = { AccessibilityNotification.Announcement($0).post() }
        #if DEBUG
        // UI tests only (§8.6): the scenario's sync bookkeeping goes into the in-memory store, and `fake:*` scenarios
        // other than `fresh` start with the switch on, in this run's own defaults suite. Seeding never touches sync
        // rows, so this can run before `onLaunch` seeds. Plain fake-engine runs keep the switch and store as they are.
        if config.uiTesting, let fakeSync {
            do { try fakeSync.prepare(env.container.mainContext, now: config.clock.now) } catch {
                assertionFailure("Preparing the fake sync scenario failed: \(error)")
            }
            if fakeSync.startsOn { env.settings.syncEnabled = true }
            // Sync audio starts on (fresh defaults) unless the test says otherwise, and the one-time "Audio now syncs
            // with iCloud" notice shows only in the tests that ask for it.
            if config.syncAudioOff { env.settings.syncAudio = false }
            env.settings.syncAudioIntroShown = !config.syncAudioIntro
        }
        // The fake sharing scenario: the recipient's sender rows (in memory), the fake invitation sheet's desk, a
        // waiting invitation (`TRANSCRIBE_SHARE_INVITE`), and `TRANSCRIBE_SHARING_WITHDRAW` (the sender stops sharing after that many seconds).
        if config.uiTesting, let fakeSharing {
            if let store = env.sharingStore {
                do { try fakeSharing.prepare(sharingStore: store) } catch {
                    assertionFailure("Preparing the fake sharing scenario failed: \(error)")
                }
            }
            FakeInvitePresenter.shared.desk = fakeSharing.desk
            // `TRANSCRIBE_SHARE_INVITE`: an invitation waiting at launch, as the scene or app delegate would leave
            // one (the accept sheet shows once launch has finished).
            if let invite = config.shareInvite { ShareInviteInbox.shared.receive(FakeCloud.fakeInvitation(invite)) }
            // `TRANSCRIBE_INVITE_LINK`: a w2solutions.ai invite link opened at launch, through the same path as a
            // universal link (`InviteLink`, then the root reads it once launch has finished).
            if let link = config.inviteLink { ShareInviteInbox.shared.receive(link: FakeCloud.fakeInviteLink(link)) }
            // `TRANSCRIBE_SHARING_FETCH_FAILS`: the first shared-database fetch (an accept's) fails as offline.
            if config.sharingFetchFails {
                let cloud = fakeSharing.desk.cloud
                Task { await cloud.failNextShare(.fetchSharedDatabase, with: .networkUnavailable) }
            }
            // `TRANSCRIBE_SHARING_WITHDRAW_WHEN` (`open`, `playing`, `chat`: a second after that state; `listed`: 20 s
            // after home's rows show a sender with copies), instead of a fixed time after launch, so a test never
            // races its own steps; `TRANSCRIBE_SHARING_WITHDRAW_ONE`: only Sam's D; `TRANSCRIBE_SHARING_LOWER_ONE`:
            // Sam lowers A to the summary level instead.
            if config.sharingWithdraw != nil || config.sharingWithdrawWhen != nil {
                let seconds = config.sharingWithdraw, when = config.sharingWithdrawWhen, one = config.sharingWithdrawOne
                let lower = config.sharingLowerOne, clock = config.clock
                Task { [weak env] in
                    if let seconds { try? await Task.sleep(for: .seconds(seconds)) }
                    if let when {
                        for _ in 0..<2400 {
                            guard let env else { return }
                            let reached = switch when {
                            case .open: SharedTranscriptCommands.anyShown
                            case .playing: env.player.isPlaying
                            case .chat: SharingTestStates.chatMade
                            case .listed: SharingTestStates.entrySenders > 0
                            }
                            if reached { break }
                            try? await Task.sleep(for: .milliseconds(250))
                        }
                        try? await Task.sleep(for: .seconds(when == .listed ? 20 : 1))
                    }
                    if lower {
                        await fakeSharing.lowerOne(clock: clock)
                    } else if one {
                        await fakeSharing.withdrawOne()
                    } else {
                        await fakeSharing.withdraw()
                    }
                    env?.sharedWithMe?.requestFetch()
                }
            }
        }
        // Mac audio test hooks. The output route the headphones hint reads (`TRANSCRIBE_OUTPUT_ROUTE`) with the fake
        // engine or UI tests; the recording source (`TRANSCRIBE_SOURCE`) and whether the explainer was already seen
        // (`TRANSCRIBE_MAC_AUDIO_EXPLAINED`) in UI tests only, whose settings are a fresh suite of their own (a plain
        // fake-engine run uses this Mac's defaults, which a hook must never change).
        if config.uiTesting || config.useFakeEngine {
            let environment = ProcessInfo.processInfo.environment
            Platform.outputRouteOverride = environment["TRANSCRIBE_OUTPUT_ROUTE"].flatMap { $0.isEmpty ? nil : $0 }
            if config.uiTesting {
                if let source = config.source { env.settings.recordingSource = source }
                if let explained = environment["TRANSCRIBE_MAC_AUDIO_EXPLAINED"] {
                    env.settings.macAudioExplained = ["1", "yes", "true", "on"].contains(explained.lowercased())
                }
            }
        }
        #endif
        env.modelsDownloaded = fetcher != nil   // an iPhone asset-pack build: the wording must not say nothing downloads
        return env
    }

    /// Audio sync's dependencies beside the real transport: the audio of finished recordings moves through the private
    /// database's default zone (`CloudKitAudioTransfer`), encoded to AAC, on the real network, power and storage. Like
    /// the transport, nothing touches iCloud until the user turns sync on. Nil for UI tests and fake-engine runs.
    static func audioSync(config: LaunchConfig) -> AudioSyncDependencies? {
        if config.uiTesting || config.useFakeEngine { return nil }
        return AudioSyncDependencies(transfer: CloudKitAudioTransfer(), encoder: AACAudioEncoder(),
                                     conditions: LiveDeviceConditions())
    }

    #if DEBUG
    /// Fake-engine and UI-test runs: the scenario's fake iCloud holds the audio too, on the network the run names
    /// (`TRANSCRIBE_NETWORK`, Wi-Fi by default). UI tests copy WAVs instead of encoding AAC, so the existing
    /// timing-sensitive tests keep their pace.
    static func fakeAudioSync(_ fakeSync: FakeSyncSetup, config: LaunchConfig) -> AudioSyncDependencies {
        let encoder: any AudioEncoding = config.uiTesting ? CopyAudioEncoder() : AACAudioEncoder()
        return AudioSyncDependencies(transfer: fakeSync.audioTransfer, encoder: encoder,
                                     conditions: FakeDeviceConditions(network: networkKind(config.network) ?? .unmetered))
    }

    static func networkKind(_ network: FakeNetwork?) -> NetworkKind? {
        switch network {
        case .wifi?: .unmetered
        case .cellular?: .metered
        case .lowData?: .constrained
        case .offline?: .offline
        case nil: nil
        }
    }
    #endif

    /// "Sync audio" is on by default, except in a Debug build running the real engine outside UI tests (decision 25):
    /// such a build on the Mac shares its container and defaults with /Applications/Transcribe.app and uses the
    /// Development database, so a default-on switch would upload the real library's audio there. The key is only
    /// written when the user flips the switch, so Release builds still read the absent key as on.
    static func syncAudioDefault(config: LaunchConfig) -> Bool {
        #if DEBUG
        return config.useFakeEngine || config.uiTesting
        #else
        return true
        #endif
    }

    /// The on-device language model (`summaries-engine.md` "Choosing a provider"): Apple's model, or, in DEBUG
    /// fake-engine and UI-test runs, the scripted fake as `TRANSCRIBE_LLM` and `TRANSCRIBE_LLM_CONTEXT` say (a Release
    /// build has the real model even with `-useFakeEngine`, as it has the real engine). It is the row `apple` of this
    /// device's model list.
    static func languageProvider(config: LaunchConfig) -> any LanguageProviding {
        #if DEBUG
        if config.useFakeEngine || config.uiTesting {
            return FakeLanguageProvider(behaviour: config.llm ?? .available, contextSize: config.llmContext ?? 4_096)
        }
        #endif
        return AppleLanguageProvider()
    }

    /// Which model-server source and app opener this run gets (`LocalSourcePlan`): the real ones only on the Mac,
    /// outside fake-engine and UI-test runs; the fakes in a DEBUG fake-engine or UI-test run on the Mac.
    static func localSourcePlan(config: LaunchConfig) -> LocalSourcePlan {
        #if DEBUG
        LocalSourcePlan.choose(config: config, platform: PlatformServices.platform, debugBuild: true)
        #else
        LocalSourcePlan.choose(config: config, platform: PlatformServices.platform, debugBuild: false)
        #endif
    }

    /// Claude's models (`claude-summaries.md`): `ClaudeHub` with the key in the iCloud Keychain (shared by both apps
    /// through one access group) in a real run; in a DEBUG fake-engine or UI-test run the scripted source, with a key
    /// only when `TRANSCRIBE_CLAUDE_KEY` gives one; none in a Release fake run.
    static func hostedModelSource(config: LaunchConfig) -> (any HostedModelSource)? {
        if config.useFakeEngine || config.uiTesting {
            #if DEBUG
            return FakeHostedModelSource(key: ProcessInfo.processInfo.environment["TRANSCRIBE_CLAUDE_KEY"])
            #else
            return nil
            #endif
        }
        return ClaudeHub(store: KeychainClaudeKeyStore(accessGroup: claudeKeychainGroup))
    }

    /// The keychain access group both apps list (`keychain-access-groups` in their entitlements).
    static let claudeKeychainGroup = "53FBF5CS9U.ai.w2solutions.transcribe.shared"

    /// A fake run's model servers (`TRANSCRIBE_LOCAL_SERVERS`): scripted rows, with no network.
    static func fakeLocalModelSource(_ plan: LocalSourcePlan) -> (any LocalModelSource)? {
        #if DEBUG
        if case .fake(let servers) = plan { return FakeLocalModelSource(servers: servers) }
        #endif
        return nil
    }

    /// The real model servers on this Mac (`LocalModelHub`), built by `AppEnvironment` once the store and settings are
    /// open: its typed addresses and remembered kinds are kept in this Mac's settings (never synced), and this Mac's
    /// local rows as last reported keep their place until their servers are looked at.
    static func localModelSourceFactory(_ plan: LocalSourcePlan) -> (@MainActor (LocalSourceSetup) -> any LocalModelSource)? {
        #if os(macOS)
        guard plan.isReal else { return nil }
        return { setup in
            let settings = setup.settings
            return LocalModelHub(memory: .init(addresses: settings.localServerAddresses, kinds: settings.serverKinds),
                                 known: setup.known,
                                 onMemoryChange: { [weak settings] memory in
                                     settings?.localServerAddresses = memory.addresses
                                     settings?.serverKinds = memory.kinds
                                 })
        }
        #else
        return nil
        #endif
    }

    /// Opens Ollama.app or LM Studio when a job needs it (D23): the Mac's `ServerAppOpener` in a real run, the fake
    /// (which opens nothing) in a DEBUG fake-engine or UI-test run, none on the iPhone.
    static func serverAppOpener(_ plan: LocalSourcePlan, config: LaunchConfig) -> (any ServerAppOpening)? {
        switch plan {
        case .none:
            return nil
        case .fake:
            #if DEBUG
            // `TRANSCRIBE_SERVER_APPS` says which apps it calls installed, so Settings' "Open Ollama" and the question
            // can be seen; it opens nothing.
            return FakeServerAppOpener(installed: config.serverApps ?? [])
            #else
            return nil
            #endif
        case .real:
            #if os(macOS)
            return ServerAppOpener()
            #else
            return nil
            #endif
        }
    }

    /// The Mac's hardware family name ("MacBook Pro"), the label other devices show for its models
    /// (`model-providers.md` D19), read off the main actor after launch; none on the iPhone and in UI tests.
    static func deviceName(config: LaunchConfig) -> (@Sendable () -> String?)? {
        #if os(macOS)
        if config.uiTesting { return nil }
        return { @Sendable in HardwareName.read() }
        #else
        nil
        #endif
    }

    /// "Summarise recordings automatically" is on by default, except in a Debug build running the real engine outside
    /// UI tests (`AppSettings.autoSummariesDefault`), which on the Mac shares the installed app's container.
    static func autoSummariesDefault(config: LaunchConfig) -> Bool {
        #if DEBUG
        AppSettings.autoSummariesDefault(config: config, debugBuild: true)
        #else
        AppSettings.autoSummariesDefault(config: config, debugBuild: false)
        #endif
    }

    /// Always-on is off in a Debug build unless launched with `-alwaysOnDebug` (design §12), as Sync audio's default
    /// is decided: a team-signed Debug Mac build shares its container and defaults with /Applications/Transcribe.app,
    /// whose buffer and Keep going it must never touch. UI tests have it: their settings are a defaults suite of their
    /// own and their buffer is in their own root. A plain fake-engine run keeps its buffer in `Transcribe-Fake/` and its
    /// always-on keys under "fake." (`AppSettings.fakeKeyPrefix`, with the summary keys), so its switch and Keep going never change
    /// the installed app's; it still needs `-alwaysOnDebug`, like every Debug run. Release builds always have it.
    static func alwaysOnInThisBuild(config: LaunchConfig) -> Bool {
        #if DEBUG
        return config.uiTesting || config.alwaysOnDebug
        #else
        return true
        #endif
    }

    /// iCloud sync's transport (§8.3). The real app always gets `CloudKitTransport`, which touches nothing in iCloud
    /// until the "Sync with iCloud" switch is on. UI tests and fake-engine runs get a `FakeTransport` on an in-memory
    /// `FakeCloud` seeded for `TRANSCRIBE_SYNC=fake:<scenario>` (`FakeCloud+Scenarios.swift`), so they never reach
    /// CloudKit or the user's iCloud (§8.6); a Release build has no fakes and so no sync in those modes.
    static func syncTransport(config: LaunchConfig) -> (any SyncTransport)? {
        if config.uiTesting || config.useFakeEngine { return nil }
        return CloudKitTransport()
    }

    /// Sharing's transport (`sharing.md`): `CloudKitShareTransport`, staging transcript assets in `ShareOutgoing/` (so
    /// the launch clean-up and the iPhone's file protection cover them). Like the sync transport it touches nothing in
    /// iCloud until sync is on, someone shares with this account, or the user accepts an invitation. Nil for UI tests
    /// and fake-engine runs (they never reach CloudKit): those get a `FakeShareTransport` only with a fake sharing
    /// scenario (`TRANSCRIBE_SHARING`), so every other test run has no sharing at all.
    static func shareTransport(config: LaunchConfig, paths: AppPaths) -> (any ShareTransport)? {
        if config.uiTesting || config.useFakeEngine { return nil }
        return CloudKitShareTransport(codec: CKShareCodec(outgoingDirectory: paths.shareOutgoingDirectory))
    }

    /// Apple Contacts (Contacts on a person, `contact-sharing.md` "What ships when"; iPhone only, decision 6):
    /// `SystemContacts` over `CNContactStore`, which asks iOS for nothing until the user first picks a contact. On in
    /// Release builds from the next release (decided 2026-12-17, `ContactsOnPersonRelease`); invites stay off there
    /// (`ContactInvitesRelease`, checked by every invite place itself). In a DEBUG UI-test or fake-engine run, the fake
    /// address book `TRANSCRIBE_CONTACTS` names (`FakeContactsScenario`), or no contacts at all when it is unset; a
    /// Release build has no fakes, so a test run there gets none. A test run never reads the device's Contacts. None on
    /// the Mac.
    static func contactsAccess(config: LaunchConfig) -> (any ContactsAccess)? {
        #if os(iOS)
        guard ContactsOnPersonRelease.isOn else { return nil }
        if config.uiTesting || config.useFakeEngine {
            #if DEBUG
            return fakeContactsScenario(config: config)?.makeContacts()
            #else
            return nil
            #endif
        }
        return SystemContacts()
        #else
        return nil
        #endif
    }

    #if DEBUG
    /// `TRANSCRIBE_CONTACTS` (UI-test and fake-engine runs only): which fake address book, if any.
    static func fakeContactsScenario(config: LaunchConfig) -> FakeContactsScenario? {
        guard config.uiTesting || config.useFakeEngine else { return nil }
        return FakeContactsScenario(ProcessInfo.processInfo.environment["TRANSCRIBE_CONTACTS"])
    }
    #endif

    /// The speech models ship read-only in the app bundle (`BundledModels/`). DEBUG builds may point the real
    /// engine at a complete folder on the Mac instead (`TRANSCRIBE_MODELS_DIR`, set by the Run scheme), because
    /// simulator builds leave the models out.
    static func modelsRoot() -> URL {
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["TRANSCRIBE_MODELS_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            if FluidModelPaths(root: url).allInstalled { return url }   // simulator real-engine runs
        }
        #endif
        return FluidModelPaths.bundledRoot()
    }

    /// The keyword model for dictation word boosting: the Mac app's bundled parakeet-ctc-110m when the build has it.
    /// Nil on the iPhone (no dictation) and in a Mac build without the folder, whose dictation is then unboosted.
    static func keywordModelsDirectory() -> URL? {
        #if os(macOS)
        DictationBoosting.bundledModelsDirectory()
        #else
        nil
        #endif
    }

    /// An iPhone build whose models are an asset pack, not files in the app, gets them through this
    /// (`PlatformServices.modelsFetcher`). Nil for every other build, for UI tests and fake-engine runs (their engine
    /// never loads models), and in a DEBUG run pointed at a complete folder with `TRANSCRIBE_MODELS_DIR`.
    static func modelsFetcher(config: LaunchConfig) -> (any SpeechModelsFetcher)? {
        if config.uiTesting || config.useFakeEngine { return nil }
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["TRANSCRIBE_MODELS_DIR"], !dir.isEmpty,
           FluidModelPaths(root: URL(fileURLWithPath: dir, isDirectory: true)).allInstalled { return nil }
        #endif
        return PlatformServices.modelsFetcher()
    }

    /// Whether the speech-model prepare may use the Neural Engine in the background (`AppActivity`). Only a build
    /// signed with the Background Inference entitlement may: there is no public runtime check for it on iOS, so the
    /// build setting `TRANSCRIBE_BACKGROUND_INFERENCE` is mirrored into Info.plist (`TranscribeBackgroundInference`;
    /// a missing or other value means no). It is YES only where Transcribe.entitlements carries the key, which a
    /// provisioning profile without it refuses to sign (`BackgroundInferenceConfigTests` pins the pairing). Never in
    /// the simulator, and never on the Mac, whose Info.plist has no such key. DEBUG only, for device measurements:
    /// `-assumeNoBackgroundInference` forces no (one build tries both gates), and `-startStagesInBackground` lets
    /// stages start in the background anyway (with a build without the entitlement: what does a background load do?).
    static func appActivity() -> AppActivity {
        let flag = (Bundle.main.object(forInfoDictionaryKey: "TranscribeBackgroundInference") as? String) == "YES"
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let assumeNo = arguments.contains("-assumeNoBackgroundInference")
        let ignoresStartRule = arguments.contains("-startStagesInBackground")
        #else
        let assumeNo = false
        let ignoresStartRule = false
        #endif
        #if targetEnvironment(simulator)
        let entitled = false
        #else
        let entitled = flag && !assumeNo
        #endif
        return AppActivity(backgroundInference: entitled, ignoresStartRule: ignoresStartRule)
    }
}
