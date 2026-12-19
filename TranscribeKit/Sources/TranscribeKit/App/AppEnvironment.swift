import Foundation
import Observation
import SwiftData
import Synchronization
import TranscribeCore

public enum AppPhase: Sendable { case active, inactive, background }

/// The composition root object, injected with `.environment(env)`.
@MainActor @Observable
public final class AppEnvironment {
    public typealias Seeder = @MainActor (_ seed: SeedName, _ context: ModelContext, _ paths: AppPaths, _ clock: AppClock) throws -> Void
    /// Writes `minutes` of synthetic always-on buffer ending at `endingAt` into `directory`
    /// (`TRANSCRIBE_ALWAYS_ON=buffer:<min>`; the app passes `AlwaysOnSeed.writeBuffer` in DEBUG fake-engine and UI-test
    /// runs).
    public typealias AlwaysOnSeeder = @MainActor (_ minutes: Int, _ endingAt: Date, _ directory: URL) throws -> Void

    public let config: LaunchConfig
    public let clock: AppClock
    public let paths: AppPaths
    public let engine: any SpeechEngine
    public let container: ModelContainer
    public let store: any LibraryStoring
    public let settings: AppSettings
    /// The transcript's dismissed "Is this Karan?" questions, per device, in the same defaults suite as `settings`.
    public let askDismissals: AskDismissals
    public let monitor: ProcessingMonitor
    public let coordinator: ProcessingCoordinator
    public let models: ModelManager
    public let recorder: RecorderController
    /// One microphone owner at a time: a meeting recording or a dictation (Mac).
    public let captureGate: CaptureGate
    public let player: PlaybackController
    /// Always-on listening: the capture gate's standby, beside the recorder (design §1). Never an owner of the gate.
    public let alwaysOn: AlwaysOnController
    /// iCloud sync (§8.4); nil when the app was built without a transport.
    public let sync: SyncCoordinator?
    /// This device's own `Device` record (`summaries.md` "Cadence"): written at launch, on coming to the front and at
    /// a tick of the 60 s check, each on its age rule.
    public let heartbeat: DeviceHeartbeat
    /// The language-model providers (`summaries-engine.md` "Choosing a provider"); nil when the app was built without
    /// an on-device provider (tests that do not summarise).
    public let providers: LanguageProviders?
    /// The model list as this device reads and edits it (`model-providers.md`); nil without `providers`.
    public let ranking: ModelRanking?
    /// Publishes this device's model rows in its `Device` record (`model-providers.md` §4 "The reporter"); nil without
    /// `providers`.
    public let reporter: ModelReporter?
    /// The summary jobs (`summaries-engine.md` "Decisions: the jobs"); nil without `providers`.
    public let summaries: SummaryJobs?
    /// `Sharing.store` (`sharing.md`): the owner's zone caches and the recipient's copies; nil without a share
    /// transport.
    public let sharingStore: SharingStore?
    /// The recipient's side of sharing (`sharing.md` "Decisions: the recipient"); nil without a share transport. The
    /// owner's side is `sync?.sharing`.
    public let sharedWithMe: SharedWithMeCoordinator?
    /// Apple Contacts (release 2, `contact-sharing.md`; on the Mac too from V12, `contact-sync.md`): a voice's linked
    /// contact, read live; nil in test runs that do not ask for contacts (`TRANSCRIBE_CONTACTS`).
    public let contacts: ContactBook?
    /// Follows the sync switch for push registration (`followSyncSwitchForPushes`); nil until asked.
    @ObservationIgnored private var pushRegistration: PushRegistration?
    /// The Mac's observers of the app becoming and resigning active (`followAppActivation`); empty until asked.
    @ObservationIgnored private var activationObservers: [any NSObjectProtocol] = []
    /// The Mac's observers of sleep and wake for its model report (`followSystemSleep`); empty until asked.
    @ObservationIgnored private var sleepObservers: [any NSObjectProtocol] = []
    /// The short background task the iPhone's `away` send runs in (D8).
    @ObservationIgnored private let background: any BackgroundTaskBridge
    /// The launch's sync start (fetch, scan, send). It runs beside the rest of the launch, so a slow network never
    /// delays the library or the models.
    public private(set) var syncLaunch: Task<Void, Never>?
    /// Mac only: "Let Claude read transcripts" is on (set by the Mac app's ClaudeAccess). Always false on iPhone.
    public var claudeAccessOn = false
    /// Mac only: the Sparkle updater runs in this build (set by the Mac app from `UpdateAvailability`). Always false on
    /// iPhone.
    public var updatesAvailable = false
    /// This build's speech models are downloaded from Apple, not shipped in the app (an iPhone asset-pack build). Set once
    /// when the environment is made; the Speech models screen's wording follows it.
    public var modelsDownloaded = false
    /// Mac only: another copy of Transcribe is running (set by the Mac app before launch). It shares this container's
    /// `Dictation/` folder and may be dictating into it, so launch then keeps recent dictation files. Always false on
    /// iPhone.
    @ObservationIgnored public var otherCopyRunning: @MainActor () -> Bool = { false }
    public private(set) var isLaunched = false
    public private(set) var launchError: String?
    /// `Sharing.store` would not open on disk, even fresh: this run keeps it in memory (sharing runs, and Remove iCloud
    /// Copy still deletes the share zones; what it holds is fetched again at the next launch). `launchError` says so.
    public let sharingInMemoryOnly: Bool
    /// `Sharing.store` would not open even in memory: sharing is off for this run (`launchError` says so).
    public let sharingUnavailable: Bool

