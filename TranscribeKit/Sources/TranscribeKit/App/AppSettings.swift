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
        static let tagIcons = "settings.tagIcons"
        static let macListWidth = "settings.macListWidth"
        static let autoCopy = "settings.autoCopy"
        static let syncEnabled = "settings.syncEnabled"
        static let recordingSource = "settings.recordingSource"   // CaptureSources raw value (Mac only)
        static let macAudioExplained = "settings.macAudioExplained"
        static let macAudioFallbackSeen = "settings.macAudioFallbackSeen"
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
        static let alwaysOnWindow = "alwaysOn.window"
        static let alwaysOnKeptWhileOff = "alwaysOn.keptWhileOff"
        static let autoSummaries = "settings.autoSummaries"
        static let suggestTags = "settings.suggestTags"
        static let suggestSpace = "settings.suggestSpace"
        static let describeTags = "settings.describeTags"
        static let findSections = "settings.findSections"
        static let smallJobsModel = "settings.smallJobsModel"
        static let askToRecordCalls = "settings.askToRecordCalls"
        // The model list's per-Mac keys (`model-providers.md` §2.4): never synced, each behind `fakeKeyPrefix`.
        static let localServerAddresses = "settings.localServerAddresses"
        static let serverKinds = "settings.serverKinds"
        static let serverApps = "settings.serverApps"
        static let modelListMigrated = "settings.modelListMigrated"
        static let pinFirstWhenFound = "settings.pinFirstWhenFound"
        static let pinFirstUntil = "settings.pinFirstUntil"
        // The redesign of 2026-12-16 (`redesign-skeleton.md`): per device, never synced. (`debug.useNewHome`, the Debug
        // "Use new home" switch, went at the swap, 2026-12-16; a value left in defaults is never read.)
        static let selectedSpaceID = "home.selectedSpaceID"
        static let selectsNoSpace = "home.selectsNoSpace"
        // "home.timelineGrouping" held Group by (Day, Week, Month, Year) until 2026-12-17; no longer read.
        static let spaceExplainerSeen = "spaces.explainerSeen"
        static let discardHintSeen = "people.discardHintSeen"
        static let claudeReadsNoSpace = "settings.claudeReadsNoSpace"
        static let macSettingsPane = "settings.macSettingsPane"
        static let peopleUnnamedCollapsed = "people.unnamedCollapsed"
        // The glass build of 2026-12-19 (`redesign-skeleton.md` "Glass build names"): per device, never synced, each
        // behind `fakeKeyPrefix`.
        static let namingCoachDone = "coach.namingDone"
        static let firstAutoLabelSeen = "coach.firstAutoLabelSeen"
        static let macInspectorOpen = "mac.inspectorOpen"
        static let macInspectorTab = "mac.inspectorTab"
        static let macSidebarHidden = "mac.sidebarHidden"
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Put before the six always-on keys, the summary switches, the call prompt's switch and the model list's six keys:
    /// "fake." (`fakeKeyPrefix`)
    /// in plain fake-engine runs (not UI tests, which have a suite of their own), so a fake run's switches, choices,
    /// consent and Keep going never change the installed app's (a Debug Mac build shares this Mac's defaults with
    /// /Applications/Transcribe.app, while its buffer is in `Transcribe-Fake/`). Empty otherwise.
    @ObservationIgnored let fakeKeyPrefix: String
    public static let fakeKeyPrefix = "fake."
    private var alwaysOnKey: String { fakeKeyPrefix + Key.alwaysOn }
    private var alwaysOnConsentShownKey: String { fakeKeyPrefix + Key.alwaysOnConsentShown }
    private var alwaysOnKeepFromKey: String { fakeKeyPrefix + Key.alwaysOnKeepFrom }
    private var alwaysOnOffNoticeSentKey: String { fakeKeyPrefix + Key.alwaysOnOffNoticeSent }
    private var alwaysOnWindowKey: String { fakeKeyPrefix + Key.alwaysOnWindow }
    private var alwaysOnKeptWhileOffKey: String { fakeKeyPrefix + Key.alwaysOnKeptWhileOff }

    /// The store these settings live in (the UI-test suite under `-uiTesting`), for per-Mac state kept outside
    /// AppSettings, such as `ShortcutSettings`.
    public var userDefaults: UserDefaults { defaults }

    public var identifySpeakers: Bool { didSet { defaults.set(identifySpeakers, forKey: Key.identifySpeakers) } }      // default true
    public var recogniseVoices: Bool { didSet { defaults.set(recogniseVoices, forKey: Key.recogniseVoices) } }          // default true
    public var language: LanguageHint { didSet { defaults.set(Self.encode(language), forKey: Key.language) } }           // default .automatic
    public var removeFillers: Bool { didSet { defaults.set(removeFillers, forKey: Key.removeFillers) } }               // default false
    public var appearance: AppearanceSetting { didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) } }  // default .system
    /// The width of the Mac home's list, set by dragging its divider (`MacListDivider`). Per Mac, never synced.
    public var macListWidth: CGFloat { didSet { defaults.set(Double(macListWidth), forKey: Key.macListWidth) } }
    public static let macListWidthDefault: CGFloat = 320
    /// "Tag icons" (Settings → General): tags drawn with their emoji, or with SF Symbols (`TagSymbol`). Per device,
    /// never synced; drawing only, so the emoji stays in the tag's name. Default `.emoji`.
    public var tagIconStyle: TagIconStyle { didSet { defaults.set(tagIconStyle.rawValue, forKey: Key.tagIcons) } }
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
    /// A shortcut, the menu bar item or the call prompt started a recording with another app in front before the explainer was
    /// answered, so it recorded the microphone only (`RecordStartPlan.startMicrophoneFallback`). Per device.
    public var macAudioFallbackSeen: Bool {
        didSet { defaults.set(macAudioFallbackSeen, forKey: Key.macAudioFallbackSeen) }
    }   // default false
    /// The sidebar notice "Mac audio needs a one-time OK": a background start fell back to the microphone, the
    /// explainer is still unanswered, and the chosen source still includes Mac audio.
    public var macAudioNeedsOK: Bool { macAudioFallbackSeen && !macAudioExplained && recordingSource.includesSystemAudio }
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
    /// "Keep sound for" (Settings → Always-on, Mac only; issue #109, Liam 2026-12-19): how long always-on keeps sound
    /// that was not saved. Per Mac, never synced; 1 hour by default. The iPhone never reads it and keeps an hour
    /// (`AlwaysOnController.window`). Raising it shows the window consent sheet first.
    public var alwaysOnWindow: AlwaysOnWindow {
        didSet { defaults.set(alwaysOnWindow.rawValue, forKey: alwaysOnWindowKey) }
    }   // default .hour

    /// "Summarise recordings automatically" on this device (Settings → Summaries). Per device, never synced. Its
    /// default (`autoSummariesDefault`) is on, except in Debug builds with the real engine; the key is written only
    /// when the switch flips, so an absent key keeps reading the default. Turning it off never deletes a summary.
    public var autoSummaries: Bool { didSet { defaults.set(autoSummaries, forKey: fakeKeyPrefix + Key.autoSummaries) } }
    /// "Suggest tags" on this device (Settings → Summaries, `auto-tags.md`): when this device makes a recording's first
    /// summary and the recording has no tags, the same model picks up to two of the user's existing tags for it. Per
    /// device, never synced, like `autoSummaries`. On by default; the key is written only when the switch flips. Turning
    /// it off removes no tag.
    public var suggestTags: Bool { didSet { defaults.set(suggestTags, forKey: fakeKeyPrefix + Key.suggestTags) } }
    /// "Suggest a space" on this device (Settings → Summaries, `claude-summaries.md` "Tags and spaces"): after this
    /// device makes the first summary of a recording it made, which no rule filed and nobody put in a space, the model
    /// for tags and spaces picks one of the user's spaces for it, or none. Per device, never synced; on by default.
    public var suggestSpace: Bool { didSet { defaults.set(suggestSpace, forKey: fakeKeyPrefix + Key.suggestSpace) } }
    /// "Write tag descriptions with AI" on this device (Manage Tags → Options, `tag-sections.md`): after this device
    /// makes a recording's first summary, the model for tags and spaces writes or refreshes the description of the
    /// recording's tags and space (`TagDescriptionPolicy`). Per device, never synced; on by default. Never touches a
    /// description typed by hand.
    public var describeTags: Bool { didSet { defaults.set(describeTags, forKey: fakeKeyPrefix + Key.describeTags) } }
    /// "Find sections automatically" on this device (Manage Tags → Options, `tag-sections.md`): after this device makes
    /// the first summary of a recording of 10 minutes or more, a model whose context fits the whole transcript splits
    /// it into sections. Per device, never synced; on by default.
    public var findSections: Bool { didSet { defaults.set(findSections, forKey: fakeKeyPrefix + Key.findSections) } }
    /// The model for tags and spaces on this device (Liam, 2026-12-18): "" picks by itself (Claude Haiku 5.5 while a
    /// Claude key is here, else the summary's own model), `smallJobsSame` is always the summary's own model, and any
    /// other value is a Claude model id. Per device, never synced.
    public var smallJobsModel: String {
        didSet { defaults.set(smallJobsModel, forKey: fakeKeyPrefix + Key.smallJobsModel) }
    }
    public static let smallJobsAuto = ""
    public static let smallJobsSame = "same"
    /// "Ask to record calls" on this Mac (Settings → Recording): when another app starts a call, a prompt asks whether
    /// to record it (`CallPromptRules`). Per Mac, never synced; the iPhone never reads it. Default
    /// `defaultAskToRecordCalls`; the key is written only when the switch flips.
    public var askToRecordCalls: Bool {
        didSet { defaults.set(askToRecordCalls, forKey: fakeKeyPrefix + Key.askToRecordCalls) }
    }
    /// On, as the approved mock-up's Settings → Meetings showed it (decided 2026-12-14).
    public static let defaultAskToRecordCalls = true
    /// Model server addresses the user added on this Mac (Settings → Summaries → Add a Server Address…, M3), beside the
    /// three standard ports Transcribe looks at by itself. Per Mac, never synced: an address never leaves the device.
    public var localServerAddresses: [String] {
        didSet { defaults.set(localServerAddresses, forKey: fakeKeyPrefix + Key.localServerAddresses) }
    }
    /// The kind of server found at each address (`ServerKind` raw values by address, D22), remembered once known so a
    /// failed look never makes a second row. Per Mac, never synced.
    public var serverKinds: [String: String] {
        didSet { defaults.set(serverKinds, forKey: fakeKeyPrefix + Key.serverKinds) }
    }
    /// The answer to "Open {App} when Transcribe needs it?" per server kind (`ServerAppAnswer` raw values: `ask`,
    /// `open`, `never`; D23). Per Mac, never synced.
    public var serverApps: [String: String] {
        didSet { defaults.set(serverApps, forKey: fakeKeyPrefix + Key.serverApps) }
    }
    /// The milestone 1 settings were moved into the model list's keys (`ModelSettingsMigration`). Bookkeeping, not a
    /// user setting.
    public var modelListMigrated: Bool {
        get { defaults.bool(forKey: fakeKeyPrefix + Key.modelListMigrated) }
        set { defaults.set(newValue, forKey: fakeKeyPrefix + Key.modelListMigrated) }
    }
    /// The model a Mac chose before the list (milestone 1's `localModelName`): put at the top of the list the first time
    /// this Mac reports it, then cleared (M3). nil when there is none. Bookkeeping, not a user setting.
    public var pinFirstWhenFound: String? {
        get { defaults.string(forKey: fakeKeyPrefix + Key.pinFirstWhenFound) }
        set { defaults.set(newValue, forKey: fakeKeyPrefix + Key.pinFirstWhenFound) }
    }
    /// `pinFirstWhenFound` is dropped after this date (the move + 30 days).
    public var pinFirstUntil: Date? {
        get { defaults.object(forKey: fakeKeyPrefix + Key.pinFirstUntil) as? Date }
        set { defaults.set(newValue, forKey: fakeKeyPrefix + Key.pinFirstUntil) }
    }

    // MARK: The redesign of 2026-12-16 (`redesign-skeleton.md`; per device, never synced)

    /// The space chosen in the space switcher, shared by Recordings, People and Search; nil = All (`spaces.md`). A
    /// space deleted here or on another device reads as All where it is used.
    ///
    /// Setting it (All or a space) leaves No space; `spaceSelection` is the whole choice.
    public var selectedSpaceID: UUID? {
        didSet {
            defaults.set(selectedSpaceID?.uuidString, forKey: Key.selectedSpaceID)
            if selectsNoSpace { selectsNoSpace = false }
        }
    }
    /// Recordings shows the recordings in no space (`SpaceSelection.noSpace`); `selectedSpaceID` is nil then, so People
    /// and Search read All. Set through `spaceSelection`.
    public private(set) var selectsNoSpace: Bool {
        didSet { defaults.set(selectsNoSpace, forKey: Key.selectsNoSpace) }
    }
    /// The space switcher's whole choice: All, a space, or No space (`SpaceSelection`, space options of 2026-12-18).
    public var spaceSelection: SpaceSelection {
        get {
            if let id = selectedSpaceID { return .space(id) }
            return selectsNoSpace ? .noSpace : .all
        }
        set {
            switch newValue {
            case .all: selectedSpaceID = nil
            case .space(let id): selectedSpaceID = id
            case .noSpace:
                selectedSpaceID = nil
                selectsNoSpace = true
            }
        }
    }
    /// A space's page has been opened once, so its explainer paragraph no longer shows (`spaces.md`). Default false.
    public var spaceExplainerSeen: Bool { didSet { defaults.set(spaceExplainerSeen, forKey: Key.spaceExplainerSeen) } }
    /// The user has discarded a voice once, so People's discard footnote no longer shows (`people.md`). Default false.
    public var discardHintSeen: Bool { didSet { defaults.set(discardHintSeen, forKey: Key.discardHintSeen) } }
    /// "Let Claude read recordings in no space" (Mac, Settings → Claude; `spaces.md`). Per Mac, never synced.
    public var claudeReadsNoSpace: Bool {
        didSet { defaults.set(claudeReadsNoSpace, forKey: fakeKeyPrefix + Key.claudeReadsNoSpace) }
    }
    public static let defaultClaudeReadsNoSpace = true
    /// People's "Unnamed voices" section is collapsed (`people.md`, tranche 2.4). Default false (open).
    public var peopleUnnamedCollapsed: Bool {
        didSet { defaults.set(peopleUnnamedCollapsed, forKey: Key.peopleUnnamedCollapsed) }
    }
    /// The Mac Settings pane shown last (`MacSettingsPane.rawValue`; read through `SettingsPanes.restored(_:)`). Per
    /// Mac, never synced; nil = Overview.
    public var macSettingsPane: String? {
        didSet { defaults.set(macSettingsPane, forKey: fakeKeyPrefix + Key.macSettingsPane) }
    }

    // MARK: The glass build of 2026-12-19 (per device, never synced, each behind `fakeKeyPrefix`)

    /// The one-time "Who’s speaking?" prompt is over on this device (`NamingCoach`): set by the first naming save
    /// anywhere, and by Not now. Default false.
    public var namingCoachDone: Bool {
        didSet { defaults.set(namingCoachDone, forKey: fakeKeyPrefix + Key.namingCoachDone) }
    }
    /// The line "Recognised Karan automatically." has been shown once on this device (`NamingCoach.recognisedLine`).
    /// Default false.
    public var firstAutoLabelSeen: Bool {
        didSet { defaults.set(firstAutoLabelSeen, forKey: fakeKeyPrefix + Key.firstAutoLabelSeen) }
    }
    /// The Mac transcript's inspector is open (`TranscriptInspectorState.isOpen`). Per Mac; default true.
    public var macInspectorOpen: Bool {
        didSet { defaults.set(macInspectorOpen, forKey: fakeKeyPrefix + Key.macInspectorOpen) }
    }
    public static let defaultMacInspectorOpen = true
    /// The inspector's tab shown last (`TranscriptInspectorTab.rawValue`; read through
    /// `TranscriptInspectorState(isOpen:tabRaw:)`). Per Mac; default "summary".
    public var macInspectorTab: String {
        didSet { defaults.set(macInspectorTab, forKey: fakeKeyPrefix + Key.macInspectorTab) }
    }
    public static let defaultMacInspectorTab = "summary"
    /// The Mac window's sidebar is hidden (View → Hide Sidebar). Per Mac; default false.
    public var macSidebarHidden: Bool {
        didSet { defaults.set(macSidebarHidden, forKey: fakeKeyPrefix + Key.macSidebarHidden) }
    }

    /// The kept answer for a server app kind (D23): `ask` when there is none, or one this build does not know.
    public func serverAppAnswer(_ kind: ServerKind) -> ServerAppAnswer {
        serverApps[kind.rawValue].flatMap(ServerAppAnswer.init(rawValue:)) ?? .ask
    }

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

    /// Always-on was turned off with Keep Until It Expires (issue #109): the buffer stays on the device while the setting
    /// is off, pruned by the window, and can still be saved from Settings → Always-on. Cleared by turning it on again,
    /// by Delete All and once nothing is left. Bookkeeping, not a user setting; per device, never synced.
    public var alwaysOnKeptWhileOff: Bool {
        get { defaults.bool(forKey: alwaysOnKeptWhileOffKey) }
        set { defaults.set(newValue, forKey: alwaysOnKeptWhileOffKey) }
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
        macListWidth = (defaults.object(forKey: Key.macListWidth) as? Double).map { CGFloat($0) } ?? Self.macListWidthDefault
        tagIconStyle = defaults.string(forKey: Key.tagIcons).flatMap(TagIconStyle.init(rawValue:)) ?? .emoji
        autoCopy = defaults.string(forKey: Key.autoCopy).flatMap(CopyFormat.init(rawValue:)) ?? Self.defaultAutoCopy
        syncEnabled = defaults.object(forKey: Key.syncEnabled) as? Bool ?? false
        recordingSource = defaults.string(forKey: Key.recordingSource).flatMap(CaptureSources.init(rawValue:))
            ?? Self.defaultRecordingSource
        macAudioExplained = defaults.object(forKey: Key.macAudioExplained) as? Bool ?? false
        macAudioFallbackSeen = defaults.object(forKey: Key.macAudioFallbackSeen) as? Bool ?? false
        unnamedVoicesExpanded = defaults.object(forKey: Key.unnamedVoicesExpanded) as? Bool ?? false
        syncAudio = defaults.object(forKey: Key.syncAudio) as? Bool ?? syncAudioDefault
        alwaysOn = defaults.object(forKey: fakeKeyPrefix + Key.alwaysOn) as? Bool ?? false
        alwaysOnWindow = defaults.string(forKey: fakeKeyPrefix + Key.alwaysOnWindow).flatMap(AlwaysOnWindow.init(rawValue:))
            ?? .hour
        autoSummaries = defaults.object(forKey: fakeKeyPrefix + Key.autoSummaries) as? Bool ?? autoSummariesDefault
        suggestTags = defaults.object(forKey: fakeKeyPrefix + Key.suggestTags) as? Bool ?? true
        suggestSpace = defaults.object(forKey: fakeKeyPrefix + Key.suggestSpace) as? Bool ?? true
        describeTags = defaults.object(forKey: fakeKeyPrefix + Key.describeTags) as? Bool ?? true
        findSections = defaults.object(forKey: fakeKeyPrefix + Key.findSections) as? Bool ?? true
        smallJobsModel = defaults.string(forKey: fakeKeyPrefix + Key.smallJobsModel) ?? Self.smallJobsAuto
        askToRecordCalls = defaults.object(forKey: fakeKeyPrefix + Key.askToRecordCalls) as? Bool ?? Self.defaultAskToRecordCalls
        localServerAddresses = defaults.stringArray(forKey: fakeKeyPrefix + Key.localServerAddresses) ?? []
        serverKinds = defaults.dictionary(forKey: fakeKeyPrefix + Key.serverKinds) as? [String: String] ?? [:]
        serverApps = defaults.dictionary(forKey: fakeKeyPrefix + Key.serverApps) as? [String: String] ?? [:]
        selectedSpaceID = defaults.string(forKey: Key.selectedSpaceID).flatMap(UUID.init(uuidString:))
        selectsNoSpace = defaults.object(forKey: Key.selectsNoSpace) as? Bool ?? false
        spaceExplainerSeen = defaults.object(forKey: Key.spaceExplainerSeen) as? Bool ?? false
        discardHintSeen = defaults.object(forKey: Key.discardHintSeen) as? Bool ?? false
        claudeReadsNoSpace = defaults.object(forKey: fakeKeyPrefix + Key.claudeReadsNoSpace) as? Bool
            ?? Self.defaultClaudeReadsNoSpace
        macSettingsPane = defaults.string(forKey: fakeKeyPrefix + Key.macSettingsPane)
        peopleUnnamedCollapsed = defaults.object(forKey: Key.peopleUnnamedCollapsed) as? Bool ?? false
        namingCoachDone = defaults.object(forKey: fakeKeyPrefix + Key.namingCoachDone) as? Bool ?? false
        firstAutoLabelSeen = defaults.object(forKey: fakeKeyPrefix + Key.firstAutoLabelSeen) as? Bool ?? false
        macInspectorOpen = defaults.object(forKey: fakeKeyPrefix + Key.macInspectorOpen) as? Bool
            ?? Self.defaultMacInspectorOpen
        macInspectorTab = defaults.string(forKey: fakeKeyPrefix + Key.macInspectorTab) ?? Self.defaultMacInspectorTab
        macSidebarHidden = defaults.object(forKey: fakeKeyPrefix + Key.macSidebarHidden) as? Bool ?? false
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
