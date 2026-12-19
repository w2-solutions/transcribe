import Foundation
import TranscribeCore

// The Now card (redesign of 2026-12-16, `home-timeline.md` "The Now card"; board A2-Now-states): one place for what is
// live or waiting at the top of home. At most one main state and at most one notice line; nothing when neither
// applies. It replaces the always-on pill and sidebar chip, the old Library's status capsule, the "Audio now syncs with
// iCloud" card, the Mac's update chip, "Mac audio needs a one-time OK" and "Shortcuts need permission".
//
// Everything that decides what the card shows is here (`NowCard.resolve`), with its wording (`NowCardState`'s and
// `NowCardNotice`'s copy, `NowCardSave`), so the view only draws it. Built by tranche 1.2 (`NowCardTests`).

/// The card's main state, the first that applies (the table's order).
public enum NowCardState: Equatable, Sendable {
    /// A recording runs with its screen minimised: elapsed seconds; `alwaysOnPaused` when always-on is on (the
    /// recording pauses it); `paused` when the recording itself is paused; `sources` names what it records (the Mac's
    /// detail line; the iPhone records the microphone only and names no source).
    case recording(elapsed: TimeInterval, alwaysOnPaused: Bool, paused: Bool, sources: CaptureSources)
    /// Always-on's Keep going: the seconds kept so far.
    case keepGoing(keptSeconds: TimeInterval)
    /// Always-on is listening: whole minutes kept in the buffer (0 under a minute, 60 once full) and the Save pills
    /// for it (`NowCard.saves(_:)`).
    case listening(minutes: Int, saves: [NowCardSave])
    /// Always-on is on and not listening: the one line the grey card shows. Paused and waiting for the user use the
    /// existing `AlwaysOnCopy.status` text ("Paused · Low Power Mode", "Paused · open Transcribe to listen"); starting
    /// says "Always-on is starting…", and unavailable the existing `AlwaysOnCopy.unavailableFootnote`. The whole card
    /// opens the always-on panel.
    case alwaysOnPaused(reason: String)
    /// The speech models are getting ready (only with recordings in the library): 0…1, nil with no figure yet. At 1
    /// the card says "Ready on this iPhone" for the moment before it goes.
    case settingUp(progress: Double?)
    /// The speech models couldn't load (only with recordings in the library): the existing failure detail.
    case setupFailed(detail: String)
    case importing

    /// The `home.nowCard` accessibility value: recording | keepGoing | listening | paused | settingUp | setupFailed |
    /// importing.
    public var accessibilityValue: String {
        switch self {
        case .recording: "recording"
        case .keepGoing: "keepGoing"
        case .listening: "listening"
        case .alwaysOnPaused: "paused"
        case .settingUp: "settingUp"
        case .setupFailed: "setupFailed"
        case .importing: "importing"
        }
    }

    /// The main state alone (`NowCard.resolve(_:).main`).
    public static func resolve(_ input: NowCard.Input) -> NowCardState? {
        NowCard.resolve(input).main
    }
}

/// The card's notice line, the first that applies (under the main state, or alone in a white card).
public enum NowCardNotice: Equatable, Sendable {
    /// "iCloud needs a decision".
    case iCloudDecision
    /// "iCloud sync paused".
    case syncPaused
    /// "Audio now syncs with iCloud", with Turn Off and OK (once per device).
    case audioSyncIntro
    /// Mac only: "Update available · 0.8.1".
    case updateAvailable(version: String)
    /// Mac only: "Mac audio needs a one-time OK".
    case macAudioNeedsOK
    /// Mac only: "Shortcuts need permission".
    case shortcutsNeedPermission

    /// The `home.nowCard.notice` accessibility value: syncQuestion | syncPaused | audioSyncIntro | update | macAudioOK |
    /// shortcuts.
    public var accessibilityValue: String {
        switch self {
        case .iCloudDecision: "syncQuestion"
        case .syncPaused: "syncPaused"
        case .audioSyncIntro: "audioSyncIntro"
        case .updateAvailable: "update"
        case .macAudioNeedsOK: "macAudioOK"
        case .shortcutsNeedPermission: "shortcuts"
        }
    }
}