    /// Whether the app is in front, shared with the engine and `ModelManager` (§ background prepare). Only the iPhone
    /// app moves it (`activityPhase`); on the Mac it always reads as in front.
    @ObservationIgnored public let activity: AppActivity
    @ObservationIgnored private let seeder: Seeder?
    @ObservationIgnored private let alwaysOnSeeder: AlwaysOnSeeder?
    /// iPhone only: the app's state now (`UIApplication.applicationState`). When set, `activity` follows the scene
    /// phase and is seeded from this at launch (a launch for an iCloud push starts in the background, and SwiftUI
    /// reports no phase change for the starting state).
    @ObservationIgnored private let activityPhase: (@MainActor () -> AppPhase)?
    @ObservationIgnored private var launchRun: Task<Void, Never>?

    public init(config: LaunchConfig, engine: any SpeechEngine, background: any BackgroundTaskBridge,
                deviceIdentity: any DeviceIdentity, seeder: Seeder?, syncTransport: (any SyncTransport)? = nil,
                audio: AudioSyncDependencies? = nil, syncAudioDefault: Bool = true,
                activity: AppActivity = AppActivity(), activityPhase: (@MainActor () -> AppPhase)? = nil,
                alwaysOnInThisBuild: Bool = true, alwaysOnConditions: (any AlwaysOnConditions)? = nil,
                alwaysOnSeeder: AlwaysOnSeeder? = nil, paths: AppPaths? = nil, defaults: UserDefaults? = nil,
                appVersion: String = "0", platform: DevicePlatform = .iPhone,
                languageProvider: (any LanguageProviding)? = nil, localModelSource: (any LocalModelSource)? = nil,
                localModelSourceFactory: (@MainActor (LocalSourceSetup) -> any LocalModelSource)? = nil,
                hostedModelSource: (any HostedModelSource)? = nil,
                serverAppOpener: (any ServerAppOpening)? = nil, deviceName: (@Sendable () -> String?)? = nil,
                autoSummariesDefault: Bool = true,
                summaryConditions: (any AlwaysOnConditions)? = nil, clock: AppClock? = nil,
                shareTransport: (any ShareTransport)? = nil,
                contactsAccess: (any ContactsAccess)? = nil) throws {
        self.config = config
        self.background = background
        self.activity = activity
        self.activityPhase = activityPhase
        // `clock` is for tests (a clock they move); the app passes none and reads the launch's.
        let clock = clock ?? config.clock
        self.clock = clock
        // `paths` and `defaults` are for tests: a folder and a defaults suite of their own, where UI-test runs would
        // otherwise share one per process.
        let paths = paths ?? AppPaths(config: config)
        self.paths = paths
        self.engine = engine
        self.seeder = seeder
        self.alwaysOnSeeder = alwaysOnSeeder
        if !config.uiTesting {
            // The on-disk store needs its folder before the container opens; onLaunch → paths.prepare() does the rest.
            try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        }
        let container = try ModelContainerFactory.make(inMemory: config.uiTesting, url: paths.storeURL)
        self.container = container
        let defaults = defaults ?? (config.uiTesting
            ? (UserDefaults(suiteName: "uitest-\(ProcessInfo.processInfo.processIdentifier)") ?? .standard)
            : .standard)
        // A plain fake-engine run keeps its always-on and summary keys apart ("fake."): it shares this Mac's defaults
        // with the installed app but has a buffer and a library of its own, so its switches, choices, consent and
        // Keep going must never change the installed app's. UI tests have a suite of their own.
        let fakeKeys = config.useFakeEngine && !config.uiTesting
        let settings = AppSettings(defaults: defaults, syncAudioDefault: syncAudioDefault,
                                   autoSummariesDefault: autoSummariesDefault,
                                   fakeKeyPrefix: fakeKeys ? AppSettings.fakeKeyPrefix : "")
        // Always-on test hooks (§16), in UI tests only, whose settings are a fresh suite of their own: `on` starts with
        // the switch on and the consent seen, `consent` with both off. A plain fake-engine run never changes them.
        if config.uiTesting, config.alwaysOnOn || config.alwaysOnConsent {
            settings.alwaysOn = config.alwaysOnOn
            settings.alwaysOnConsentShown = config.alwaysOnOn
        }
        self.settings = settings
        // Milestone 1's model settings move into the model list's keys, once per device, under this run's prefix
        // (`ModelSettingsMigration`, D26), now that the V10 store is open.
        ModelSettingsMigration.run(settings: settings, now: clock.now)
        self.askDismissals = AskDismissals(defaults: defaults)
        let monitor = ProcessingMonitor()
        self.monitor = monitor
        let store = LibraryStore(context: container.mainContext, paths: paths, deviceIdentity: deviceIdentity, clock: clock,
                                 localChannel: config.channel ?? CaptureChannel.current)
        store.keepsStems = UserDefaults.standard.bool(forKey: LibraryStore.keepStemsKey)
        self.store = store
        self.contacts = contactsAccess.map { ContactBook(access: $0, store: store) }
        // Real engine only: the fake engine's scripted stems put one voice on both streams on purpose.
        let cancelsEcho = !config.useFakeEngine && !config.uiTesting
            && (UserDefaults.standard.object(forKey: ProcessingCoordinator.echoCancelKey) == nil
                || UserDefaults.standard.bool(forKey: ProcessingCoordinator.echoCancelKey))
        let coordinator = ProcessingCoordinator(engine: engine, store: store, monitor: monitor, settings: settings,
                                                paths: paths, background: background, cancelsEcho: cancelsEcho)
        self.coordinator = coordinator
        // The recorder is made after the models (it reads them), so onReady reaches it through this box.
        let readyRecorder = RecorderBox()
        let readySummaries = SummariesBox()
        let models = ModelManager(engine: engine, background: background, activity: activity, onReady: {
            Task { await coordinator.modelsBecameReady() }
            // The speech models' setup held the summary jobs (it counts as busy).
            readySummaries.summaries?.pump()
            // A recording started during setup gets its live text now.
            if let recorder = readyRecorder.recorder { Task { await recorder.modelsBecameReady() } }
        })
        self.models = models
        let captureGate = CaptureGate()
        self.captureGate = captureGate
        let recorder = RecorderController(engine: engine, store: store, coordinator: coordinator, models: models,
                                          paths: paths, settings: settings, clock: clock, gate: captureGate)
        readyRecorder.recorder = recorder
        self.recorder = recorder
        let player = PlaybackController()
        self.player = player
        // Test runs read no real Low Power Mode, heat or free space: nominal, except the condition fact the run names.
        // DEBUG only: a Release build has the real engine even with `-useFakeEngine` or `-uiTesting`, and its always-on
        // must see the real conditions.
        let conditions = alwaysOnConditions ?? Self.alwaysOnConditions(config: config)
        // The other-copy check is the Mac app's (`otherCopyRunning`, set after init), reached through this box.
        let otherCopy = OtherCopyBox()
        let alwaysOn = AlwaysOnController(
            engine: engine, store: store, coordinator: coordinator, paths: paths, settings: settings, clock: clock,
            gate: captureGate, background: background, conditions: conditions, timers: LiveAlwaysOnTimers(),
            platform: .current, inThisBuild: alwaysOnInThisBuild, sessionModeOverride: config.alwaysOnSessionMode,
            inFront: { !activity.inBackground },
            otherCopyRunning: { otherCopy.check() },
            pausePlayback: { [weak player] in
                guard let player, player.isPlaying else { return }
                player.pause()
            },
            isPlaying: { [weak player] in player?.isPlaying ?? false },
            codec: Self.alwaysOnCodec)
        self.alwaysOn = alwaysOn
        captureGate.standby = alwaysOn
        // The player never deactivates the audio session while a recording or always-on holds it (iPhone).
        player.isCaptureActive = { [weak recorder, weak alwaysOn] in
            (recorder?.isActive ?? false) || (alwaysOn?.holdsSession ?? false)
        }
        let modelKey = engine.info.embeddingModel.key
        // Sharing (`sharing.md`): `Sharing.store` and both coordinators, with a share transport and audio sync's
        // conditions (the recipient's audio downloads ride them; `DeviceConditions` keeps every change handler added, so
        // the recipient's never replaces audio sync's). The owner runs inside sync; the recipient beside it.
        var sharingStore: SharingStore?
        var shareDependencies: ShareDependencies?
        var sharingUnavailable = false, sharingInMemoryOnly = false
        if let shareTransport, let audio {
            // A store that cannot be opened is moved aside and made fresh (everything in it can be fetched again); if
            // even that fails, it is kept in memory for this run, so the owner's coordinator exists and Remove iCloud
            // Copy still deletes every share zone; the library opens either way (final review: a `try` here ended
            // every launch in `Composition`'s `try!`).
            if let sharingContainer = SharingContainerFactory.openOrReplace(inMemory: config.uiTesting,
                                                                            url: paths.sharingStoreURL) {
                sharingInMemoryOnly = sharingContainer.inMemoryOnly && !config.uiTesting
                let opened = SharingStore(container: sharingContainer.container, clock: clock)
                sharingStore = opened
                shareDependencies = ShareDependencies(transport: shareTransport, store: opened,
                                                      conditions: audio.conditions)
            } else {
                sharingUnavailable = true
            }
        }
        self.sharingStore = sharingStore
        self.sharingUnavailable = sharingUnavailable
        self.sharingInMemoryOnly = sharingInMemoryOnly
        self.sync = syncTransport.map {
            SyncCoordinator(store: store, transport: $0, settings: settings, clock: clock, modelKey: modelKey,
                            audio: audio, sharing: shareDependencies)
        }
        self.sharedWithMe = shareDependencies.map {
            SharedWithMeCoordinator(store: store, sharingStore: $0.store, transport: $0.transport, settings: settings,
                                    clock: clock, conditions: $0.conditions, platform: platform)
        }
        let heartbeat = DeviceHeartbeat(store: store, appVersion: appVersion)
        self.heartbeat = heartbeat
        // The model servers on this Mac: a source handed in (tests, a fake run), or the real one built here, once the
        // store and settings exist, from this Mac's local rows as last reported (`Composition`, the Mac only).
        let localSource = localModelSource ?? localModelSourceFactory.map {
            $0(LocalSourceSetup(settings: settings, known: store.ownReportedLocalKeys()))
        }
        self.providers = languageProvider.map {
            LanguageProviders(onDevice: $0, local: localSource, hosted: hostedModelSource, platform: platform)
        }
        // The summary jobs, with their own conditions instance and handler (never always-on's), the test-run conditions
        // in fake-engine and UI-test runs.
        let sync = self.sync
        let jobConditions = summaryConditions ?? Self.alwaysOnConditions(config: config)
        let ranking = self.providers.map {
            ModelRanking(store: store, providers: $0, heartbeat: heartbeat, settings: settings, clock: clock)
        }
        self.ranking = ranking
        let reporter = self.providers.map { _ in ModelReporter(heartbeat: heartbeat, clock: clock) }
        self.reporter = reporter
        // The device's label (D19) is read off the main actor, and goes out with the record's next write.
        if let deviceName, let reporter {
            Task.detached(priority: .utility) {
                let name = deviceName()
                await MainActor.run { reporter.name = name }
            }
        }
        // Sync's state, the at-once send, the poll tick and the round ends reach the model list here, before the jobs
        // add their own round observer.
        Self.connectModelList(sync: sync, heartbeat: heartbeat, reporter: reporter, ranking: ranking)
        let summaries = ranking.map {
            SummaryJobs(store: store, settings: settings, ranking: $0, sync: sync, clock: clock,
                        conditions: jobConditions, platform: platform)
        }
        self.summaries = summaries
        readySummaries.summaries = summaries
        if let summaries {
            summaries.isBusy = { [weak recorder, weak monitor, weak captureGate, weak models] in
                (recorder?.isActive ?? false) || (monitor?.isProcessing ?? false) || captureGate?.owner != nil
                    || models?.status == .preparing
            }
            summaries.captureOwner = { [weak captureGate] in captureGate?.owner }
            summaries.isInFront = { !activity.inBackground }
            summaries.background = background
            summaries.reporter = reporter
            // D23: no opener in fake-engine and UI-test runs, nor before milestone 3 builds the real one.
            summaries.opener = serverAppOpener
            summaries.serverAppAnswer = { [weak settings] kind in settings?.serverAppAnswer(kind) ?? .ask }
            monitor.onSettled = { [weak summaries, weak ranking] _ in
                ranking?.refresh()
                summaries?.pump()
            }
            captureGate.onClaim = { [weak summaries] _ in summaries?.captureClaimed() }
            captureGate.onRelease = { [weak summaries] _ in summaries?.pump() }
        }
        // The Mac checks iCloud every 60 s whenever Transcribe runs, with or without a window (Liam, 2026-12-03); the
        // iPhone only while in front. UI tests never run the check (they never call `setForeground` either).
        sync?.pollsWhileRunning = Self.syncPollsWhileRunning(platform: platform, config: config)
        // Real iCloud only: UI tests and fake-engine runs use a fake iCloud, which has no environment to change.
        if !config.uiTesting && !config.useFakeEngine {
            sync?.cloudEnvironment = Bundle.main.object(forInfoDictionaryKey: "TranscribeICloudEnvironment") as? String
        }
        // Audio sync: uploads wait while a recording is captured or processed; transfers start only in front (the Mac
        // always counts as in front); a transfer in flight when the iPhone app leaves holds a short background task.
        if let audioSync = sync?.audio {
            audioSync.isBusy = { [weak recorder, weak monitor] in
                (recorder?.isActive ?? false) || (monitor?.isProcessing ?? false)
            }
            audioSync.isInFront = { !activity.inBackground }
            audioSync.background = background
        }
        if let sharedWithMe {
            sharedWithMe.isBusy = { [weak recorder, weak monitor] in
                (recorder?.isActive ?? false) || (monitor?.isProcessing ?? false)
            }
            sharedWithMe.isInFront = { !activity.inBackground }
            sharedWithMe.background = background
            sharedWithMe.environment = { [weak sync] in sync?.cloudEnvironment }
            // A shared audio file deleted (withdrawn, lowered below audio, replaced): the player lets it go if it
            // has it loaded, whatever screen is open (M25 review).
            sharedWithMe.onAudioFilesDeleted = { [weak player] urls in
                for url in urls { player?.unload(url: url) }
            }
            // Sync Now also fetches what others share.
            sync?.onSyncNow = { [weak sharedWithMe] in sharedWithMe?.syncNow() }
            // The recipient's own summaries read the copy through the coordinator.
            summaries?.sharedSource = { [weak sharedWithMe] key in sharedWithMe?.summarySource(copyKey: key) }
        }
        otherCopy.check = { [weak self] in self?.alwaysOnOtherCopy(otherCopyRunning: self?.otherCopyRunning() ?? false) ?? false }
        // V12 (`contact-sync.md`): links made on the user's other devices find their contact here, at launch and after
        // every fetch. Reads Contacts only when access was already given; never asks.
        if let contacts {
            sync?.onFetchFinished = { [weak contacts] in contacts?.reconcile() }
            contacts.reconcile()
        }
    }

