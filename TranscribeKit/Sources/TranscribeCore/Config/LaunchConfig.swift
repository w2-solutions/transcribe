import Foundation

public enum SeedName: String, Sendable, CaseIterable {
    case firstRun, empty, library, twoSpeakersUnnamed, askKaran, processingHeld, failedProcessing
    case shortKaran        // library + G: an unnamed 6.2 s voice that is Karan in another setting
    case karanFromIPhone   // library, with Karan's samples and his source recordings heard on an iPhone (§7)
    case voiceGroups       // library + Tom: three sound groups on this device, one on an iPad, a saved label
    case voiceGroupsCalls  // voiceGroups + a Teams call recorded with Mac audio: Tom's call group, labelled "Teams"
    case summaries         // library + D and E, summaries of every kind, and a Mac that makes them (`Seeds`)
    case modelsSyncOff     // library + `modelsAcrossDevices`' other devices, stored here, for the model list with sync off
    case voiceTags         // voiceGroups + tags on saved voices (V11): Karan Work and Ideas, Tom Work and Personal
    case canvas            // the redesign boards' library (V11 spaces; `home-timeline.md` "Seed", `Seeds+Canvas.swift`)
}
public enum FakeScriptName: String, Sendable, CaseIterable {
    case newVoices, knownVoices, askKaran, noSpeech, failSeparation, holdAtSeparating
    case longTalk          // 90 s of unbroken speech: fills the live transcript on the recording screen
    case callVoices        // a call: Liam on the microphone, Karan through Mac audio, and a voice heard on both
}
/// A fake sync scenario for UI tests (`TRANSCRIBE_SYNC=fake:<scenario>`, §8.6). UI tests never touch CloudKit.
public enum FakeSyncScenario: String, Sendable, CaseIterable {
    case fresh, remoteLibrary
    /// `remoteLibrary` with the iPhone's audio in iCloud too: each recording's blob and its marker.
    case remoteLibraryWithAudio
    case signedOut, accountSwitched, zoneRemoved, duplicateKaran, massDelete
    /// Run with the `summaries` seed on a device that cannot make summaries (`TRANSCRIBE_LLM=ineligible`): the Mac's
    /// `Device` record (ready, last active 2 hours ago) is in iCloud and already known here, so a recording without a
    /// summary waits for the Mac from the first frame.
    case summaryWaitingForMac
    /// Run with the `empty` seed, like `remoteLibrary`: the iPhone's library is in iCloud, recording B with a summary
    /// the Mac made, and the Mac's `Device` record (ready, active 5 minutes ago), so A and C show the Mac making theirs.
    case summaryFromMac
    /// The model list across devices (`model-providers.md` §8 "Fake runs"): a "MacBook Pro" with Apple's model and
    /// qwen3:14b ready, an iPhone with Apple Intelligence off seen 3 hours ago, an older Mac that reports no models
    /// (its summarizer ready), and the account's choices: an order at rev 3, one removed row and custom instructions.
    case modelsAcrossDevices
}
/// What this device can do about summaries in a fake-engine or UI-test run (`TRANSCRIBE_SUMMARIZER`): `ready` (the fake
/// model is available) or `unsupported` (it cannot run here, as on an iPhone 15). `TRANSCRIBE_LLM` wins when both are set.
public enum FakeSummarizer: String, Sendable, CaseIterable {
    case ready, unsupported