/// A button inside the main state.
public enum NowCardAction: Equatable, Sendable {
    /// Listening: the 44 pt round "Always-on options" button (`home.nowCard.options`), which opens the panel.
    case options
    /// Keep going: "Stop and save" (`home.nowCard.stopAndSave`): `AlwaysOnController.setKeepGoing(false)`, which saves
    /// what it kept and stays listening.
    case stopAndSave
    /// Setup failed: "Try Again" (`home.nowCard.tryAgain`): `ModelManager.retry()`.
    case tryAgain
}

/// Where a tap on the whole card (main state) or on the notice line goes.
public enum NowCardTarget: Equatable, Sendable {
    /// The recording screen (iPhone: `router.isRecordingPresented`; Mac: the recording window).
    case recording
    /// The always-on panel (iPhone: the sheet; Mac: the popover).
    case alwaysOnPanel
    /// The iCloud decision sheet (`SyncQuestionSheet`).
    case syncDecision
    /// Settings → iCloud.
    case iCloudSettings
    /// Sparkle's update window (`AppUpdater.checkForUpdates()`).
    case updateWindow
    /// The Mac audio explainer, recording nothing (`MacRecordingStarter.explainWithoutRecording()`).
    case macAudioExplainer
    /// Settings → Shortcuts (`MacShortcuts.showShortcutSettings()`).
    case shortcutSettings
    /// The setup sheet: the full setup progress (`ModelsCard`), with how many recordings wait for it; it closes itself
    /// once setup is ready.
    case setupStatus
}

/// One "Save the last" pill of the listening card: "5 min", "15 min", "All 48".
public struct NowCardSave: Equatable, Sendable, Hashable, Identifiable {
    /// Which pill, in the card's order; the raw value is the last part of its id (`home.nowCard.save5`, `.save15`,
    /// `.saveAll`).
    public enum Slot: String, Sendable, Hashable, CaseIterable {
        case five = "save5"
        case fifteen = "save15"
        case all = "saveAll"
    }

    /// What `AlwaysOnController.save(_:)` saves: the same choice the panel's button would make.
    public var choice: SaveChoiceValue
    public var slot: Slot

    public init(choice: SaveChoiceValue, slot: Slot) {
        self.choice = choice; self.slot = slot
    }

    public var id: Slot { slot }

    /// "5 min", "15 min", "All 48" (a full buffer's last hour is everything kept: "All 60").
    public var title: String {
        switch slot {
        case .five, .fifteen: "\(choice.minutes) min"
        // The Mac's longer window can keep more than an hour: "All 14 h".
        case .all: choice.minutes > 60 ? "All \(AlwaysOnCopy.longSpan(Double(choice.minutes) * 60))" : "All \(choice.minutes)"
        }
    }

    /// "Save the last 5 minutes", "Save all 48 minutes", "Save the last hour".
    public var accessibilityLabel: String {
        switch slot {
        case .five, .fifteen: return "Save the last \(choice.minutes) minutes"
        case .all:
            if !choice.all, choice.minutes == 60 { return "Save the last hour" }
            return choice.minutes == 1 ? "Save all 1 minute" : "Save all \(choice.minutes) minutes"
        }
    }
}

/// What the Now card shows: at most one main state and one notice. `isEmpty`: the card is absent.
public struct NowCard: Equatable, Sendable {
    public var main: NowCardState?
    public var notice: NowCardNotice?
    /// A save from always-on (or Keep going's) is being written: the Save pills and Stop and save are disabled and the
    /// detail line reads "Saving…", as in the panel.
    public var isSaving: Bool
    /// For the wording ("this iPhone", "this Mac").
    public var platform: DevicePlatform

    public init(main: NowCardState? = nil, notice: NowCardNotice? = nil, isSaving: Bool = false,
                platform: DevicePlatform = .current) {
        self.main = main; self.notice = notice; self.isSaving = isSaving; self.platform = platform
    }