    /// Connects the model list to sync (`model-providers.md` §4 "Wiring"; `FakeDevice.startSummaries` does the same):
    ///
    /// - the heartbeat reads sync's state (D3a, D7, D29) and sends an `away` write at once (`sendDeviceNow`);
    /// - the 60 s check's tick (the Mac's whenever sync runs, the iPhone's in front) sends the report the reporter held
    ///   back (its 120 s and 60 s rules), then writes the device record when it is older than the tick interval (D8);
    /// - at the end of every round, once the account's list is known, this device's copy of the choices is adopted or
    ///   published (D29, written once), and the list is read again.
    static func connectModelList(sync: SyncCoordinator?, heartbeat: DeviceHeartbeat, reporter: ModelReporter?,
                                 ranking: ModelRanking?) {
        heartbeat.sync = { [weak sync] in sync?.heartbeatState ?? .off }
        heartbeat.sendNow = { [weak sync] in await sync?.sendDeviceNow() }
        sync?.onPollTick = { [weak heartbeat, weak reporter] in
            reporter?.flush()
            heartbeat?.tick()
        }
        sync?.addRoundObserver { [weak heartbeat, weak ranking] _ in
            heartbeat?.noteListReady()
            ranking?.refresh()
        }
    }

    /// Whether sync's 60 s check runs whenever sync runs (`SyncCoordinator.pollsWhileRunning`): the Mac, except in UI
    /// tests.
    static func syncPollsWhileRunning(platform: DevicePlatform, config: LaunchConfig) -> Bool {
        platform == .mac && !config.uiTesting
    }