    /// The fake model's behaviour this state stands for.
    public var languageBehaviour: FakeLanguageBehaviour {
        switch self {
        case .ready: .available
        case .unsupported: .ineligible
        }
    }
}
/// A fake sharing scenario for UI tests (`TRANSCRIBE_SHARING`, read only with `-uiTesting`, `sharing-ui.md` "Testing"): the fake
/// iCloud with share zones, people and senders (`FakeCloud+SharingScenarios.swift`). It brings its own sync scenario
/// (`TRANSCRIBE_SYNC` is ignored with it). UI tests never touch CloudKit.
public enum FakeSharingScenario: String, Sendable, CaseIterable {
    /// The `library` seed with sync on: Sam has accepted, with 💼 Work at the transcript level and A at the audio
    /// level; Alex is invited and has not accepted, with B at the summary level.
    case owner
    /// `owner` with sync off: sharing is paused.
    case ownerSyncOff
    /// `owner` with the owner's iCloud full: Sam's copies cannot be written.
    case ownerQuota
    /// An empty library and sync off: Sam shares with this account (A at the transcript level, with Sam's summary; B
    /// at the transcript level, no summary; C at the summary level; D at the audio level, its audio in iCloud) and
    /// Priya shares "Budget review" (transcript), both accepted before (the sender rows are in `Sharing.store` from
    /// the start).
    case recipient
    /// `recipient` with this account's own summary of Sam's B, and Sam's summary of B made after it: both show, the
    /// own one first (M25).
    case recipientBoth
    /// An empty library and sync off: Sam's share of `recipient` (A, B, C) with this account invited and not accepted,
    /// and no sender yet: accepting from an invitation (`TRANSCRIBE_SHARE_INVITE=pending`) or a pasted link.
    case recipientInvited
    /// Run with the `canvas` seed (`FakeCloud+CanvasSharing.swift`): sync on, Sam accepted this account's share (all of
    /// Work, and the site handover), and Sam's "Quote for the deck" shared with this account.
    case canvas
}
/// The invitation a UI-test run finds waiting when it opens (`TRANSCRIBE_SHARE_INVITE`): one from Sam (`pending`), the
/// account's own share (`ownShare`), or one that has ended (`ended`).
public enum FakeShareInvite: String, Sendable, CaseIterable {
    case pending, ownShare, ended
}
/// A w2solutions.ai invite link a UI-test run is opened with at launch (`TRANSCRIBE_INVITE_LINK`), as the scene or app
/// delegate would pass a universal link on: Sam's share with this account (`pending`), or the invite page with a token
/// that is no share link (`notAnInvite`) (contact-sharing.md "Release 2: the link, the invite page and accepting").
public enum FakeInviteLink: String, Sendable, CaseIterable {
    case pending, notAnInvite
}
/// When the fake sender withdraws (`TRANSCRIBE_SHARING_WITHDRAW_WHEN`), instead of a fixed time after launch: a second
/// after a shared transcript is on screen (`open`), after playback has started (`playing`), or after a shared copy's
/// chat was opened (`chat`); or 8 s after the iPhone Library's Shared with me entry row shows a sender with copies (`listed`).
public enum FakeSharingWithdrawWhen: String, Sendable, CaseIterable {
    case open, playing, chat, listed
}
/// The network a fake-engine or UI-test run pretends to be on (`TRANSCRIBE_NETWORK`), for audio sync's network rules.
public enum FakeNetwork: String, Sendable {
    case wifi, cellular, lowData, offline
}
public enum FakeSpeed: String, Sendable, CaseIterable { case instant, demo, frozen }
/// How Mac audio behaves in a fake-engine recording (`TRANSCRIBE_MAC_AUDIO`): it records (`granted`), delivers only
/// silence so the "No sound from Mac audio" notice comes after 5 s (`silent`, as when access is off), delivers only
/// silence with the Mac's output muted so the "Your Mac's sound is muted" notice comes after 5 s (`muted`), stops after
/// 3 s (`lost`: a notice in a Both recording, a pause when Mac audio is all there is), or does not exist
/// (`unavailable`, as on an iPhone).
public enum FakeMacAudio: String, Sendable, CaseIterable { case granted, silent, muted, lost, unavailable }
public enum FakeModelState: String, Sendable, CaseIterable { case installed, missing }
/// How the fake language model behaves (`TRANSCRIBE_LLM`, fake engine and UI tests only; `FakeLanguageProvider` in
/// TranscribeFakes plays it out).
public enum FakeLanguageBehaviour: String, Sendable, CaseIterable {
    /// Available, default scripted replies.
    case available
    /// Apple's model cannot run on this device (an iPhone 15).
    case ineligible
    /// Apple Intelligence is turned off.
    case notEnabled
    /// The model is still downloading or getting ready.
    case notReady
    /// Every call refuses.
    case refuse
    /// Every plain-text call loops (the guard cuts it); every draft fails with `.repetition`; chat loops.
    case loop
    /// 1 s per call and per snapshot.
    case slow
    /// 8 s per call and 1 s per snapshot: a job still ends, but late enough for a UI test to open a menu while it runs
    /// (M14 review: with `slow` the remake had usually ended by then). A chat answer takes 3 s a snapshot (M16), so a
    /// UI test can read part of it and press Stop.
    case lingering
    /// Every call fails with a transient error.
    case fail
    /// No call ever finishes.
    case hold
}

/// A page of Settings that a launch route (`settings:<page>`) or `Route.settingsPage` opens (the redesign of
/// 2026-12-16, `settings-redesign.md`). The iPhone pushes it over the Settings root (`SettingsRedesignPageView`):
/// `recording`, `general`, `icloud`, `sharing`, `alwaysOn`, `about` and `troubleshooting` are pages of their own,
/// `summaries` and `models` both open the Summaries page (the model list is on it), `summaryInstructions` is its own
/// page, and the Mac-only `shortcuts`, `claude` and `updates` open the root. The Mac selects a pane of its Settings
/// window (`MacSettingsPane(_:)`): each name its own pane, except `troubleshooting` and `updates` → About and `models`
/// and `summaryInstructions` → Summaries.
public enum SettingsPage: String, Sendable, CaseIterable, Hashable {
    case icloud, alwaysOn, troubleshooting, general, recording, shortcuts, claude, updates, about, summaries
    /// Settings → Sharing (`sharing-ui.md`): an iPhone page pushed over the root, the Mac's Sharing pane.
    case sharing
    /// The model list and the summary instructions (`model-providers.md` §8): on the iPhone, `models` opens the
    /// Summaries page and `summaryInstructions` the Instructions page; on the Mac, both open the Summaries pane.
    case models, summaryInstructions
}

