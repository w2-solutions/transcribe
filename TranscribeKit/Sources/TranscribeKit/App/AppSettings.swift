import Foundation
import Observation
import TranscribeCore

public enum AppearanceSetting: String, Sendable, CaseIterable {
    case system, light, dark
    public var title: String { switch self { case .system: "System"; case .light: "Light"; case .dark: "Dark" } }
}

public struct PipelineSettings: Sendable, Equatable {
    public var identifySpeakers: Bool
    public var recogniseVoices: Bool
    public var language: LanguageHint
    public init(identifySpeakers: Bool, recogniseVoices: Bool, language: LanguageHint) {
        self.identifySpeakers = identifySpeakers; self.recogniseVoices = recogniseVoices; self.language = language
    }
}

/// Backed by `UserDefaults`. Under `-uiTesting` the environment passes a fresh suite (`uitest-<pid>`).
@MainActor @Observable
public final class AppSettings {
    enum Key {
        static let identifySpeakers = "settings.identifySpeakers"
        static let recogniseVoices = "settings.recogniseVoices"
        static let language = "settings.language"            // "auto" or ISO 639-1 code
        static let removeFillers = "settings.removeFillers"
        static let appearance = "settings.appearance"
        static let autoCopy = "settings.autoCopy"
        static let syncEnabled = "settings.syncEnabled"
        static let recordingSource = "settings.recordingSource"   // CaptureSources raw value (Mac only)
        static let macAudioExplained = "settings.macAudioExplained"
        static let macAudioFallbackSeen = "settings.macAudioFallbackSeen"
        static let libraryGroupByTag = "settings.libraryGroupByTag"
        static let unnamedVoicesExpanded = "voices.unnamedExpanded"
        static let syncCloudEnvironment = "sync.cloudEnvironment"
        static let syncAudio = "settings.syncAudio"
        static let syncAudioLastSweep = "sync.audio.lastSweep"
        static let syncAudioIntroShown = "sync.audio.introShown"
        static let shareOwnerLastSweep = "sharing.owner.lastSweep"
        static let sharedWithMeLastScope = "sharing.recipient.lastScope"
        static let alwaysOn = "settings.alwaysOn"
        static let alwaysOnConsentShown = "alwaysOn.consentShown"
        static let alwaysOnKeepFrom = "alwaysOn.keepFrom"
        static let alwaysOnOffNoticeSent = "alwaysOn.offNoticeSent"
        static let autoSummaries = "settings.autoSummaries"
        static let languageProvider = "settings.languageProvider"   // a LanguageProviderKind raw value
        static let localModelURL = "settings.localModelURL"
        static let localModelName = "settings.localModelName"
        static let remoteModelURL = "settings.remoteModelURL"
        static let remoteModelName = "settings.remoteModelName"
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Put before the four always-on keys and the six summary keys: "fake." (`fakeKeyPrefix`) in plain fake-engine
    /// runs (not UI tests, which have a suite of their own), so a fake run's switches, choices, consent and Keep going
    /// never change the installed app's (a Debug Mac build shares this Mac's defaults with /Applications/Transcribe.app,
    /// while its buffer is in `Transcribe-Fake/`). Empty otherwise.
    @ObservationIgnored private let fakeKeyPrefix: String
    public static let fakeKeyPrefix = "fake."
    private var alwaysOnKey: String { fakeKeyPrefix + Key.alwaysOn }
    private var alwaysOnConsentShownKey: String { fakeKeyPrefix + Key.alwaysOnConsentShown }
    private var alwaysOnKeepFromKey: String { fakeKeyPrefix + Key.alwaysOnKeepFrom }
    private var alwaysOnOffNoticeSentKey: String { fakeKeyPrefix + Key.alwaysOnOffNoticeSent }

    /// The store these settings live in (the UI-test suite under `-uiTesting`), for per-Mac state kept outside
    /// AppSettings, such as `ShortcutSettings`.
    public var userDefaults: UserDefaults { defaults }