    /// The Mac compresses always-on's closed segments to Apple Lossless (issue #109: about 36 MB an hour against 115 MB
    /// as WAV, bit-identical once decoded), so a day or 7 days fit. The iPhone keeps an hour of WAV.
    static var alwaysOnCodec: (any SegmentCodec)? {
        #if os(macOS)
        return ALACSegmentCodec()
        #else
        return nil
        #endif
    }

    /// The conditions always-on reads: nominal ones playing the run's fact in a DEBUG fake-engine or UI-test run, the
    /// device's own everywhere else (every Release build).
    static func alwaysOnConditions(config: LaunchConfig) -> any AlwaysOnConditions {
        #if DEBUG
        if config.useFakeEngine || config.uiTesting { return TestRunAlwaysOnConditions(fact: config.alwaysOnFact) }
        #endif
        return LiveAlwaysOnConditions()
    }

    /// Whether another copy of Transcribe owns the always-on buffer: the Mac app's check (`otherCopyRunning`, passed
    /// in), or, in a fake-engine or UI-test run, `TRANSCRIBE_ALWAYS_ON_FACT=otherCopy`.
    private func alwaysOnOtherCopy(otherCopyRunning: Bool) -> Bool {
        config.alwaysOnFact == "otherCopy" || otherCopyRunning
    }