public enum LaunchRoute: Sendable, Equatable {
    case library, recording, voices, settings, modelSettings, attributions
    case settingsPage(SettingsPage)        // "settings:icloud"
    case transcript(String)                 // "latest" or library index "0", "1", …
    case nameSpeaker(String, SpeakerKey)    // "latest:S2"
    case voice(String)                      // profile name, case-insensitive
    /// The transcript with its chat open (`summaries-ui.md` "Decisions: chat UI"): the iPhone's sheet, the Mac's
    /// inspector. "latest" or a library index, as `transcript`.
    case chat(String)                       // "chat:latest", "chat:0"
    /// Shared with me (`sharing-ui.md` "Recipient screens"): the iPhone's screen, the Mac's first sender in the sidebar.
    case sharedWithMe                       // "shared"
    /// A copy shared with this account, by its place in the Shared with me lists (senders by name, each newest first,
    /// counted across senders from 0): the iPhone pushes it over Shared with me, the Mac selects its sender and it.
    case sharedItem(Int)                    // "shared:1"
    /// Manage Spaces (`spaces.md`, redesign of 2026-12-16).
    case manageSpaces                       // "spaces"
    /// A space's page, by its name (case-insensitive; Manage Spaces when no space has it).
    case space(String)                      // "space:Work"
    /// Parses TRANSCRIBE_ROUTE: library | recording | voices | settings | settings:<page> | models | attributions |
    /// transcript:<latest|n> | name:<latest|n>:<key> | voice:<name> | chat:<latest|n> | shared | shared:<n> | spaces | space:<name>. An
    /// unknown settings page, or a shared item that is not a number from 0, is no route.
    public init?(_ raw: String) {
        let p = raw.split(separator: ":", maxSplits: 2).map(String.init)
        switch p.first {
        case "library": self = .library
        case "recording": self = .recording
        case "voices": self = .voices
        case "settings" where p.count == 1: self = .settings
        case "settings" where p.count == 2:
            guard let page = SettingsPage(rawValue: p[1]) else { return nil }
            self = .settingsPage(page)
        case "models": self = .modelSettings
        case "attributions": self = .attributions
        case "transcript" where p.count == 2: self = .transcript(p[1])
        case "name" where p.count == 3: self = .nameSpeaker(p[1], p[2])
        case "voice" where p.count == 2: self = .voice(p[1])
        case "chat" where p.count == 2: self = .chat(p[1])
        case "shared" where p.count == 1: self = .sharedWithMe
        case "shared" where p.count == 2:
            guard let n = Int(p[1]), n >= 0 else { return nil }
            self = .sharedItem(n)
        case "spaces" where p.count == 1: self = .manageSpaces
        case "space" where p.count == 2: self = .space(p[1])
        default: return nil
        }
    }
}

/// One model server of a fake run (`TRANSCRIBE_LOCAL_SERVERS`): its kind, and its models with their status in the order
/// they were found.
public struct FakeLocalServer: Sendable, Equatable {
    public struct Model: Sendable, Equatable {
        public var name: String
        public var status: RowStatus
        public init(name: String, status: RowStatus) { self.name = name; self.status = status }
    }
    public var kind: ServerKind
    public var models: [Model]
    public init(kind: ServerKind, models: [Model]) { self.kind = kind; self.models = models }
}

/// A call the Mac plays out instead of detecting one (`TRANSCRIBE_CALL_PROMPT`), so the call prompt can be seen and
/// tested with no call: `<bundle id>[,after:<seconds>][,ends:<seconds>][,offscreen]`.
public struct FakeCall: Sendable, Equatable {
    /// The bundle id the call's process reports, such as `com.microsoft.teams2`.
    public var bundleID: String
    /// Seconds after launch the call starts (0 to 600; 1 when left out).
    public var after: Int
    /// Seconds after it starts that it ends (1 to 3,600); nil: it goes on.
    public var ends: Int?
    /// For screenshots: the prompt is put past the main screen's right edge with a 20 pt sliver left on it, and may be
    /// taken by `screencapture -l`, so the Mac's own screen shows next to nothing.
    public var offScreen: Bool
}