    public var isEmpty: Bool { main == nil && notice == nil }

    /// The `home.nowCard` value: the main state's, "notice" when the notice shows alone, nil when the card is absent.
    public var accessibilityValue: String? {
        if let main { return main.accessibilityValue }
        return notice == nil ? nil : "notice"
    }

    // MARK: The main state's wording, with this card's platform and saving

    public var title: String? { main?.title(platform: platform) }

    /// The second line; "Saving…" while a save is written (listening and Keep going).
    public var detail: String? {
        guard let main else { return nil }
        if isSaving, main.isAlwaysOnLive { return AlwaysOnCopy.saving }
        return main.detail(platform: platform)
    }

    /// The Save pills and Stop and save accept a tap.
    public var savesEnabled: Bool { !isSaving }

    public var accessibilityLabel: String? { main?.accessibilityLabel(platform: platform) }

    /// Everything `resolve` reads, as plain values (the view fills it from the environment; `readAlwaysOn` and
    /// `readSetup` fill those parts from their controllers).
    public struct Input: Equatable, Sendable {
        public var platform: DevicePlatform
        public var libraryIsEmpty: Bool
        /// A recording runs (`RecorderController.isActive`), whether or not its screen is up. While one runs the Mac's
        /// update and Mac audio notices hide, as their sidebar lines did.
        public var recordingActive: Bool
        /// A recording runs with its screen minimised (iPhone: the recording sheet is down), and its elapsed seconds.
        public var recordingMinimised: Bool
        public var recordingElapsed: TimeInterval
        /// The recording is paused (`RecorderController.State.paused`).
        public var recordingPaused: Bool
        /// What the recording captures (`RecorderController.sources`).
        public var recordingSources: CaptureSources
        /// The always-on setting (`settings.alwaysOn`).
        public var alwaysOnOn: Bool
        /// `AlwaysOnController.status`.
        public var alwaysOnStatus: AlwaysOnStatus
        /// Keep going's kept seconds; nil while Keep going is off.
        public var keepGoingSeconds: TimeInterval?
        /// How far back the rolling buffer reaches (`AlwaysOnController.bufferedSeconds`, at most the window: an hour, or the Mac's "Keep sound for").
        public var bufferedSeconds: TimeInterval
        /// The save buttons for the buffer as it is now (`AlwaysOnController.saveChoiceValues`; none: nothing to save
        /// yet).
        public var saveChoices: [SaveChoiceValue]
        /// A save is being written (`AlwaysOnController.isSaving`).
        public var alwaysOnSaving: Bool
        /// Setup is under way and its card is revealed (`isLaunched && models.setupCard != .hidden`).
        public var settingUp: Bool
        /// 0…1 (`models.setupSnapshot(at:).fraction`); nil with no figure yet.
        public var setupProgress: Double?
        /// The failure detail when the speech models couldn't load; nil when they did not fail. Empty reads as the
        /// standard "The speech models couldn't load. Try again."
        public var setupFailureDetail: String?
        public var isImporting: Bool
        /// Sync's status asks a question (`SyncQuestion(status) != nil`, sync on).
        public var hasSyncQuestion: Bool
        /// Sync is on and paused (`status.isPaused`).
        public var syncPaused: Bool
        /// `AudioSync.introPending`.
        public var audioSyncIntroDue: Bool
        /// Mac only: the update the user has not installed or skipped (`AppUpdater.pendingVersion`).
        public var updateVersion: String?
        /// Mac only: `env.macAudioAvailable && settings.macAudioNeedsOK`.
        public var macAudioNeedsOK: Bool
        /// Mac only: `MacShortcuts.showsPermissionNote`.
        public var shortcutsNeedPermission: Bool