    /// Order: activity seeded (iPhone) → paths.prepare → clearDictationFiles → TranscriptExport.removeAllTemporaryFiles
    /// (+ detached removal of the old downloaded
    /// models) → seed (if config.seed) → the always-on buffer seed (if config.alwaysOnBuffer) →
    /// alwaysOn.prepareOnLaunch (repair and prune the buffer, or delete it when the setting is off) →
    /// store.stampCaptureChannels → store.adoptStrayDownloads → store.sweepOrphanAudio →
    /// sync.audio.prepareOnLaunch (audio sync's scratch folders, the first sweep date) → models.refresh →
    /// coordinator.recoverOnLaunch → alwaysOn.launched (arms: the Mac at every launch, the iPhone in front only) →
    /// heartbeat.noteLaunch (the device record, before sync's first scan) → sync.start (its own task, when the switch is on) → models.prepareIfInstalled (detached;
    /// it waits for the front when the app launched in the background) → isLaunched = true. Runs once: a second caller
    /// (the Mac app's DEBUG Claude session start, beside the window's task) waits for the same run instead of starting
    /// another.
    public func onLaunch() async {
        if let launchRun { return await launchRun.value }
        let run = Task { await launch() }
        launchRun = run
        await run.value
    }

    private func launch() async {
        guard !isLaunched else { return }
        if activityPhase?() == .background { activity.enterBackground() }
        do { try paths.prepare() } catch { launchError = "Couldn't prepare storage: \(error.localizedDescription)" }
        // Sharing's folders, then its launch clean-up (scratch emptied, shared audio no copy names, the contested
        // counts reset), before any pass, fetch or transfer.
        if sharingUnavailable { launchError = "Couldn't open sharing's store. Sharing is off until Transcribe is opened again." }
        if sharingInMemoryOnly {
            launchError = "Couldn't save sharing's store on this device. Shared recordings are fetched again each time Transcribe opens."
        }
        if let sharingStore {
            do { try paths.prepareSharing() } catch { launchError = "Couldn't prepare sharing's folders: \(error.localizedDescription)" }
            sharingStore.launchCleanUp(paths: paths)
        }
        // Dictation audio left by a crash or a quit mid-dictation. This process cannot dictate before `isLaunched` (the
        // Mac's shortcuts wait for it); another running copy can, into the same folder, so then only old files go.
        // Asked once: the answer serves the dictation files and always-on's buffer alike.
        let otherCopy = otherCopyRunning()
        paths.clearDictationFiles(otherCopyRunning: otherCopy, now: Date())
        // Transcript files a Share or Export wrote last time (copies of text the user may since have deleted). Another
        // running copy shares the temporary folder and may be sharing right now, so then they wait for a later launch
        // (a deleted recording's files went with it anyway).
        if !otherCopy { TranscriptExport.removeAllTemporaryFiles() }
        // Always-on's rolling buffer survives a relaunch: repaired and pruned here, before anything can capture. A
        // seeded buffer (fake engine or UI tests) goes through the same repair and pruning as one left by a last run;
        // another copy's buffer is never touched.
        let alwaysOnOtherCopy = alwaysOnOtherCopy(otherCopyRunning: otherCopy)
        // The library seed (fake engine) first: it touches nothing always-on reads, and a long seeded buffer takes a
        // few seconds to write and prune, which otherwise showed an empty library meanwhile.
        if let seed = config.seed, let seeder {
            do { try seeder(seed, container.mainContext, self.paths, clock) } catch {
                launchError = "Seed \(seed.rawValue) failed: \(error)"
            }
        }
        if let minutes = config.alwaysOnBuffer, let alwaysOnSeeder, !alwaysOnOtherCopy {
            do { try alwaysOnSeeder(minutes, clock.now, paths.alwaysOnDirectory) } catch {
                launchError = "Always-on buffer seed failed: \(error)"
            }
        }
        alwaysOn.prepareOnLaunch(otherCopyRunning: alwaysOnOtherCopy)
        // Builds before bundling downloaded ~704 MB of models into Models/; they now ship in the app.
        let paths = self.paths
        Task.detached(priority: .utility) { paths.removeLegacyModels() }
        do { _ = try store.stampCaptureChannels() } catch { launchError = "Capture channel stamping failed: \(error)" }
        // A download moved into Audio/ just before a crash: point its row at it before the sweep sees the file.
        do { try store.adoptStrayDownloads() } catch { launchError = "Adopting downloaded audio failed: \(error)" }
        // Audio files no row names (a delete synced from another device after a crash, say), older than an hour.
        _ = try? store.sweepOrphanAudio(minimumAge: 3_600, now: Date())
        sync?.audio?.prepareOnLaunch()
        await models.refresh()
        await coordinator.recoverOnLaunch()
        let launchedInBackground = activity.inBackground
        await alwaysOn.launched(inBackground: launchedInBackground)
        // iPhone: the app came to the front while always-on armed (`launched` awaits the microphone permission), and
        // `onPhase(.active)` leaves always-on alone until `isLaunched`: tell it now, so it arms and drops the
        // "Always-on is off" notice of a background launch.
        if launchedInBackground, !activity.inBackground { alwaysOn.appPhase(.active) }
        // What this device can do about summaries goes into the device record before its launch write.
        summaries?.refreshCapability(force: true)
        heartbeat.noteLaunch()
        if settings.syncEnabled, let sync { syncLaunch = Task { await sync.start() } }
        // What others share: a fetch (only with sync on, a sender, or an accept), and the downloads left waiting; the
        // check while in front starts now when the app is in front (an activation during launch came too early).
        sharedWithMe?.launched()
        if !config.uiTesting, !activity.inBackground { sharedWithMe?.setForeground(true) }
        let models = self.models
        Task { await models.prepareIfInstalled() }
        isLaunched = true
        summaries?.launched()
    }