public struct LaunchConfig: Sendable, Equatable {
    public static let argUseFakeEngine = "-useFakeEngine"
    public static let argUITesting = "-uiTesting"
    public static let envSeed = "TRANSCRIBE_SEED"
    public static let envScript = "TRANSCRIBE_SCRIPT"
    public static let envSpeed = "TRANSCRIBE_SPEED"
    public static let envModels = "TRANSCRIBE_MODELS"
    public static let envNow = "TRANSCRIBE_NOW"        // ISO-8601, e.g. 2026-11-18T14:31:00+11:00
    public static let envRoute = "TRANSCRIBE_ROUTE"
    public static let envMic = "TRANSCRIBE_MIC"        // granted | denied | undetermined
    public static let envChannel = "TRANSCRIBE_CHANNEL" // iphone | ipad | mac (fake engine and UI tests only)
    public static let envSync = "TRANSCRIBE_SYNC"       // off | fake:<FakeSyncScenario> (fake engine and UI tests only)
    public static let envMCP = "TRANSCRIBE_MCP"                    // on (fake engine and UI tests only)
    public static let envMCPAutoAllow = "TRANSCRIBE_MCP_AUTO_ALLOW" // on (fake engine and UI tests only)
    public static let envMCPTestPort = "TRANSCRIBE_MCP_TEST_PORT"  // 1–65535
    public static let envUpdateAvailable = "TRANSCRIBE_UPDATE_AVAILABLE" // a version, e.g. 9.9.9 (fake engine and UI tests only)
    public static let envSource = "TRANSCRIBE_SOURCE"              // microphone | both | macAudio (fake engine and UI tests only)
    public static let envMacAudio = "TRANSCRIBE_MAC_AUDIO"         // granted | silent | muted | lost | unavailable (fake engine only)
    public static let envNetwork = "TRANSCRIBE_NETWORK"    // wifi | cellular | lowData | offline (fake engine and UI tests only)
    public static let envSyncAudio = "TRANSCRIBE_SYNC_AUDIO"  // "off": the switch starts off; "intro": the one-time
                                                              // notice may show (fake engine and UI tests only)
    public static let envShortcuts = "TRANSCRIBE_SHORTCUTS"        // sim (fake engine and UI tests only)
    public static let envAlwaysOn = "TRANSCRIBE_ALWAYS_ON"         // on,consent,buffer:<1-120> (fake engine and UI tests only)
    public static let envAlwaysOnFact = "TRANSCRIBE_ALWAYS_ON_FACT" // one of `alwaysOnFacts` (fake engine and UI tests only)
    public static let envLLM = "TRANSCRIBE_LLM"                    // a `FakeLanguageBehaviour` (fake engine and UI tests only)
    public static let envLLMContext = "TRANSCRIBE_LLM_CONTEXT"     // the fake model's context in tokens, 1024–65536
                                                                   // (fake engine and UI tests only)
    public static let envSummaries = "TRANSCRIBE_SUMMARIES"        // off (fake engine and UI tests only)
    public static let envSummarizer = "TRANSCRIBE_SUMMARIZER"      // ready | unsupported (fake engine and UI tests only)
    public static let envLocalServers = "TRANSCRIBE_LOCAL_SERVERS" // ollama:qwen3:14b=ready,gemma3:12b;lmstudio:qwen/qwen3-8b=notLoaded
                                                                   // (fake engine and UI tests only)
    public static let envServerApps = "TRANSCRIBE_SERVER_APPS"     // ollama,lmstudio: the server apps the fake opener
                                                                   // calls installed (fake engine and UI tests only)
    public static let envCompletingHold = "TRANSCRIBE_COMPLETING_HOLD" // seconds, 1–30 (UI tests only)
    public static let envToastHold = "TRANSCRIBE_TOAST_HOLD" // seconds, 1–30 (UI tests only)
    public static let envSharing = "TRANSCRIBE_SHARING"            // a `FakeSharingScenario` (UI tests only)
    public static let envShareInvite = "TRANSCRIBE_SHARE_INVITE"   // pending | ownShare | ended (UI tests only)
    public static let envInviteLink = "TRANSCRIBE_INVITE_LINK"     // pending | notAnInvite (UI tests only)
    public static let envSharingWithdraw = "TRANSCRIBE_SHARING_WITHDRAW" // seconds, 1–600 (UI tests only)
    public static let envSharingFetchFails = "TRANSCRIBE_SHARING_FETCH_FAILS" // 1 (UI tests only)
    public static let envSharingWithdrawWhen = "TRANSCRIBE_SHARING_WITHDRAW_WHEN" // open | playing | chat | listed (UI tests only)
    public static let envSharingWithdrawOne = "TRANSCRIBE_SHARING_WITHDRAW_ONE" // 1 (UI tests only)
    public static let envSharingLowerOne = "TRANSCRIBE_SHARING_LOWER_ONE" // 1 (UI tests only)
    public static let envCallPrompt = "TRANSCRIBE_CALL_PROMPT"     // a `FakeCall` (fake engine and UI tests, DEBUG only)
    /// DEBUG only: `-callDetectionLive` runs real call detection in a fake-engine run, so the call prompt can be tried on
    /// a real call without the real library.
    public static let argCallDetectionLive = "-callDetectionLive"
    /// The seconds `TRANSCRIBE_CALL_PROMPT` accepts before its call starts, and before it ends.
    public static let fakeCallAfterRange = 0...600
    public static let fakeCallEndsRange = 1...3_600
    /// The fake model's context sizes `TRANSCRIBE_LLM_CONTEXT` accepts.
    public static let llmContextRange = 1_024...65_536
    /// DEBUG only: honour the always-on setting in a Debug build running the real engine.
    public static let argAlwaysOnDebug = "-alwaysOnDebug"
    /// DEBUG only: `-alwaysOnSessionMode measurement|default` forces the iPhone's always-on session mode.
    public static let argAlwaysOnSessionMode = "-alwaysOnSessionMode"
    /// What `TRANSCRIBE_ALWAYS_ON_FACT` may name (design §16): the fake capture plays `call`, `micSilent`,
    /// `noBuiltInMic` and `cannotMix`; the fake conditions `lowPower`, `hot` and `storage`; the environment `otherCopy`.
    public static let alwaysOnFacts: Set<String> = ["call", "lowPower", "hot", "storage", "noBuiltInMic", "otherCopy",
                                                    "cannotMix", "micSilent"]
    /// The longest buffer `TRANSCRIBE_ALWAYS_ON=buffer:<minutes>` seeds.
    public static let alwaysOnBufferMaxMinutes = 120

