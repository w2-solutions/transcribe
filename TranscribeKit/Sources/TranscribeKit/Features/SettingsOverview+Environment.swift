import Foundation
import TranscribeCore

// Gathers `SettingsOverview.Input` from the app's environment on the main actor, the way today's Settings root read
// each row's value (`SettingsView.syncValue`, `sharingValue`, `alwaysOnValue`, the Summaries section's first ready
// model, `ModelSettingsRow.value`). Claude access and updates live in the Mac app (`ClaudeAccess`, the Sparkle
// updater), so the Mac passes them in.

public extension SettingsOverview.Input {
    /// Everything `SettingsOverview.rows` reads, from `env`. `appVersion` and `build` come from the bundle
    /// (`CFBundleShortVersionString`, `CFBundleVersion`). Mac only: `claude` (from `ClaudeAccess.status`),
    /// `claudeWaiting` (`ClaudeAccess.pendingRequests.count`) and `availableUpdate` (the update reminder's version).
    ///
    /// The glass build of 2026-12-19 adds, all defaulted: `recordKey` and `dictateKey` (the Mac's
    /// `ShortcutSettings.bindings`, each as `KeyCombo.display`, nil while Off), `pastingNeedsPermission` (the Mac's
    /// `ShortcutPermissions`), and `recordingsCount` (the view's own count of library recordings). "Ask to record
    /// calls", the recording source and whether Mac audio was explained are read from `env.settings`.
    @MainActor
    init(env: AppEnvironment, appVersion: String, build: String,
         claude: SettingsOverview.ClaudeState = .off, claudeWaiting: Int = 0, availableUpdate: String? = nil,
         recordKey: String? = nil, dictateKey: String? = nil, pastingNeedsPermission: Bool = false,
         recordingsCount: Int = 0) {
        self.init(platform: env.alwaysOn.platform, appVersion: appVersion, build: build)

        syncEnabled = env.settings.syncEnabled
        syncStatus = env.sync?.status

        // People who get at least one recording (the privacy count), not everyone added: Dana with nothing shared is
        // not someone the user shares with yet (G3, 2026-12-16; `SettingsRedesignTests` reads "1 person" on the canvas).
        peopleSharedWith = env.sync?.sharing?.peopleSharedWithCount ?? 0
        senders = env.sharedWithMe?.senders().map { SharedSenderItem($0).shownName } ?? []

        self.claude = claude
        self.claudeWaiting = claudeWaiting

        let alwaysOn = env.alwaysOn
        alwaysOnSetting = env.settings.alwaysOn
        alwaysOnStatus = alwaysOn.status
        alwaysOnMayChange = alwaysOn.mayChangeSetting
        keepGoing = alwaysOn.keepGoingFrom != nil
        keptSeconds = alwaysOn.keptSeconds
        bufferedSeconds = alwaysOn.bufferedSeconds

        autoSummaries = env.settings.autoSummaries
        firstReadyModel = env.ranking?.presentation(opener: env.summaries?.opener).firstReady

        let models = env.models
        if models.isReady {
            speechModels = .ready
        } else if models.failureText != nil {
            speechModels = .failed
        } else {
            let fraction = models.setupSnapshot(at: models.uptime()).fraction
            speechModels = .gettingReady(percent: Int((fraction * 100).rounded(.down)))
        }

        self.availableUpdate = availableUpdate

        askToRecordCalls = env.settings.askToRecordCalls
        recordingSource = env.settings.effectiveRecordingSource(systemAudioAvailable: env.engine.systemAudioAvailable)
        macAudioExplained = env.settings.macAudioExplained
        self.recordKey = recordKey
        self.dictateKey = dictateKey
        self.pastingNeedsPermission = pastingNeedsPermission
        self.recordingsCount = recordingsCount
    }
}
