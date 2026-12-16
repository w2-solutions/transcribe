import Foundation
import TranscribeCore

// The Now card (redesign of 2026-12-16, `home-timeline.md` "The Now card"; board A2-Now-states): one place for what is
// live or waiting at the top of home. At most one main state and at most one notice line; nothing when neither
// applies. It replaces the always-on pill and sidebar chip, `LibraryStatusSlot`'s capsule, the "Audio now syncs with
// iCloud" card, the Mac's update chip, "Mac audio needs a one-time OK" and "Shortcuts need permission".
//
// SKELETON (workstream 0.3): names and signatures are final; `resolve` is a stub that tranche 1.2 fills, with
// `NowCardTests`.

/// The card's main state, the first that applies (the table's order).
public enum NowCardState: Equatable, Sendable {
    /// A recording runs with its screen minimised: elapsed seconds; `alwaysOnPaused` when always-on is on.
    case recording(elapsed: TimeInterval, alwaysOnPaused: Bool)
    /// Always-on's Keep going: the seconds kept so far.
    case keepGoing(keptSeconds: TimeInterval)
    /// Always-on is listening: whole minutes kept in the buffer.
    case listening(minutes: Int)
    /// Always-on is on and paused: the existing `AlwaysOnCopy.status` text ("Paused · Low Power Mode").
    case alwaysOnPaused(reason: String)
    /// The speech models are getting ready (only with recordings in the library): 0…1, nil with no figure yet.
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

/// What the Now card shows: at most one main state and one notice. `isEmpty`: the card is absent.
public struct NowCard: Equatable, Sendable {
    public var main: NowCardState?
    public var notice: NowCardNotice?

    public init(main: NowCardState? = nil, notice: NowCardNotice? = nil) {
        self.main = main; self.notice = notice
    }

    public var isEmpty: Bool { main == nil && notice == nil }

    /// Everything `resolve` reads, as plain values (the view fills it from the environment).
    public struct Input: Equatable, Sendable {
        public var libraryIsEmpty: Bool
        /// A recording runs with its screen minimised, and its elapsed seconds.
        public var recordingMinimised: Bool
        public var recordingElapsed: TimeInterval
        public var alwaysOnOn: Bool
        public var alwaysOnListening: Bool
        /// Keep going's kept seconds; nil while Keep going is off.
        public var keepGoingSeconds: TimeInterval?
        public var bufferMinutes: Int
        /// The paused text when always-on is on and paused (`AlwaysOnCopy.status`); nil when not paused.
        public var alwaysOnPausedText: String?
        public var settingUp: Bool
        public var setupProgress: Double?
        /// The failure detail when the speech models couldn't load; nil when they did not fail.
        public var setupFailureDetail: String?
        public var isImporting: Bool
        public var hasSyncQuestion: Bool
        public var syncPaused: Bool
        public var audioSyncIntroDue: Bool
        /// Mac only.
        public var updateVersion: String?
        public var macAudioNeedsOK: Bool
        public var shortcutsNeedPermission: Bool

        public init(libraryIsEmpty: Bool = true, recordingMinimised: Bool = false, recordingElapsed: TimeInterval = 0,
                    alwaysOnOn: Bool = false, alwaysOnListening: Bool = false, keepGoingSeconds: TimeInterval? = nil,
                    bufferMinutes: Int = 0, alwaysOnPausedText: String? = nil, settingUp: Bool = false,
                    setupProgress: Double? = nil, setupFailureDetail: String? = nil, isImporting: Bool = false,
                    hasSyncQuestion: Bool = false, syncPaused: Bool = false, audioSyncIntroDue: Bool = false,
                    updateVersion: String? = nil, macAudioNeedsOK: Bool = false,
                    shortcutsNeedPermission: Bool = false) {
            self.libraryIsEmpty = libraryIsEmpty; self.recordingMinimised = recordingMinimised
            self.recordingElapsed = recordingElapsed; self.alwaysOnOn = alwaysOnOn
            self.alwaysOnListening = alwaysOnListening; self.keepGoingSeconds = keepGoingSeconds
            self.bufferMinutes = bufferMinutes; self.alwaysOnPausedText = alwaysOnPausedText
            self.settingUp = settingUp; self.setupProgress = setupProgress
            self.setupFailureDetail = setupFailureDetail; self.isImporting = isImporting
            self.hasSyncQuestion = hasSyncQuestion; self.syncPaused = syncPaused
            self.audioSyncIntroDue = audioSyncIntroDue; self.updateVersion = updateVersion
            self.macAudioNeedsOK = macAudioNeedsOK; self.shortcutsNeedPermission = shortcutsNeedPermission
        }
    }

    /// The card for `input`. Pure.
    ///
    /// SKELETON: always empty (tranche 1.2).
    public static func resolve(_ input: Input) -> NowCard {
        NowCard()
    }
}