        public init(platform: DevicePlatform = .current, libraryIsEmpty: Bool = true, recordingActive: Bool = false,
                    recordingMinimised: Bool = false, recordingElapsed: TimeInterval = 0, recordingPaused: Bool = false,
                    recordingSources: CaptureSources = .microphone, alwaysOnOn: Bool = false,
                    alwaysOnStatus: AlwaysOnStatus = .off, keepGoingSeconds: TimeInterval? = nil,
                    bufferedSeconds: TimeInterval = 0, saveChoices: [SaveChoiceValue] = [],
                    alwaysOnSaving: Bool = false, settingUp: Bool = false, setupProgress: Double? = nil,
                    setupFailureDetail: String? = nil, isImporting: Bool = false, hasSyncQuestion: Bool = false,
                    syncPaused: Bool = false, audioSyncIntroDue: Bool = false, updateVersion: String? = nil,
                    macAudioNeedsOK: Bool = false, shortcutsNeedPermission: Bool = false) {
            self.platform = platform; self.libraryIsEmpty = libraryIsEmpty; self.recordingActive = recordingActive
            self.recordingMinimised = recordingMinimised; self.recordingElapsed = recordingElapsed
            self.recordingPaused = recordingPaused; self.recordingSources = recordingSources
            self.alwaysOnOn = alwaysOnOn; self.alwaysOnStatus = alwaysOnStatus
            self.keepGoingSeconds = keepGoingSeconds; self.bufferedSeconds = bufferedSeconds
            self.saveChoices = saveChoices; self.alwaysOnSaving = alwaysOnSaving
            self.settingUp = settingUp; self.setupProgress = setupProgress
            self.setupFailureDetail = setupFailureDetail; self.isImporting = isImporting
            self.hasSyncQuestion = hasSyncQuestion; self.syncPaused = syncPaused
            self.audioSyncIntroDue = audioSyncIntroDue; self.updateVersion = updateVersion
            self.macAudioNeedsOK = macAudioNeedsOK; self.shortcutsNeedPermission = shortcutsNeedPermission
        }

        /// Fills the always-on part from the controller. `enabled` is `settings.alwaysOn`.
        @MainActor public mutating func readAlwaysOn(_ alwaysOn: AlwaysOnController, enabled: Bool) {
            alwaysOnOn = enabled
            alwaysOnStatus = alwaysOn.status
            keepGoingSeconds = alwaysOn.keepGoingFrom == nil ? nil : alwaysOn.keptSeconds
            bufferedSeconds = alwaysOn.bufferedSeconds
            saveChoices = alwaysOn.saveChoiceValues
            alwaysOnSaving = alwaysOn.isSaving
        }

        /// Fills the setup part from the model manager, as the Library's status slot read it. Call again on the
        /// view's own timer for the progress (the manager never ticks).
        @MainActor public mutating func readSetup(_ models: ModelManager, isLaunched: Bool) {
            settingUp = isLaunched && models.setupCard != .hidden
            if settingUp {
                let fraction = models.setupSnapshot(at: models.uptime()).fraction
                setupProgress = fraction > 0 ? fraction : nil
            } else {
                setupProgress = nil
            }
            setupFailureDetail = models.hasFailed ? (models.failureText ?? ModelManager.Copy.loadFailed) : nil
        }
    }

    /// The card for `input`. Pure.
    ///
    /// Main state, the first that applies:
    ///  1. a minimised recording;
    ///  2. always-on, while its setting is on: Keep going, listening, or the grey card (paused, waiting for the user,
    ///     starting, unavailable). It wins over setup: what the user can act on comes first;
    ///  3. setup failed, then setting up, both only with recordings in the library (an empty library shows the full
    ///     setup card instead);
    ///  4. importing.
    ///
    /// Notice, the first that applies: iCloud needs a decision, iCloud sync paused, Audio now syncs with iCloud; then,
    /// Mac only, Update available and Mac audio needs a one-time OK (both hidden while a recording runs), Shortcuts need
    /// permission.
    public static func resolve(_ input: Input) -> NowCard {
        NowCard(main: mainState(input), notice: notice(input),
                isSaving: input.alwaysOnOn && input.alwaysOnSaving, platform: input.platform)
    }