    public var useFakeEngine: Bool
    public var uiTesting: Bool
    public var seed: SeedName?
    public var script: FakeScriptName       // default .newVoices
    public var speed: FakeSpeed             // default: .instant if uiTesting else .demo
    public var models: FakeModelState       // default .installed, but .missing when seed == .firstRun and env unset
    public var now: Date?                   // frozen clock when set
    public var route: LaunchRoute?
    public var mic: MicPermission           // default .granted (fake engine only)
    /// Overrides `CaptureChannel.current` throughout the store. Read only with the fake engine or `-uiTesting`, so a
    /// stray environment variable can never relabel the real library's voices.
    public var channel: String?
    /// The fake sync scenario (`TRANSCRIBE_SYNC=fake:<scenario>`); nil = off. Read only with the fake engine or
    /// `-uiTesting`, like `channel`.
    public var sync: FakeSyncScenario?
    /// Claude access for this session only (`TRANSCRIBE_MCP=on`, with a throwaway port, and optionally every pairing
    /// request allowed at once, for the smoke script, UI tests and the helper's fake launch). Read only with the fake
    /// engine or `-uiTesting`, like `channel`, and never saved. The Mac app honours these only in DEBUG builds.
    public var mcpOn: Bool
    public var mcpAutoAllow: Bool
    public var mcpTestPort: UInt16?
    /// The Mac's "Update available" reminder for this session only, as if a scheduled check had found this version
    /// (`TRANSCRIBE_UPDATE_AVAILABLE=9.9.9`, digits and dots). Read only with the fake engine or `-uiTesting`, like
    /// `channel`; the Mac app honours it only in DEBUG builds, never starts Sparkle for it and never saves it.
    public var updateAvailable: String?
    /// What to record from (`TRANSCRIBE_SOURCE`), as if picked in Settings → Recording; nil leaves the saved choice.
    /// Read only with the fake engine or `-uiTesting`, like `channel`; the app applies it only in UI tests, whose
    /// settings are a fresh suite of their own, so it never changes this Mac's defaults.
    public var source: CaptureSources?
    /// How the fake engine's Mac audio behaves (`TRANSCRIBE_MAC_AUDIO`; default `granted`). Read only with the fake
    /// engine or `-uiTesting`; the real engine ignores it.
    public var macAudio: FakeMacAudio
    /// The network audio sync sees (`TRANSCRIBE_NETWORK`); nil = the real one. Read only with the fake engine or
    /// `-uiTesting`, like `channel`.
    public var network: FakeNetwork?
    /// "Sync audio" starts off for this run (`TRANSCRIBE_SYNC_AUDIO=off`). Read only with the fake engine or
    /// `-uiTesting`, like `channel`.
    public var syncAudioOff: Bool
    /// The one-time "Audio now syncs with iCloud" notice may show in this run (`TRANSCRIBE_SYNC_AUDIO=intro`), for the
    /// notice's UI tests. Read only with the fake engine or `-uiTesting`, like `channel`.
    public var syncAudioIntro: Bool
    /// The Mac's global shortcuts simulated for this session (`TRANSCRIBE_SHORTCUTS=sim`): a Shortcut Simulation menu
    /// stands in for the keys. Read only with the fake engine or `-uiTesting`, like `channel`, and never saved; the Mac
    /// app honours it only in DEBUG builds. A simulated session never registers system shortcuts, never posts events
    /// and never touches the general pasteboard.
    public var shortcutSimulation: Bool
    /// Always-on starts on with its consent seen (`TRANSCRIBE_ALWAYS_ON=on`). Honoured in UI tests only, whose settings
    /// are a fresh suite of their own, so it never changes this device's defaults.
    public var alwaysOnOn: Bool
    /// Always-on starts off with its consent not yet seen (`TRANSCRIBE_ALWAYS_ON=consent`), so the switch opens the
    /// consent sheet. Read only with the fake engine or `-uiTesting`; the app applies it in UI tests only.
    public var alwaysOnConsent: Bool
    /// Minutes of synthetic buffer seeded at launch, ending now (`TRANSCRIBE_ALWAYS_ON=buffer:<1-120>`), into the run's
    /// own root. Read only with the fake engine or `-uiTesting`.
    public var alwaysOnBuffer: Int?
    /// The fact the fake always-on capture, the fake conditions or the environment plays out
    /// (`TRANSCRIBE_ALWAYS_ON_FACT`, one of `alwaysOnFacts`). Read only with the fake engine or `-uiTesting`, in DEBUG
    /// builds; Release ignores it.
    public var alwaysOnFact: String?
    /// `-alwaysOnDebug`: a Debug build running the real engine honours the always-on setting. Read only in DEBUG builds;
    /// Release ignores it (always-on is always in a Release build).
    public var alwaysOnDebug: Bool
    /// `-alwaysOnSessionMode measurement|default`: the iPhone's always-on session tries only that mode. Read only in
    /// DEBUG builds; Release ignores it.
    public var alwaysOnSessionMode: String?
    /// How the fake language model behaves (`TRANSCRIBE_LLM`); nil = available. Read only with the fake engine or
    /// `-uiTesting`, like `channel`; the real model ignores it.
    public var llm: FakeLanguageBehaviour?
    /// The fake language model's context in tokens (`TRANSCRIBE_LLM_CONTEXT`, `llmContextRange`); nil = 4,096. Read
    /// only with the fake engine or `-uiTesting`.
    public var llmContext: Int?
    /// "Summarise recordings automatically" starts off (`TRANSCRIBE_SUMMARIES=off`): its default while its key is absent
    /// (`AppSettings.autoSummariesDefault`). Read only with the fake engine or `-uiTesting`, like `channel`; UI tests
    /// have settings of their own and a plain fake-engine run keeps its summary keys under "fake.", so it never changes
    /// the installed app's switch.
    public var summariesOff: Bool
    /// What this device can do about summaries (`TRANSCRIBE_SUMMARIZER=ready|unsupported`), played by the fake model:
    /// when `TRANSCRIBE_LLM` is absent, `llm` takes `languageBehaviour` from it. Read only with the fake engine or
    /// `-uiTesting`, like `channel`.
    public var summarizer: FakeSummarizer?
    /// The model servers a fake run shows on this Mac (`TRANSCRIBE_LOCAL_SERVERS`, `parseLocalServers`), played by
    /// `FakeLocalModelSource` with no network; nil without it. Read only with the fake engine or `-uiTesting`: no other
    /// run ever gets the fake source.
    public var localServers: [FakeLocalServer]?
    /// The model servers' apps a fake run's `FakeServerAppOpener` calls installed (`TRANSCRIBE_SERVER_APPS`, a comma
    /// list of `ServerKind` names, `parseServerApps`), so Settings' "Open Ollama" and the question can be seen with no
    /// real app; none are running, and the fake opens nothing. nil without it. Read only with the fake engine or
    /// `-uiTesting`.
    public var serverApps: Set<ServerKind>?
    /// How long, in seconds, a transcript keeps its processing layout after its recording turns ready (the
    /// "completing" hold, 0.8 s without this) (`TRANSCRIBE_COMPLETING_HOLD`, 1–30, else ignored). UI tests only:
    /// `SummaryFlowTests.testNoSectionWhileProcessing` needs the hold long enough to look at (M14 review).
    public var completingHold: Int?
    /// How long, in seconds, a toast shows (2 s without this) (`TRANSCRIBE_TOAST_HOLD`, 1–30, else ignored). UI tests
    /// only: a test that reads a toast after a tap whose idle wait can outlast 2 s on a slow simulator (F1,
    /// `SummaryFlowTests.testCopySummaryFromTheCopyMenu`). Real users always get 2 s.
    public var toastHold: Int?
    /// The fake sharing scenario (`TRANSCRIBE_SHARING`); nil = no sharing in a test run. Read only with `-uiTesting`:
    /// the scenario's people, rules and sender rows are written into the run's own in-memory stores, which a plain
    /// fake-engine run does not have (its stores and switches persist), so there it would only half work.
    public var sharing: FakeSharingScenario?
    /// An invitation waiting at launch (`TRANSCRIBE_SHARE_INVITE`). Read only with `-uiTesting`.
    public var shareInvite: FakeShareInvite?
    /// An invite link opened at launch (`TRANSCRIBE_INVITE_LINK`), read through `InviteLink` like a universal link.
    /// Read only with `-uiTesting`.
    public var inviteLink: FakeInviteLink?
    /// Seconds after launch at which the fake sender withdraws what they share (`TRANSCRIBE_SHARING_WITHDRAW`, 1–600,
    /// else ignored). Read only with `-uiTesting`.
    public var sharingWithdraw: Int?
    /// The first shared-database fetch fails as offline (`TRANSCRIBE_SHARING_FETCH_FAILS=1`), so an accept goes through
    /// with no sender yet and the backoff's fetch brings the sender. Read only with `-uiTesting`.
    public var sharingFetchFails = false
    /// The fake sender withdraws once a shared transcript is open, or once playback started
    /// (`TRANSCRIBE_SHARING_WITHDRAW_WHEN`), rather than a fixed time after launch. Read only with `-uiTesting`.
    public var sharingWithdrawWhen: FakeSharingWithdrawWhen?
    /// The withdrawal (`sharingWithdraw` or `sharingWithdrawWhen`) takes only Sam's D, not every sender
    /// (`TRANSCRIBE_SHARING_WITHDRAW_ONE=1`). Read only with `-uiTesting`.
    public var sharingWithdrawOne = false
    /// In place of the withdrawal, Sam lowers only A to the summary level (`TRANSCRIBE_SHARING_LOWER_ONE=1`; with
    /// `sharingWithdrawWhen=chat`, the chat of A is dropped while open). Read only with `-uiTesting`.
    public var sharingLowerOne = false
    /// A call played out instead of detected (`TRANSCRIBE_CALL_PROMPT`, `FakeCall`), for the call prompt's UI tests and
    /// screenshots. Read only with the fake engine or `-uiTesting`, in DEBUG builds; Release ignores it.
    public var fakeCall: FakeCall?
    /// `-callDetectionLive`: a fake-engine run watches for real calls (call detection is otherwise off in fake-engine
    /// and UI-test runs). Read only in DEBUG builds; Release ignores it.
    public var callDetectionLive: Bool