    /// background: sync leaves the front, recorder.appDidEnterBackground; active: sync comes to the front (it fetches
    /// now and then every couple of minutes, in case an iCloud push was missed), models.prepareIfInstalled + recorder
    /// foreground. The Mac also follows the app becoming and resigning active (`syncForeground`).
    /// On the iPhone (`activityPhase` set) `activity` follows first (`followActivity`), before anything else and
    /// before the launch check, so a trip to the background during launch is never missed; a prepare still running
    /// on return gets a new short background task.
    public func onPhase(_ phase: AppPhase) async {
        followActivity(phase)
        switch phase {
        case .background:
            noteBackgroundForModels()
            sync?.setForeground(false)
            if !config.uiTesting { sharedWithMe?.setForeground(false) }
            summaries?.appPhase(.background)
            alwaysOn.appPhase(.background)
            await recorder.appDidEnterBackground()
        case .active:
            if !config.uiTesting { sync?.setForeground(true) }
            if activityPhase != nil { await models.appBecameActive() }
            guard isLaunched else { return }
            heartbeat.noteForeground()
            if !config.uiTesting { sharedWithMe?.setForeground(true) }
            summaries?.appPhase(.active)
            alwaysOn.appPhase(.active)
            await models.prepareIfInstalled()
            await recorder.appWillEnterForeground()
        case .inactive:
            break
        }
    }