    static func mainState(_ i: Input) -> NowCardState? {
        if i.recordingMinimised {
            return .recording(elapsed: Swift.max(0, i.recordingElapsed),
                              alwaysOnPaused: i.alwaysOnOn && !i.alwaysOnStatus.isUnavailable,
                              paused: i.recordingPaused, sources: i.recordingSources)
        }
        if let alwaysOn = alwaysOnState(i) { return alwaysOn }
        if !i.libraryIsEmpty {
            if let detail = i.setupFailureDetail {
                return .setupFailed(detail: detail.isEmpty ? ModelManager.Copy.loadFailed : detail)
            }
            if i.settingUp {
                let progress: Double? = i.setupProgress.flatMap { (p: Double) -> Double? in
                    p.isFinite ? Swift.min(1, Swift.max(0, p)) : nil
                }
                return .settingUp(progress: progress)
            }
        }
        if i.isImporting { return .importing }
        return nil
    }

    static func alwaysOnState(_ i: Input) -> NowCardState? {
        guard i.alwaysOnOn else { return nil }
        switch i.alwaysOnStatus {
        case .listening:
            if let kept = i.keepGoingSeconds { return .keepGoing(keptSeconds: Swift.max(0, kept)) }
            return .listening(minutes: keptMinutes(bufferedSeconds: i.bufferedSeconds, choices: i.saveChoices),
                              saves: saves(i.saveChoices))
        case .paused, .needsYou:
            return .alwaysOnPaused(reason: AlwaysOnCopy.status(
                i.alwaysOnStatus, keepGoing: i.keepGoingSeconds != nil, keptSeconds: i.keepGoingSeconds ?? 0,
                bufferedSeconds: i.bufferedSeconds, platform: i.platform))
        case .unavailable(let why):
            return .alwaysOnPaused(reason: AlwaysOnCopy.unavailableFootnote(why, platform: i.platform))
        case .starting, .off:
            // Off with the setting on is the moment before the controller catches up with it.
            return .alwaysOnPaused(reason: NowCardCopy.alwaysOnStarting)
        }
    }

    static func notice(_ i: Input) -> NowCardNotice? {
        if i.hasSyncQuestion { return .iCloudDecision }
        if i.syncPaused { return .syncPaused }
        if i.audioSyncIntroDue { return .audioSyncIntro }
        guard i.platform == .mac else { return nil }
        let recording = i.recordingActive || i.recordingMinimised
        if !recording, let version = i.updateVersion, !version.isEmpty { return .updateAvailable(version: version) }
        if !recording, i.macAudioNeedsOK { return .macAudioNeedsOK }
        if i.shortcutsNeedPermission { return .shortcutsNeedPermission }
        return nil
    }

    // MARK: Always-on numbers

    /// The whole minutes the listening card names: All's N when the buttons have one, so "Last 48 min kept" and
    /// "All 48" agree; 60 once the buffer is full (its buttons end with the last hour); else the buffer's reach to the
    /// nearest minute, at most 60, and 0 under a minute.
    public static func keptMinutes(bufferedSeconds: TimeInterval, choices: [SaveChoiceValue]) -> Int {
        if let all = choices.first(where: \.all) { return Swift.max(1, all.minutes) }
        if choices.contains(SaveChoiceValue.last(60)) { return 60 }
        guard bufferedSeconds.isFinite, bufferedSeconds >= 60 else { return 0 }
        return Swift.min(60, Int((bufferedSeconds / 60).rounded()))
    }