    public init(arguments: [String], environment: [String: String]) {
        useFakeEngine = arguments.contains(Self.argUseFakeEngine) || environment["TRANSCRIBE_ENGINE"] == "fake"
        uiTesting = arguments.contains(Self.argUITesting)
        seed = environment[Self.envSeed].flatMap(SeedName.init(rawValue:))
        script = environment[Self.envScript].flatMap(FakeScriptName.init(rawValue:)) ?? .newVoices
        speed = environment[Self.envSpeed].flatMap(FakeSpeed.init(rawValue:)) ?? (uiTesting ? .instant : .demo)
        models = environment[Self.envModels].flatMap(FakeModelState.init(rawValue:)) ?? (seed == .firstRun ? .missing : .installed)
        now = environment[Self.envNow].flatMap { ISO8601DateFormatter().date(from: $0) }
        route = environment[Self.envRoute].flatMap(LaunchRoute.init)
        mic = environment[Self.envMic].flatMap(MicPermission.init(rawValue:)) ?? .granted
        let rawChannel = environment[Self.envChannel]?.trimmingCharacters(in: .whitespaces).lowercased()
        channel = (useFakeEngine || uiTesting) && rawChannel?.isEmpty == false ? rawChannel : nil
        sync = (useFakeEngine || uiTesting) ? Self.parseSync(environment[Self.envSync]) : nil
        let testRun = useFakeEngine || uiTesting
        mcpOn = testRun && Self.isOn(environment[Self.envMCP])
        mcpAutoAllow = testRun && Self.isOn(environment[Self.envMCPAutoAllow])
        mcpTestPort = testRun ? environment[Self.envMCPTestPort].flatMap { UInt16($0) }.flatMap { $0 == 0 ? nil : $0 } : nil
        updateAvailable = testRun ? Self.parseVersion(environment[Self.envUpdateAvailable]) : nil
        network = testRun ? environment[Self.envNetwork].flatMap {
            FakeNetwork(rawValue: $0.trimmingCharacters(in: .whitespaces))
        } : nil
        let syncAudio = environment[Self.envSyncAudio]?.trimmingCharacters(in: .whitespaces).lowercased()
        syncAudioOff = testRun && syncAudio == "off"
        syncAudioIntro = testRun && syncAudio == "intro"
        shortcutSimulation = testRun && environment[Self.envShortcuts]?.trimmingCharacters(in: .whitespaces).lowercased() == "sim"
        source = testRun ? Self.trimmed(environment[Self.envSource]).flatMap(CaptureSources.init(rawValue:)) : nil
        macAudio = (testRun ? Self.trimmed(environment[Self.envMacAudio]).flatMap(FakeMacAudio.init(rawValue:)) : nil) ?? .granted
        let alwaysOn = testRun ? Self.parseAlwaysOn(environment[Self.envAlwaysOn]) : (on: false, consent: false, buffer: nil)
        alwaysOnOn = uiTesting && alwaysOn.on
        alwaysOnConsent = alwaysOn.consent
        alwaysOnBuffer = alwaysOn.buffer
        summariesOff = testRun && Self.trimmed(environment[Self.envSummaries])?.lowercased() == "off"
        completingHold = uiTesting ? Self.trimmed(environment[Self.envCompletingHold]).flatMap { Int($0) }.flatMap {
            (1...30).contains($0) ? $0 : nil
        } : nil
        toastHold = uiTesting ? Self.trimmed(environment[Self.envToastHold]).flatMap { Int($0) }.flatMap {
            (1...30).contains($0) ? $0 : nil
        } : nil
        // UI tests only: a scenario's people, rules and sender rows go into the run's own in-memory stores, which a
        // plain fake-engine run (whose stores and switches persist in `Transcribe-Fake/`) never prepares.
        sharing = uiTesting ? Self.trimmed(environment[Self.envSharing]).flatMap(FakeSharingScenario.init(rawValue:)) : nil
        shareInvite = uiTesting ? Self.trimmed(environment[Self.envShareInvite]).flatMap(FakeShareInvite.init(rawValue:)) : nil
        inviteLink = uiTesting ? Self.trimmed(environment[Self.envInviteLink]).flatMap(FakeInviteLink.init(rawValue:)) : nil
        sharingWithdraw = uiTesting ? Self.trimmed(environment[Self.envSharingWithdraw]).flatMap { Int($0) }.flatMap {
            (1...600).contains($0) ? $0 : nil
        } : nil
        sharingFetchFails = uiTesting && Self.trimmed(environment[Self.envSharingFetchFails]) == "1"
        sharingWithdrawWhen = uiTesting
            ? Self.trimmed(environment[Self.envSharingWithdrawWhen]).flatMap(FakeSharingWithdrawWhen.init(rawValue:)) : nil
        sharingWithdrawOne = uiTesting && Self.trimmed(environment[Self.envSharingWithdrawOne]) == "1"
        sharingLowerOne = uiTesting && Self.trimmed(environment[Self.envSharingLowerOne]) == "1"
        summarizer = testRun ? Self.trimmed(environment[Self.envSummarizer]).flatMap(FakeSummarizer.init(rawValue:)) : nil
        localServers = testRun ? Self.parseLocalServers(environment[Self.envLocalServers]) : nil
        serverApps = testRun ? Self.parseServerApps(environment[Self.envServerApps]) : nil
        llm = testRun ? (Self.trimmed(environment[Self.envLLM]).flatMap(FakeLanguageBehaviour.init(rawValue:))
            ?? summarizer?.languageBehaviour) : nil
        llmContext = testRun ? Self.trimmed(environment[Self.envLLMContext]).flatMap { Int($0) }.flatMap {
            Self.llmContextRange.contains($0) ? $0 : nil
        } : nil
        #if DEBUG
        alwaysOnFact = testRun ? Self.trimmed(environment[Self.envAlwaysOnFact]).flatMap {
            Self.alwaysOnFacts.contains($0) ? $0 : nil
        } : nil
        alwaysOnDebug = arguments.contains(Self.argAlwaysOnDebug)
        alwaysOnSessionMode = Self.parseSessionMode(arguments)
        fakeCall = testRun ? Self.parseFakeCall(environment[Self.envCallPrompt]) : nil
        callDetectionLive = arguments.contains(Self.argCallDetectionLive)
        #else
        // A Release build has the real engine even with `-useFakeEngine`, so a condition fact or `otherCopy` would
        // only blind real always-on listening to Low Power Mode, heat or storage.
        alwaysOnFact = nil
        alwaysOnDebug = false
        alwaysOnSessionMode = nil
        fakeCall = nil
        callDetectionLive = false
        #endif
    }