    public var identifySpeakers: Bool { didSet { defaults.set(identifySpeakers, forKey: Key.identifySpeakers) } }      // default true
    public var recogniseVoices: Bool { didSet { defaults.set(recogniseVoices, forKey: Key.recogniseVoices) } }          // default true
    public var language: LanguageHint { didSet { defaults.set(Self.encode(language), forKey: Key.language) } }           // default .automatic
    public var removeFillers: Bool { didSet { defaults.set(removeFillers, forKey: Key.removeFillers) } }               // default false
    public var appearance: AppearanceSetting { didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) } }  // default .system
    /// "Copy when a recording finishes". Only auto copy reads it: the Copy button, ⇧⌘C, the row menu, Share and Export
    /// always include speakers and times. The key is written only when the user picks, so a device that never chose
    /// reads the default (`defaultAutoCopy`, with speakers and times since the redesign; it was text only before).
    public var autoCopy: CopyFormat { didSet { defaults.set(autoCopy.rawValue, forKey: Key.autoCopy) } }
    public static let defaultAutoCopy: CopyFormat = .withSpeakers
    /// "Sync with iCloud" on this device (§8.4, D3). Off by default.
    public var syncEnabled: Bool { didSet { defaults.set(syncEnabled, forKey: Key.syncEnabled) } }                  // default false
    /// What New Recording captures on this Mac (Settings → Recording, the toolbar menu, File → Record From). Per
    /// device, never synced; the iPhone records the microphone only and never reads it. Default
    /// `defaultRecordingSource` (Both since the redesign): the key is written only when the user picks, so a Mac that
    /// never chose moves to Both, and the explainer shows at its next in-app start; a stored choice is kept.
    public var recordingSource: CaptureSources {
        didSet { defaults.set(recordingSource.rawValue, forKey: Key.recordingSource) }
    }
    public static let defaultRecordingSource: CaptureSources = .both
    /// The Mac audio explainer sheet has been shown (and Continue chosen) once on this device.
    public var macAudioExplained: Bool { didSet { defaults.set(macAudioExplained, forKey: Key.macAudioExplained) } }   // default false
    /// A shortcut or the menu bar item started a recording with another app in front before the explainer was
    /// answered, so it recorded the microphone only (`RecordStartPlan.startMicrophoneFallback`). Per device.
    public var macAudioFallbackSeen: Bool {
        didSet { defaults.set(macAudioFallbackSeen, forKey: Key.macAudioFallbackSeen) }
    }   // default false
    /// The sidebar notice "Mac audio needs a one-time OK": a background start fell back to the microphone, the
    /// explainer is still unanswered, and the chosen source still includes Mac audio.
    public var macAudioNeedsOK: Bool { macAudioFallbackSeen && !macAudioExplained && recordingSource.includesSystemAudio }
    /// The Library lists recordings in sections by tag (under All only). Per device, never synced. Which sections are
    /// collapsed is `CollapsedTagSections`.
    public var libraryGroupByTag: Bool { didSet { defaults.set(libraryGroupByTag, forKey: Key.libraryGroupByTag) } }  // default false
    /// Voices: the "Unnamed voices" group is expanded. Per device, never synced.
    public var unnamedVoicesExpanded: Bool {
        didSet { defaults.set(unnamedVoicesExpanded, forKey: Key.unnamedVoicesExpanded) }
    }   // default false
    /// "Sync audio" on this device: acts only while `syncEnabled` is on. Its default (`syncAudioDefault`) is on,
    /// except in Debug builds with the real engine (decision 25); the key is written only when the switch flips, so
    /// an absent key keeps reading the default.
    public var syncAudio: Bool { didSet { defaults.set(syncAudio, forKey: Key.syncAudio) } }
    /// "Always-on listening" on this device (Settings → Always-on). Per device, never synced: the iPhone and the Mac
    /// each have their own. Off by default.
    public var alwaysOn: Bool { didSet { defaults.set(alwaysOn, forKey: alwaysOnKey) } }                        // default false

    /// "Summarise recordings automatically" on this device (Settings → Summaries). Per device, never synced. Its
    /// default (`autoSummariesDefault`) is on, except in Debug builds with the real engine; the key is written only
    /// when the switch flips, so an absent key keeps reading the default. Turning it off never deletes a summary.
    public var autoSummaries: Bool { didSet { defaults.set(autoSummaries, forKey: fakeKeyPrefix + Key.autoSummaries) } }
    /// The model the Mac makes summaries with when launched with `-showModelProviders` (`LanguageProviders`; without
    /// the argument, and always on the iPhone, Apple's model is used whatever this says). Default `.apple`; a stored
    /// value this build does not know, or `fake`, reads as `.apple`.
    public var languageProvider: LanguageProviderKind {
        didSet { defaults.set(languageProvider.rawValue, forKey: fakeKeyPrefix + Key.languageProvider) }
    }
    /// The local model server's address and model name (stub provider: shown, never connected to).
    public var localModelURL: String { didSet { defaults.set(localModelURL, forKey: fakeKeyPrefix + Key.localModelURL) } }
    public var localModelName: String { didSet { defaults.set(localModelName, forKey: fakeKeyPrefix + Key.localModelName) } }
    /// The hosted model's address and model name (stub provider: shown, never connected to). Its API key is never
    /// stored: `LanguageProviders.remoteAPIKey` holds it in memory until Transcribe quits.
    public var remoteModelURL: String { didSet { defaults.set(remoteModelURL, forKey: fakeKeyPrefix + Key.remoteModelURL) } }
    public var remoteModelName: String { didSet { defaults.set(remoteModelName, forKey: fakeKeyPrefix + Key.remoteModelName) } }

    /// What "Summarise recordings automatically" reads while its key is absent: on, except in a Debug build running
    /// the real engine outside UI tests (as Sync audio's default is decided: a Debug Mac build shares its container
    /// and defaults with /Applications/Transcribe.app, whose library it must not start summarising). `debugBuild` is
    /// the app's DEBUG flag. Off in a fake-engine or UI-test run launched with `TRANSCRIBE_SUMMARIES=off`.
    public static func autoSummariesDefault(config: LaunchConfig, debugBuild: Bool) -> Bool {
        // `TRANSCRIBE_SUMMARIES=off` (read only in fake-engine and UI-test runs) starts the switch off.
        if config.summariesOff { return false }
        return !debugBuild || config.useFakeEngine || config.uiTesting
    }

    /// Reads `alwaysOn` again from the defaults, which another copy of Transcribe on this Mac shares and may have
    /// changed since this copy read it (`AlwaysOnController.otherCopyMayHaveQuit`).
    public func reloadAlwaysOn() {
        let stored = defaults.object(forKey: alwaysOnKey) as? Bool ?? false
        if stored != alwaysOn { alwaysOn = stored }
    }

    /// The always-on consent sheet was answered with Turn On on this device. Bookkeeping, not a user setting; per
    /// device, never synced.
    public var alwaysOnConsentShown: Bool {
        get { defaults.bool(forKey: alwaysOnConsentShownKey) }
        set { defaults.set(newValue, forKey: alwaysOnConsentShownKey) }
    }

    /// Keep going holds the buffer from this moment (nil while Keep going is off). Survives a relaunch, a crash and an
    /// update. Bookkeeping, not a user setting; per device, never synced.
    public var alwaysOnKeepFrom: Date? {
        get { defaults.object(forKey: alwaysOnKeepFromKey) as? Date }
        set { defaults.set(newValue, forKey: alwaysOnKeepFromKey) }
    }

    /// iPhone: this off episode already posted its "Always-on is off" notification after a background launch; cleared
    /// when always-on listens again. Bookkeeping, not a user setting; per device, never synced.
    public var alwaysOnOffNoticeSent: Bool {
        get { defaults.bool(forKey: alwaysOnOffNoticeSentKey) }
        set { defaults.set(newValue, forKey: alwaysOnOffNoticeSentKey) }
    }

    /// The iCloud environment ("Development" or "Production") this device's sync state was made in; see
    /// `SyncCoordinator.cloudEnvironment`. Not a user setting.
    public var syncCloudEnvironment: String? {
        get { defaults.string(forKey: Key.syncCloudEnvironment) }
        set { defaults.set(newValue, forKey: Key.syncCloudEnvironment) }
    }

    /// When the audio orphan sweep last ran (set to now the first time audio sync runs, so the first sweep waits a
    /// week). Not a user setting.
    public var syncAudioLastSweep: Date? {
        get { defaults.object(forKey: Key.syncAudioLastSweep) as? Date }
        set { defaults.set(newValue, forKey: Key.syncAudioLastSweep) }
    }

    /// When the owner's share-zone sweep last ran (`ShareOwnerCoordinator.sweepIfDue`, at most daily). Not a user setting.
    public var shareOwnerLastSweep: Date? {
        get { defaults.object(forKey: Key.shareOwnerLastSweep) as? Date }
        set { defaults.set(newValue, forKey: Key.shareOwnerLastSweep) }
    }

    /// The (account hash, environment) the shared-with-me copies were last fetched for, as `account|environment`
    /// (`SharedWithMeCoordinator`): signed out, or before the account is read at launch, that pair's copies stay
    /// visible. A hash, never an account name. Not a user setting.
    public var sharedWithMeLastScope: String? {
        get { defaults.string(forKey: Key.sharedWithMeLastScope) }
        set { defaults.set(newValue, forKey: Key.sharedWithMeLastScope) }
    }

    /// The one-time "Audio now syncs with iCloud" notice has been shown or is not needed (decision 24). Not a user
    /// setting; default false.
    public var syncAudioIntroShown: Bool {
        get { defaults.bool(forKey: Key.syncAudioIntroShown) }
        set { defaults.set(newValue, forKey: Key.syncAudioIntroShown) }
    }

    /// `syncAudioDefault`: what "Sync audio" reads while its key is absent (false in Debug real-engine runs).
    /// `autoSummariesDefault`: the same for "Summarise recordings automatically" (`autoSummariesDefault(config:…)`).
    /// `fakeKeyPrefix`: see the property ("fake." in plain fake-engine runs).
    public init(defaults: UserDefaults, syncAudioDefault: Bool = true, autoSummariesDefault: Bool = true,
                fakeKeyPrefix: String = "") {
        self.defaults = defaults
        self.fakeKeyPrefix = fakeKeyPrefix
        identifySpeakers = defaults.object(forKey: Key.identifySpeakers) as? Bool ?? true
        recogniseVoices = defaults.object(forKey: Key.recogniseVoices) as? Bool ?? true
        language = Self.decode(defaults.string(forKey: Key.language))
        removeFillers = defaults.object(forKey: Key.removeFillers) as? Bool ?? false
        appearance = defaults.string(forKey: Key.appearance).flatMap(AppearanceSetting.init(rawValue:)) ?? .system
        autoCopy = defaults.string(forKey: Key.autoCopy).flatMap(CopyFormat.init(rawValue:)) ?? Self.defaultAutoCopy
        syncEnabled = defaults.object(forKey: Key.syncEnabled) as? Bool ?? false
        recordingSource = defaults.string(forKey: Key.recordingSource).flatMap(CaptureSources.init(rawValue:))
            ?? Self.defaultRecordingSource
        macAudioExplained = defaults.object(forKey: Key.macAudioExplained) as? Bool ?? false
        macAudioFallbackSeen = defaults.object(forKey: Key.macAudioFallbackSeen) as? Bool ?? false
        libraryGroupByTag = defaults.object(forKey: Key.libraryGroupByTag) as? Bool ?? false
        unnamedVoicesExpanded = defaults.object(forKey: Key.unnamedVoicesExpanded) as? Bool ?? false
        syncAudio = defaults.object(forKey: Key.syncAudio) as? Bool ?? syncAudioDefault
        alwaysOn = defaults.object(forKey: fakeKeyPrefix + Key.alwaysOn) as? Bool ?? false
        autoSummaries = defaults.object(forKey: fakeKeyPrefix + Key.autoSummaries) as? Bool ?? autoSummariesDefault
        let provider = defaults.string(forKey: fakeKeyPrefix + Key.languageProvider).flatMap(LanguageProviderKind.init(rawValue:))
        languageProvider = provider == .fake ? .apple : provider ?? .apple
        localModelURL = defaults.string(forKey: fakeKeyPrefix + Key.localModelURL) ?? ""
        localModelName = defaults.string(forKey: fakeKeyPrefix + Key.localModelName) ?? ""
        remoteModelURL = defaults.string(forKey: fakeKeyPrefix + Key.remoteModelURL) ?? ""
        remoteModelName = defaults.string(forKey: fakeKeyPrefix + Key.remoteModelName) ?? ""
    }

    /// What a new recording captures here: the chosen source when this engine can record Mac audio, else the
    /// microphone (the iPhone, and a Mac engine without Mac audio).
    public func effectiveRecordingSource(systemAudioAvailable: Bool) -> CaptureSources {
        systemAudioAvailable ? recordingSource : .microphone
    }

    public var pipeline: PipelineSettings {
        PipelineSettings(identifySpeakers: identifySpeakers, recogniseVoices: identifySpeakers && recogniseVoices, language: language)
    }

    static func encode(_ hint: LanguageHint) -> String {
        switch hint { case .automatic: "auto"; case .language(let code): code }
    }
    static func decode(_ raw: String?) -> LanguageHint {
        guard let raw, raw != "auto", !raw.isEmpty else { return .automatic }
        return .language(raw)
    }
}