    /// The "Save the last" pills for the buffer's save choices (`SaveChoices.resolve`, which offers 5 min only from
    /// 5 min kept and 15 min only from 15): 5 min and 15 min when offered and shorter than everything kept (at exactly
    /// 5 min kept, "5 min" and "All 5" would save the same), then the pill for everything kept, which always shows when
    /// there is anything to save: "All N", or "All 60" for a full buffer's last hour. No choices (under 3 s heard): no
    /// pills.
    public static func saves(_ choices: [SaveChoiceValue]) -> [NowCardSave] {
        let lastHour = SaveChoiceValue.last(60)
        var everything: SaveChoiceValue? = choices.first(where: \.all)
        if everything == nil, choices.contains(lastHour) { everything = lastHour }
        let shorter: [(Int, NowCardSave.Slot)] = [(5, .five), (15, .fifteen)]
        var pills: [NowCardSave] = []
        for (minutes, slot) in shorter {
            guard choices.contains(SaveChoiceValue.last(minutes)) else { continue }
            if let everything, minutes >= everything.minutes { continue }
            pills.append(NowCardSave(choice: .last(minutes), slot: slot))
        }
        if let everything { pills.append(NowCardSave(choice: everything, slot: .all)) }
        return pills
    }
}

/// The Now card's own wording. Strings that already exist elsewhere are used from there (`AlwaysOnCopy`, `DeviceCopy`,
/// `SyncCopy`, `UpdateCopy`, `RecordingSourceCopy`, `ShortcutCopy`).
public enum NowCardCopy {
    public static let recording = "Recording"
    public static let recordingPaused = "Recording paused"
    public static let alwaysOnPausedByRecording = "Always-on is paused"
    public static let keepGoing = "Keep going"
    public static let listening = "Listening"
    public static let saveTheLast = "Save the last"
    public static let options = "Always-on options"
    public static let stopAndSave = "Stop and save"
    public static let alwaysOnStarting = "Always-on is starting…"
    public static let setupFailed = "Speech models couldn't load"
    public static let tryAgain = "Try Again"
    public static let importing = "Importing audio…"
    public static let iCloudDecision = "iCloud needs a decision"
    public static let syncPaused = "iCloud sync paused"
    public static let seeWhatsNew = "See what's new"

    /// "Last 48 min kept on this iPhone", "Last 1 h kept on this Mac", "Under 1 min kept on this iPhone".
    public static func listeningDetail(minutes: Int, platform: DevicePlatform) -> String {
        let place = "kept on this \(platform.noun)"
        guard minutes >= 1 else { return "Under 1 min \(place)" }
        return "Last \(AlwaysOnCopy.span(TimeInterval(minutes) * 60)) \(place)"
    }

    /// "1 h 12 min kept", "Under 1 min kept".
    public static func keptDetail(seconds: TimeInterval) -> String {
        seconds < 60 ? "Under 1 min kept" : "\(AlwaysOnCopy.span(seconds)) kept"
    }

    /// "48 minutes", "1 hour", "1 hour 12 minutes" (whole minutes, for VoiceOver).
    static func spokenMinutes(_ minutes: Int) -> String {
        DisplayFormat.spokenDuration(TimeInterval(Swift.max(0, minutes)) * 60)
    }
}

extension NowCardState {
    /// Listening and Keep going: the states a save can be written from on the card.
    var isAlwaysOnLive: Bool {
        switch self {
        case .listening, .keepGoing: true
        default: false
        }
    }

    /// The first line: "Recording", "Keep going", "Listening", the grey card's one line, "Getting ready on this iPhone"
    /// ("Ready on this iPhone" once at 100%), "Speech models couldn't load", "Importing audio…".
    public func title(platform: DevicePlatform) -> String {
        switch self {
        case .recording(_, _, let paused, _): paused ? NowCardCopy.recordingPaused : NowCardCopy.recording
        case .keepGoing: NowCardCopy.keepGoing
        case .listening: NowCardCopy.listening
        case .alwaysOnPaused(let reason): reason
        case .settingUp(let progress):
            (progress ?? 0) >= 1 ? DeviceCopy(platform: platform).setupReadyHeadline
                : DeviceCopy(platform: platform).setupHeadline
        case .setupFailed: NowCardCopy.setupFailed
        case .importing: NowCardCopy.importing
        }
    }