    /// `TRANSCRIBE_CALL_PROMPT`: the bundle id first, then any of `after:<0-600>`, `ends:<1-3600>` and `offscreen`, comma
    /// separated, spaces around each part ignored. nil without a bundle id (empty, or holding a space); an unknown part
    /// or a number out of range is left out.
    static func parseFakeCall(_ raw: String?) -> FakeCall? {
        let parts = (raw ?? "").split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let bundleID = parts.first, !bundleID.isEmpty, !bundleID.contains(" ") else { return nil }
        var call = FakeCall(bundleID: bundleID, after: 1, ends: nil, offScreen: false)
        for part in parts.dropFirst() {
            let value = part.lowercased()
            if value == "offscreen" {
                call.offScreen = true
            } else if value.hasPrefix("after:"), let seconds = Int(value.dropFirst("after:".count)),
                      fakeCallAfterRange.contains(seconds) {
                call.after = seconds
            } else if value.hasPrefix("ends:"), let seconds = Int(value.dropFirst("ends:".count)),
                      fakeCallEndsRange.contains(seconds) {
                call.ends = seconds
            }
        }
        return call
    }

    /// "on,consent,buffer:20": a comma list, any order, spaces and case around each value ignored. Unknown values are
    /// skipped; a buffer outside 1...`alwaysOnBufferMaxMinutes` minutes is none.
    static func parseAlwaysOn(_ raw: String?) -> (on: Bool, consent: Bool, buffer: Int?) {
        var result: (on: Bool, consent: Bool, buffer: Int?) = (false, false, nil)
        guard let raw else { return result }
        for part in raw.split(separator: ",") {
            let value = part.trimmingCharacters(in: .whitespaces).lowercased()
            if value == "on" {
                result.on = true
            } else if value == "consent" {
                result.consent = true
            } else if value.hasPrefix("buffer:"), let minutes = Int(value.dropFirst("buffer:".count)),
                      (1...alwaysOnBufferMaxMinutes).contains(minutes) {
                result.buffer = minutes
            }
        }
        return result
    }