    /// A handheld went to the background: `away` is written and sent at once when another device may wait on it (D8),
    /// inside a short background task (best effort). Nothing on the Mac.
    private func noteBackgroundForModels() {
        guard let send = heartbeat.noteBackground() else { return }
        let bridge = background
        Task {
            let token = await bridge.beginShortTask(name: "Device record", onExpire: {})
            await send.value
            if let token { await bridge.end(token, success: true) }
        }
    }

    /// iPhone only (`activityPhase` set): moves `activity` to `phase` now. The app calls it synchronously in its
    /// scene-phase handler, before the `onPhase` task it spawns, so a prepare stage that ends in that gap is judged
    /// by the new state. Repeating it (`onPhase` calls it again) changes nothing. Does nothing on the Mac.
    public func followActivity(_ phase: AppPhase) {
        guard activityPhase != nil else { return }
        switch phase {
        case .background: activity.enterBackground()
        case .active: activity.becomeActive()
        case .inactive: break
        }
    }

    /// The Mac app became (true) or resigned (false) active. Becoming active fetches at once (and writes the device
    /// record when it is over 15 minutes old); the 60 s check runs whenever sync runs (`pollsWhileRunning`), so
    /// resigning changes only audio's foreground state.
    public func syncForeground(_ active: Bool) {
        summaries?.appIsActive = active
        if active, isLaunched {
            heartbeat.noteForeground()
            summaries?.pump()
        }
        guard !config.uiTesting else { return }
        sync?.setForeground(active)
        if isLaunched || !active { sharedWithMe?.setForeground(active) }
    }

    /// The Mac: follows the app becoming (`becameActive`) and resigning (`resignedActive`) active through
    /// `syncForeground`, whichever windows are open. Called once, from `App.init`, not from a window: with the main
    /// window closed and Settings or the recording window open, a window's observers are gone and the scene phase
    /// only moves to `.inactive`, so sync would think Transcribe was still in front and its 60 s check would pump
    /// audio behind other apps (M06 review). A second call adds nothing. The names are AppKit's
    /// `NSApplication.didBecomeActiveNotification` and `didResignActiveNotification`, passed in by the app (the kit
    /// does not import AppKit); AppKit posts them on the main thread.
    public func followAppActivation(center: NotificationCenter = .default, becameActive: Notification.Name,
                                    resignedActive: Notification.Name) {
        guard activationObservers.isEmpty else { return }
        for (name, active) in [(becameActive, true), (resignedActive, false)] {
            activationObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncForeground(active) }
            })
        }
    }

    /// The Mac: follows sleep (`willSleep`: `away`, written and sent at once, best effort) and wake (`didWake`: `away`
    /// cleared) for the model report (D8), whichever windows are open. Called once, from `App.init`; a second call adds
    /// nothing. The names are AppKit's `NSWorkspace.willSleepNotification` and `didWakeNotification`, posted on
    /// `NSWorkspace.shared.notificationCenter`, passed in by the app (the kit does not import AppKit).
    public func followSystemSleep(center: NotificationCenter, willSleep: Notification.Name, didWake: Notification.Name) {
        guard sleepObservers.isEmpty else { return }
        sleepObservers.append(center.addObserver(forName: willSleep, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.heartbeat.noteSleep() }
        })
        sleepObservers.append(center.addObserver(forName: didWake, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.heartbeat.noteWake() }
        })
    }

    /// How long the Mac's quit waits for the `away` send (`prepareToQuit`).
    public static let quitSendLimit: Duration = .seconds(3)

    /// The Mac is quitting (`applicationShouldTerminate`): `away` is written and sent at once (D8). Returns a task that
    /// ends when the send has ended or `quitSendLimit` has passed, whichever comes first, for the app to answer
    /// `.terminateLater` and reply after it; nil when nothing was written (quit at once).
    public func prepareToQuit() -> Task<Void, Never>? {
        guard let send = heartbeat.noteQuit() else { return nil }
        return Task { await Self.wait(for: send, atMost: Self.quitSendLimit) }
    }

    /// Waits for `task` to end, but no longer than `limit`.
    nonisolated static func wait(for task: Task<Void, Never>, atMost limit: Duration) async {
        let once = OnceFlag()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let finish: @Sendable () -> Void = { if once.claim() { done.resume() } }
            Task {
                await task.value
                finish()
            }
            Task {
                try? await Task.sleep(for: limit)
                finish()
            }
        }
    }

    /// Registers for iCloud pushes whenever "Sync with iCloud" is on or someone shares with this account
    /// (`wantsPushes`): now when it holds, and each time it comes to hold later, whichever windows are open (the
    /// Mac's main window may never appear). Nothing registers while it does not, without a sync or recipient
    /// coordinator, or in UI tests. Called once, by the Mac app, after launch has begun.
    public func followSyncSwitchForPushes(register: @escaping @MainActor () -> Void) {
        guard pushRegistration == nil, sync != nil || sharedWithMe != nil, !config.uiTesting else { return }
        let registration = PushRegistration(wanted: { [weak self] in self?.wantsPushes ?? false }, register: register)
        pushRegistration = registration
        registration.start()
    }

    /// iCloud pushes are wanted: "Sync with iCloud" is on, or the visible account has a sender (`sharing.md`
    /// "Decisions: transport, pushes, wiring": registration while sync is on or the recipient has senders).
    public var wantsPushes: Bool { settings.syncEnabled || (sharedWithMe?.hasSenders ?? false) }

    /// An iCloud push, routed by database (`CloudPushRouter`): the private database syncs the library, the shared
    /// database fetches what others share, an unknown one does both.
    public func pushReceived(_ target: PushTarget) async {
        if target.includesShared { sharedWithMe?.remoteChangeNotified() }
        if target.includesLibrary { await sync?.remoteChangeNotified() }
    }
}