    /// The second line, where the state has one: "Always-on is paused" or the Mac's source under Recording ("Microphone
    /// and Mac audio"; the iPhone names none), "1 h 12 min kept", "Last 48 min kept on this iPhone", "You can record
    /// now. Recordings are processed when setup finishes.", the setup failure's detail. Use `NowCard.detail` for
    /// "Saving…".
    public func detail(platform: DevicePlatform) -> String? {
        switch self {
        case .recording(_, let alwaysOnPaused, _, let sources):
            if alwaysOnPaused { return NowCardCopy.alwaysOnPausedByRecording }
            return platform == .mac ? RecordingSourceCopy.title(sources) : nil
        case .keepGoing(let kept): return NowCardCopy.keptDetail(seconds: kept)
        case .listening(let minutes, _): return NowCardCopy.listeningDetail(minutes: minutes, platform: platform)
        case .alwaysOnPaused: return nil
        case .settingUp(let progress):
            return (progress ?? 0) >= 1 ? nil : DeviceCopy(platform: platform).setupRecordNow
        case .setupFailed(let detail): return detail
        case .importing: return nil
        }
    }

    /// The figure at the right: the recording's elapsed time ("12:04", "1:02:03") or the setup's percent ("60%",
    /// rounded down; none without a figure or once ready).
    public var trailing: String? {
        switch self {
        case .recording(let elapsed, _, _, _): return DisplayFormat.duration(elapsed)
        case .settingUp(let progress?) where progress < 1:
            return "\(Int((progress * 100).rounded(.down)))%"
        default: return nil
        }
    }

    /// Setting up: the 4 pt bar's fraction (0 while there is no figure yet).
    public var progress: Double? {
        if case .settingUp(let progress) = self { return progress ?? 0 }
        return nil
    }

    /// Listening's "Save the last" pills; none in any other state.
    public var saves: [NowCardSave] {
        if case .listening(_, let saves) = self { return saves }
        return []
    }

    /// The button inside the state, if any.
    public var action: NowCardAction? {
        switch self {
        case .listening: .options
        case .keepGoing: .stopAndSave
        case .setupFailed: .tryAgain
        case .recording, .alwaysOnPaused, .settingUp, .importing: nil
        }
    }

    /// The action's title ("Always-on options" is the round button's accessibility label).
    public var actionTitle: String? {
        switch action {
        case .options?: NowCardCopy.options
        case .stopAndSave?: NowCardCopy.stopAndSave
        case .tryAgain?: NowCardCopy.tryAgain
        case nil: nil
        }
    }

    /// Where a tap on the whole card goes: the recording screen, the always-on panel (Keep going and the grey card;
    /// the listening card opens it from its options button instead), or the setup sheet. A failed setup (its Try Again
    /// is the button) and importing are not buttons.
    public var target: NowCardTarget? {
        switch self {
        case .recording: .recording
        case .keepGoing, .alwaysOnPaused: .alwaysOnPanel
        case .settingUp: .setupStatus
        case .listening, .setupFailed, .importing: nil
        }
    }

    /// The leading SF Symbol; nil where the card shows none (setting up) or a spinner (importing).
    public var symbol: String? {
        switch self {
        case .recording: "waveform"
        case .keepGoing, .listening, .alwaysOnPaused: "ear"
        case .setupFailed: "exclamationmark.triangle"
        case .settingUp, .importing: nil
        }
    }

    /// What VoiceOver reads for the card: "Recording, 12 minutes 4 seconds. Always-on is paused.", "Always-on is
    /// listening. Last 48 minutes kept on this iPhone.", "Keep going is on. 1 hour 12 minutes kept.", "Always-on.
    /// Paused · Low Power Mode", "Getting ready on this iPhone, 60%".
    public func accessibilityLabel(platform: DevicePlatform) -> String {
        switch self {
        case .recording(let elapsed, _, let paused, _):
            let head = "\(paused ? NowCardCopy.recordingPaused : NowCardCopy.recording), \(DisplayFormat.spokenDuration(elapsed))."
            return detail(platform: platform).map { "\(head) \($0)." } ?? head
        case .keepGoing(let kept):
            let minutes = Int((kept / 60).rounded())
            let amount = kept < 60 ? "Under 1 minute" : NowCardCopy.spokenMinutes(minutes)
            return "Keep going is on. \(amount) kept."
        case .listening(let minutes, _):
            let amount = minutes < 1 ? "Under 1 minute" : "Last \(NowCardCopy.spokenMinutes(minutes))"
            return "Always-on is listening. \(amount) kept on this \(platform.noun)."
        case .alwaysOnPaused(let reason):
            return reason.hasPrefix("Always-on") ? reason : "Always-on. \(reason)"
        case .settingUp:
            let heading = title(platform: platform)
            guard let percent = trailing else { return heading }
            return "\(heading), \(percent)"
        case .setupFailed(let detail):
            return "\(NowCardCopy.setupFailed). \(detail)"
        case .importing:
            return NowCardCopy.importing
        }
    }