    /// `TRANSCRIBE_LOCAL_SERVERS`: servers split by ";", each `<kind>:<model>=<status>,<model>=<status>…` in the order
    /// the models were found. The kind is a `ServerKind` (`ollama`, `lmstudio`, `llamacpp`, `mlx`, `other`), up to the
    /// first ":" (a model name may hold more). The status, after the last "=", is one of `localStatusNames` (`ready`
    /// when left out). Spaces around each part are ignored; an unknown kind or status skips its part. nil when nothing
    /// is left.
    public static func parseLocalServers(_ raw: String?) -> [FakeLocalServer]? {
        guard let raw else { return nil }
        var servers: [FakeLocalServer] = []
        for group in raw.split(separator: ";") {
            let text = group.trimmingCharacters(in: .whitespaces)
            guard let colon = text.firstIndex(of: ":"),
                  let kind = ServerKind(rawValue: text[..<colon].trimmingCharacters(in: .whitespaces).lowercased())
            else { continue }
            var models: [FakeLocalServer.Model] = []
            for part in text[text.index(after: colon)...].split(separator: ",") {
                let entry = part.trimmingCharacters(in: .whitespaces)
                var name = entry
                var status = RowStatus.ready
                if let equals = entry.lastIndex(of: "=") {
                    name = entry[..<equals].trimmingCharacters(in: .whitespaces)
                    guard let named = localStatusNames[entry[entry.index(after: equals)...]
                        .trimmingCharacters(in: .whitespaces)] else { continue }
                    status = named
                }
                guard !name.isEmpty else { continue }
                models.append(FakeLocalServer.Model(name: name, status: status))
            }
            if !models.isEmpty { servers.append(FakeLocalServer(kind: kind, models: models)) }
        }
        return servers.isEmpty ? nil : servers
    }

    /// `TRANSCRIBE_SERVER_APPS`: "ollama,lmstudio", any order, spaces and case around each name ignored. A name that is
    /// not a `ServerKind` is skipped; nil when none is left.
    public static func parseServerApps(_ raw: String?) -> Set<ServerKind>? {
        guard let raw else { return nil }
        let kinds = Set(raw.split(separator: ",").compactMap {
            ServerKind(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased())
        })
        return kinds.isEmpty ? nil : kinds
    }

    /// The statuses `TRANSCRIBE_LOCAL_SERVERS` names, as `RowStatus` reads them.
    public static let localStatusNames: [String: RowStatus] = [
        "ready": .ready, "notRunning": .notRunning, "notDownloaded": .notDownloaded, "notLoaded": .notLoaded,
        "preparing": .preparing, "unavailable": .unavailable,
    ]

    /// The value after `-alwaysOnSessionMode` when it is `measurement` or `default`; else nil.
    static func parseSessionMode(_ arguments: [String]) -> String? {
        guard let i = arguments.firstIndex(of: argAlwaysOnSessionMode), i + 1 < arguments.count else { return nil }
        let mode = arguments[i + 1].trimmingCharacters(in: .whitespaces).lowercased()
        return [CaptureDetail.SessionMode.measurement, CaptureDetail.SessionMode.default].contains(mode) ? mode : nil
    }
    /// The value with spaces around it removed; nil when absent.
    private static func trimmed(_ raw: String?) -> String? {
        raw?.trimmingCharacters(in: .whitespaces)
    }
    /// "1.2.3": digits and dots, starting and ending with a digit; anything else → nil.
    private static func parseVersion(_ raw: String?) -> String? {
        guard let v = raw?.trimmingCharacters(in: .whitespaces), let first = v.first, let last = v.last,
              first.isASCII, first.isNumber, last.isASCII, last.isNumber,
              v.allSatisfy({ $0 == "." || ($0.isASCII && $0.isNumber) }) else { return nil }
        return v
    }
    /// "on", in any case, with spaces around allowed.
    private static func isOn(_ raw: String?) -> Bool { raw?.trimmingCharacters(in: .whitespaces).lowercased() == "on" }
    public static var current: LaunchConfig {
        LaunchConfig(arguments: ProcessInfo.processInfo.arguments, environment: ProcessInfo.processInfo.environment)
    }
    /// "fake:<scenario>" → the scenario; "off", empty or unknown → nil.
    public static func parseSync(_ raw: String?) -> FakeSyncScenario? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), raw.hasPrefix("fake:") else { return nil }
        return FakeSyncScenario(rawValue: String(raw.dropFirst("fake:".count)))
    }
    public var clock: AppClock { now.map(AppClock.frozen) ?? .system }
}
