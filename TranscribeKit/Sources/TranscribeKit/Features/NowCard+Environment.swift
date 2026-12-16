import Foundation
import TranscribeCore

// Filling the Now card's input from the running app (tranche 2.2, `home-timeline.md` "The Now card" and "As built
// (tranche 2.2)"). `NowCardView()` calls `NowCard.Input.current(_:app:)` in its body, so SwiftUI observes everything it
// reads; the small decisions it makes (a recording is "minimised" while its screen is down, which sync states ask a
// question, which count as paused) are pure functions here, tested in `NowCardEnvironmentTests`.

extension NowCard.Input {
    /// What the app knows that `AppEnvironment` does not: whether the library holds a recording (the view's query), the
    /// recording screen (the router), an import running on home, and the Mac's update, Mac audio and shortcut state
    /// (types of the Mac app). The iPhone leaves the Mac fields at their defaults.
    public struct AppState: Equatable, Sendable {
        public var libraryIsEmpty: Bool
        /// The recording screen is up (iPhone: the sheet; Mac: the Recording window; `Router.isRecordingPresented`).
        public var recordingScreenShown: Bool
        public var isImporting: Bool
        /// Mac: this engine can record Mac audio (`AppEnvironment.macAudioAvailable`).
        public var macAudioAvailable: Bool
        /// Mac: `AppUpdater.pendingVersion`.
        public var updateVersion: String?
        /// Mac: `MacShortcuts.showsPermissionNote`.
        public var shortcutsNeedPermission: Bool

        public init(libraryIsEmpty: Bool, recordingScreenShown: Bool, isImporting: Bool = false,
                    macAudioAvailable: Bool = false, updateVersion: String? = nil,
                    shortcutsNeedPermission: Bool = false) {
            self.libraryIsEmpty = libraryIsEmpty; self.recordingScreenShown = recordingScreenShown
            self.isImporting = isImporting; self.macAudioAvailable = macAudioAvailable
            self.updateVersion = updateVersion; self.shortcutsNeedPermission = shortcutsNeedPermission
        }
    }

    /// The whole input for the app as it is now. `@MainActor`: it reads the environment's controllers (always-on, the
    /// model manager, the recorder, sync). Call it from the view's body, and again on the view's own timer while setup
    /// shows its percent (the model manager never ticks).
    @MainActor public static func current(_ env: AppEnvironment, app: AppState,
                                          platform: DevicePlatform = .current) -> NowCard.Input {
        var input = NowCard.Input(platform: platform, libraryIsEmpty: app.libraryIsEmpty, isImporting: app.isImporting)
        input.readRecorder(state: env.recorder.state, elapsed: env.recorder.elapsed, sources: env.recorder.sources,
                           screenShown: app.recordingScreenShown)
        input.readAlwaysOn(env.alwaysOn, enabled: env.settings.alwaysOn)
        input.readSetup(env.models, isLaunched: env.isLaunched)
        let sync = env.sync
        input.readSync(enabled: env.settings.syncEnabled, status: sync?.status,
                       audioIntroPending: sync?.audio?.introPending ?? false)
        input.readMac(app, macAudioNeedsOK: env.settings.macAudioNeedsOK)
        return input
    }

    /// The recording part: one runs unless the recorder is idle; it is the card ("minimised") only while its screen is
    /// down; paused while the recorder is paused. Pure.
    public mutating func readRecorder(state: RecorderController.State, elapsed: TimeInterval, sources: CaptureSources,
                                      screenShown: Bool) {
        let active = state != .idle
        recordingActive = active
        recordingMinimised = active && !screenShown
        recordingElapsed = elapsed.isFinite ? Swift.max(0, elapsed) : 0
        if case .paused = state { recordingPaused = true } else { recordingPaused = false }
        recordingSources = sources
    }

    /// The sync part, only while this device's "Sync with iCloud" is on (with it off nothing about iCloud shows, as on
    /// the old Library): a question when sync paused for another Apple Account or for many missing items (the two
    /// `SyncQuestion` cases), paused for any pause, and the audio intro while `AudioSync.introPending`. Pure.
    public mutating func readSync(enabled: Bool, status: SyncStatus?, audioIntroPending: Bool) {
        guard enabled, let status else {
            hasSyncQuestion = false
            syncPaused = false
            audioSyncIntroDue = enabled && audioIntroPending
            return
        }
        hasSyncQuestion = Self.asksAQuestion(status)
        syncPaused = status.isPaused
        audioSyncIntroDue = audioIntroPending
    }

    /// The Mac's notices: the update the user has not installed, "Mac audio needs a one-time OK" only where Mac audio
    /// can be recorded, and the shortcuts note. The iPhone's `AppState` leaves all three off. Pure.
    public mutating func readMac(_ app: AppState, macAudioNeedsOK needsOK: Bool) {
        guard platform == .mac else {
            updateVersion = nil
            macAudioNeedsOK = false
            shortcutsNeedPermission = false
            return
        }
        let version = app.updateVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        updateVersion = (version?.isEmpty ?? true) ? nil : version
        macAudioNeedsOK = app.macAudioAvailable && needsOK
        shortcutsNeedPermission = app.shortcutsNeedPermission
    }

    /// Sync paused for a reason only the user can settle (another Apple Account, many items missing here): the same two
    /// cases as the app's `SyncQuestion`, which opens their sheet.
    public static func asksAQuestion(_ status: SyncStatus) -> Bool {
        switch status.pauseReason {
        case .accountChanged?, .massDelete?: true
        default: false
        }
    }
}