    /// The card's hint where the whole card is a button.
    public var accessibilityHint: String? {
        switch target {
        case .recording?: "Shows the recording"
        case .alwaysOnPanel?: "Shows always-on listening"
        case .setupStatus?: "Shows setup's progress"
        default: nil
        }
    }
}

extension NowCardNotice {
    /// The line's text: "iCloud needs a decision", "iCloud sync paused", "Audio now syncs with iCloud", "Update
    /// available · 0.8.1", "Mac audio needs a one-time OK", "Shortcuts need permission".
    public var title: String {
        switch self {
        case .iCloudDecision: NowCardCopy.iCloudDecision
        case .syncPaused: NowCardCopy.syncPaused
        case .audioSyncIntro: SyncCopy.audioIntroTitle
        case .updateAvailable(let version): UpdateCopy.reminderTitle(version: version)
        case .macAudioNeedsOK: RecordingSourceCopy.needsOKNotice
        case .shortcutsNeedPermission: ShortcutCopy.sidebarNote
        }
    }

    /// The leading SF Symbol.
    public var symbol: String {
        switch self {
        case .iCloudDecision, .syncPaused: "exclamationmark.icloud"
        case .audioSyncIntro: "icloud"
        case .updateAvailable: "arrow.down.circle"
        case .macAudioNeedsOK: "speaker.wave.2"
        case .shortcutsNeedPermission: "keyboard"
        }
    }

    /// Text before the trailing chevron: "See what's new" for an update; nil elsewhere.
    public var linkTitle: String? {
        if case .updateAvailable = self { return NowCardCopy.seeWhatsNew }
        return nil
    }

    /// Turn Off and OK (`home.nowCard.noticeTurnOff`, `.noticeOK`) stand in for the chevron: the audio sync intro only
    /// (`AudioSync.dismissIntro(turnOff:)`).
    public var offersTurnOffAndOK: Bool { self == .audioSyncIntro }
    public static let turnOffTitle = SyncCopy.audioIntroTurnOff
    public static let turnOffAccessibilityLabel = "Turn off Sync audio"
    public static let okTitle = SyncCopy.audioIntroOK

    /// Where a tap on the line goes; nil for the audio sync intro, which has its two buttons instead.
    public var target: NowCardTarget? {
        switch self {
        case .iCloudDecision: .syncDecision
        case .syncPaused: .iCloudSettings
        case .audioSyncIntro: nil
        case .updateAvailable: .updateWindow
        case .macAudioNeedsOK: .macAudioExplainer
        case .shortcutsNeedPermission: .shortcutSettings
        }
    }

    public var accessibilityLabel: String {
        if case .updateAvailable(let version) = self { return UpdateCopy.reminderAccessibilityLabel(version: version) }
        return title
    }

    public var accessibilityHint: String? {
        switch self {
        case .iCloudDecision: "Shows what iCloud needs you to decide"
        case .syncPaused: "Opens Settings at iCloud"
        case .audioSyncIntro: nil
        case .updateAvailable: UpdateCopy.reminderAccessibilityHint
        case .macAudioNeedsOK: RecordingSourceCopy.needsOKHelp
        case .shortcutsNeedPermission: "Opens Settings at Shortcuts"
        }
    }
}