/// Calls `register` whenever `wanted` holds: at `start` if it does, then at every change to true. It follows what
/// `wanted` reads (the sync switch, the recipient's senders) with `withObservationTracking`, so it needs no view or
/// window.
@MainActor final class PushRegistration {
    private let wanted: @MainActor () -> Bool
    private let register: @MainActor () -> Void
    private var wasOn = false
    private var started = false

    init(wanted: @escaping @MainActor () -> Bool, register: @escaping @MainActor () -> Void) {
        self.wanted = wanted
        self.register = register
    }

    convenience init(settings: AppSettings, register: @escaping @MainActor () -> Void) {
        self.init(wanted: { settings.syncEnabled }, register: register)
    }

    func start() {
        guard !started else { return }
        started = true
        follow()
    }

    private func follow() {
        let on = withObservationTracking { wanted() } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        if on, !wasOn { register() }
        wasOn = on
    }
}

/// True for the first caller of `claim()` only.
final class OnceFlag: Sendable {
    private let claimed = Mutex(false)
    func claim() -> Bool {
        claimed.withLock { taken in
            defer { taken = true }
            return !taken
        }
    }
}

/// Lets `ModelManager.onReady` reach the recorder, which is made after it.
@MainActor private final class RecorderBox {
    weak var recorder: RecorderController?
}

/// Lets `ModelManager.onReady` reach the summary jobs, which are made after it.
@MainActor private final class SummariesBox {
    weak var summaries: SummaryJobs?
}

/// Lets always-on's other-copy check reach the environment, which is not finished when the controller is made.
@MainActor private final class OtherCopyBox {
    var check: @MainActor () -> Bool = { false }
}

/// Always-on's conditions in a fake-engine or UI-test run given none: never Low Power Mode, never hot, free space
/// unknown (so storage never pauses), whatever the device is doing. The condition fact the run names
/// (`TRANSCRIBE_ALWAYS_ON_FACT` `lowPower`, `hot` or `storage`) comes true `factAfter` seconds after it is made: Low Power
/// Mode on, `.serious` heat, or 500 MB free, as `FakeAlwaysOnConditions` plays them.
final class TestRunAlwaysOnConditions: AlwaysOnConditions, Sendable {
    /// As `FakeAlwaysOnCapture.factAfter`: a fact plays 1 s in.
    static let factAfter: TimeInterval = 1
    /// What the `storage` fact leaves free: under always-on's 1 GB floor.
    static let storageFactFree: Int64 = 500_000_000

    private struct State {
        var lowPower = false
        var thermal = ThermalLevel.nominal
        var free: Int64?
        var onChange: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())

    init(fact: String?, after seconds: TimeInterval = TestRunAlwaysOnConditions.factAfter) {
        guard let fact, ["lowPower", "hot", "storage"].contains(fact) else { return }
        Task { [self] in
            try? await Task.sleep(for: .milliseconds(Int64(seconds * 1000)))
            let handler = state.withLock { s -> (@Sendable () -> Void)? in
                switch fact {
                case "lowPower": s.lowPower = true
                case "hot": s.thermal = .serious
                default: s.free = Self.storageFactFree
                }
                return s.onChange
            }
            handler?()
        }
    }

    var lowPower: Bool { state.withLock { $0.lowPower } }
    var thermal: ThermalLevel { state.withLock { $0.thermal } }
    func freeBytes(at url: URL) -> Int64? { state.withLock { $0.free } }
    func setOnChange(_ handler: @escaping @Sendable () -> Void) { state.withLock { $0.onChange = handler } }
}
