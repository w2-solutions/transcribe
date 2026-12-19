import Foundation
import TranscribeCore

// Settings' state text (redesign of 2026-12-16, `settings-redesign.md` "State text"; boards S-iPhone-Settings and
// S-Mac-Overview): every row's state on both apps, so the iPhone list, the Mac sidebar and "Where your recordings are"
// never disagree. Built from plain values (`Input`); `Input(env:…)` (`SettingsOverview+Environment.swift`) gathers
// them from the app's environment.

/// A row of Settings with a state.
public enum SettingsArea: String, Sendable, CaseIterable {
    case device, icloud, sharing, claude, alwaysOn, recording, models, summaries, general, about, speechModels

    /// The steps of "Where your recordings are" (the card at the top); every other area is a row under it.
    public var isWhere: Bool {
        switch self {
        case .device, .icloud, .sharing, .claude: true
        case .alwaysOn, .recording, .models, .summaries, .general, .about, .speechModels: false
        }
    }

    /// The page a tap opens on the iPhone (`Route.settingsPage`): This iPhone and the speech models open Recording.
    public var page: SettingsPage {
        switch self {
        case .device, .recording, .speechModels: .recording
        case .icloud: .icloud
        case .sharing: .sharing
        case .claude: .claude
        case .alwaysOn: .alwaysOn
        case .models: .models
        case .summaries: .summaries
        case .general: .general
        case .about: .about
        }
    }
}

/// One row: its title, its state ("On · Up to date") and its short form for the Mac sidebar ("On").
public struct SettingsOverviewRow: Equatable, Sendable, Identifiable {
    public var area: SettingsArea
    public var title: String
    public var state: String
    /// The Mac sidebar's suffix; nil shows none.
    public var shortState: String?
    /// The state is a problem (drawn in amber): "On · Needs a decision", "On · Paused", "Not signed in".
    public var isProblem: Bool

    public var id: SettingsArea { area }

    public init(area: SettingsArea, title: String, state: String, shortState: String? = nil, isProblem: Bool = false) {
        self.area = area; self.title = title; self.state = state; self.shortState = shortState
        self.isProblem = isProblem
    }
}

public enum SettingsOverview {
    /// Claude access as the overview needs it (Mac only). The app maps `ClaudeAccess.Status` onto it: `.ready` is
    /// `.on`; another copy sharing, ports in use and a failed start are `.unavailable` with the Claude pane's own
    /// status value ("Another copy is sharing", "Ports in use", "Couldn't start").
    public enum ClaudeState: Equatable, Sendable {
        case off
        case starting
        case on
        case unavailable(String)
    }

    /// The speech models on this device (`ModelManager`): ready, getting ready (with the setup's percent when known),
    /// or failed to load.
    public enum SpeechModelsState: Equatable, Sendable {
        case ready
        case gettingReady(percent: Int?)
        case failed
    }

    /// Everything the state text reads, as plain values. Start from `init(platform:appVersion:build:)` (or the
    /// skeleton's `init(isMac:…)`) and set what applies; the defaults are a fresh install with nothing turned on.
    public struct Input: Equatable, Sendable {
        /// "This iPhone", "This iPad" or "This Mac", and which rows show.
        public var platform: DevicePlatform
        /// "0.8.0".
        public var appVersion: String
        /// "412"; empty leaves the build out.
        public var build: String

        // iCloud
        /// This device's "Sync with iCloud" switch (`AppSettings.syncEnabled`).
        public var syncEnabled = false
        /// `SyncCoordinator.status`; nil where this build has no sync.
        public var syncStatus: SyncStatus?

        // Sharing
        /// The people this account shares with (`ShareOwnerCoordinator.people().count`).
        public var peopleSharedWith = 0
        /// The senders sharing with this account, by their shown names (`SharedSenderItem.shownName`), in list order.
        public var senders: [String] = []

        // Claude (Mac)
        public var claude: ClaudeState = .off
        /// Claude apps asking to read, waiting for Allow or Don't Allow (`ClaudeAccess.pendingRequests.count`).
        public var claudeWaiting = 0

        // Always-on listening
        /// The "Always-on listening" switch (`AppSettings.alwaysOn`).
        public var alwaysOnSetting = false
        public var alwaysOnStatus: AlwaysOnStatus = .off
        /// `AlwaysOnController.mayChangeSetting`: false in a build without always-on, or while another copy owns it.
        public var alwaysOnMayChange = true
        /// Keep going is on (`AlwaysOnController.keepGoingFrom != nil`).
        public var keepGoing = false
        public var keptSeconds: TimeInterval = 0
        public var bufferedSeconds: TimeInterval = 0

        // Summaries
        /// "Summarise recordings automatically" (`AppSettings.autoSummaries`).
        public var autoSummaries = true
        /// The first ready row of the model list as `ModelListPresentation.firstReady` names it ("Apple’s model on
        /// this iPhone", "qwen3:14b on MacBook Pro"); nil, or `SummaryCopy.noModelReady`, when none is ready.
        public var firstReadyModel: String?

        // Speech models (Mac Overview)
        public var speechModels: SpeechModelsState = .ready

        // About (Mac)
        /// The version of an update waiting to be installed ("0.8.1"; `UpdateReminder.version`); nil when none.
        public var availableUpdate: String?

        // The glass build of 2026-12-19 (the Mac Overview's "What Transcribe can do", the first-launch pane and the
        // sidebar's new suffixes). The defaults keep every older caller as it was.
        /// "Ask to record calls" (`AppSettings.askToRecordCalls`; Mac).
        public var askToRecordCalls = true
        /// What a new recording captures (`AppSettings.recordingSource`; Mac).
        public var recordingSource: CaptureSources = .microphone
        /// The "Start or stop a recording" shortcut as shown ("fn Z"; `KeyCombo.display`); nil while it is Off.
        public var recordKey: String?
        /// The "Dictate (hold to talk)" shortcut as shown ("fn X"); nil while it is Off.
        public var dictateKey: String?
        /// Dictation cannot paste yet: macOS has not been asked, or said no (the guided "Turn on pasting" setup).
        public var pastingNeedsPermission = false
        /// The user's own recordings in the library.
        public var recordingsCount = 0
        /// The Mac audio explainer has been answered (`AppSettings.macAudioExplained`).
        public var macAudioExplained = true

        public init(platform: DevicePlatform, appVersion: String, build: String = "") {
            self.platform = platform; self.appVersion = appVersion; self.build = build
        }

        /// The skeleton's form: the iPhone or the Mac.
        public init(isMac: Bool, appVersion: String, build: String = "") {
            self.init(platform: isMac ? .mac : .iPhone, appVersion: appVersion, build: build)
        }

        public var isMac: Bool {
            get { platform == .mac }
            set { platform = newValue ? .mac : .iPhone }
        }
    }

    // MARK: Words

    /// The card's heading.
    public static let whereTitle = "Where your recordings are"

    /// The card's subtitle: "This iPhone, your iCloud and people you share with".
    public static func whereSubtitle(_ platform: DevicePlatform) -> String {
        "This \(platform.noun), your iCloud and people you share with"
    }

    /// The device step's state, always.
    public static let deviceState = "All audio is processed on this device."
    public static let recordingState = "Language and speakers"
    public static let generalState = "Appearance and copying"
    /// The speech model the Mac Overview and the Recording pane name.
    public static let speechModelName = "Parakeet TDT v3"
    /// The About row's suffix in the Mac sidebar while an update waits (accent blue).
    public static let updateBadge = "Update"

    public static let on = "On"
    /// The Mac's MCP access (Settings → AI app access; "AI apps" from 2026-12-18, when Liam asked for it to cover any
    /// MCP app, until the glass build of 2026-12-19 named the pane for what it grants).
    public static let aiAppsTitle = "AI app access"
    /// Under the title, and the off state of its capability row.
    public static let aiAppsSubtitle = "Claude and other MCP apps"
    /// The always-on row and pane (the noun; the switch itself stays `AlwaysOnCopy.settingsToggle`).
    public static let alwaysOnTitle = "Always-on"
    /// What always-on is, in three words (the iPhone root's row, the capability row).
    public static let alwaysOnDetail = "Keeps the last hour"
    public static let off = "Off"

    // MARK: Rows

    /// The rows for `input`, in display order. Pure.
    ///
    /// iPhone: This iPhone, iCloud, Sharing (the card), then Always-on, Recording, Models, Summaries & Models, General
    /// and About (the root groups them with `SettingsPagesModel.phoneGroups`, which leaves Models out). Mac: This Mac,
    /// iCloud, Sharing, AI app access (the card), then Speech models, Always-on and Version (Overview's last card;
    /// About carries the sidebar's version, or "Update").
    public static func rows(_ input: Input) -> [SettingsOverviewRow] {
        var rows = [device(input), icloud(input), sharing(input)]
        if input.isMac {
            rows.append(claude(input))
            rows.append(speechModels(input))
            rows.append(alwaysOn(input))
            rows.append(about(input))
        } else {
            rows.append(alwaysOn(input))
            rows.append(SettingsOverviewRow(area: .recording, title: "Recording", state: recordingState))
            rows.append(models(input))
            rows.append(summaries(input))
            rows.append(SettingsOverviewRow(area: .general, title: "General", state: generalState))
            rows.append(about(input))
        }
        return rows
    }

    /// The steps of "Where your recordings are", in order.
    public static func whereRows(_ rows: [SettingsOverviewRow]) -> [SettingsOverviewRow] {
        rows.filter { $0.area.isWhere }
    }

    /// The rows under the card, in order.
    public static func listRows(_ rows: [SettingsOverviewRow]) -> [SettingsOverviewRow] {
        rows.filter { !$0.area.isWhere }
    }

    // MARK: Each row

    static func device(_ input: Input) -> SettingsOverviewRow {
        SettingsOverviewRow(area: .device, title: "This \(input.platform.noun)", state: deviceState)
    }

    /// "Off"; "Not signed in"; "On · Needs a decision" (another Apple Account, or many items deleted here: the
    /// questions `SyncQuestion` asks); "On · iCloud storage is full"; "On · Update Transcribe to sync"; "On · Paused";
    /// "On · Syncing…"; "On · Up to date". Every pause is a problem. The sidebar says "On" or "Off".
    static func icloud(_ input: Input) -> SettingsOverviewRow {
        func row(_ state: String, problem: Bool = false) -> SettingsOverviewRow {
            SettingsOverviewRow(area: .icloud, title: "iCloud", state: state,
                                shortState: state == off ? off : on, isProblem: problem)
        }
        guard input.syncEnabled, let status = input.syncStatus else { return row(off) }
        switch status {
        case .off: return row(off)
        case .idle: return row("On · Up to date")
        case .joining, .syncing: return row("On · Syncing…")
        case .paused(let reason):
            switch reason {
            case .noAccount: return row("Not signed in", problem: true)
            case .accountChanged, .massDelete: return row("On · Needs a decision", problem: true)
            case .quotaFull: return row("On · iCloud storage is full", problem: true)
            case .needsUpdate: return row("On · Update Transcribe to sync", problem: true)
            case .zoneRemoved, .restricted: return row("On · Paused", problem: true)
            }
        }
    }

    /// With sync on: "No one yet"; "2 people"; "2 people · Receiving from Sam"; "Receiving from Sam" (only
    /// receiving); "Receiving from Sam and Dana"; "Receiving from 3 people". With sync off: "Needs iCloud" (a problem
    /// while people are shared with, since their copies stop changing), or "Receiving from Sam" when this device only
    /// receives (an accepted share still arrives with sync off). The sidebar says "2 people", "Off" with sync off, and
    /// nothing otherwise.
    static func sharing(_ input: Input) -> SettingsOverviewRow {
        let people = input.peopleSharedWith
        let receiving = receivingFrom(input.senders)
        let state: String
        let short: String?
        var problem = false
        if !input.syncEnabled {
            short = off
            if people == 0, let receiving {
                state = receiving
            } else {
                state = "Needs iCloud"
                problem = people > 0
            }
        } else {
            short = people > 0 ? SharingCopy.peopleCount(people) : nil
            switch (people > 0, receiving) {
            case (false, nil): state = "No one yet"
            case (true, nil): state = SharingCopy.peopleCount(people)
            case (false, let receiving?): state = receiving
            case (true, let receiving?): state = SharingCopy.peopleCount(people) + " · " + receiving
            }
        }
        return SettingsOverviewRow(area: .sharing, title: SharingCopy.settingsTitle, state: state, shortState: short,
                                   isProblem: problem)
    }

    /// "Receiving from Sam", "Receiving from Sam and Dana", "Receiving from 3 people"; nil with no sender.
    static func receivingFrom(_ senders: [String]) -> String? {
        switch senders.count {
        case 0: nil
        case 1: "Receiving from \(senders[0])"
        case 2: "Receiving from \(senders[0]) and \(senders[1])"
        default: "Receiving from \(SharingCopy.peopleCount(senders.count))"
        }
    }

    /// "Off"; "On · Couldn't start" (the pane's reason, a problem); "On · 1 app waiting"; "On · Starting…"; "On ·
    /// reads transcripts on this Mac, never audio". The sidebar says "On" or "Off".
    static func claude(_ input: Input) -> SettingsOverviewRow {
        func row(_ state: String, problem: Bool = false) -> SettingsOverviewRow {
            SettingsOverviewRow(area: .claude, title: SettingsOverview.aiAppsTitle, state: state,
                                shortState: state == off ? off : on, isProblem: problem)
        }
        switch input.claude {
        case .off: return row(off)
        case .unavailable(let reason): return row("On · \(reason)", problem: true)
        case .starting, .on:
            if input.claudeWaiting > 0 {
                let n = input.claudeWaiting
                return row("On · \(n) \(n == 1 ? "app" : "apps") waiting")
            }
            return row(input.claude == .starting ? "On · Starting…" : "On · reads transcripts on this Mac, never audio")
        }
    }

    /// "Parakeet TDT v3 · Ready"; "Getting ready · 60%" ("Getting ready" before a percent is known); "Couldn't load"
    /// (a problem).
    static func speechModels(_ input: Input) -> SettingsOverviewRow {
        let state: String
        var problem = false
        switch input.speechModels {
        case .ready: state = "\(speechModelName) · Ready"
        case .gettingReady(let percent?): state = "Getting ready · \(min(max(percent, 0), 100))%"
        case .gettingReady(nil): state = "Getting ready"
        case .failed: state = "Couldn't load"; problem = true
        }
        return SettingsOverviewRow(area: .speechModels, title: "Speech models", state: state, isProblem: problem)
    }

    /// "Not available" (this build has no always-on, another copy owns it, or `AlwaysOnStatus.unavailable`; a problem
    /// only when the microphone is denied, which the user can change); "Off"; "Starting…"; listening: the iPhone list
    /// says "Listening" (or "Keep going"), the Mac Overview the full status ("Listening · last 48 min", "Keep going ·
    /// 1 h 12 min kept"); paused: `AlwaysOnCopy.status` ("Paused · Low Power Mode"), a problem only while it waits for
    /// the user to open Transcribe. The sidebar says "On" while it runs or is paused, else "Off".
    static func alwaysOn(_ input: Input) -> SettingsOverviewRow {
        func row(_ state: String, short: String, problem: Bool = false) -> SettingsOverviewRow {
            SettingsOverviewRow(area: .alwaysOn, title: alwaysOnTitle, state: state, shortState: short,
                                isProblem: problem)
        }
        let status = input.alwaysOnStatus
        if !input.alwaysOnMayChange || status.isUnavailable {
            return row("Not available", short: off, problem: status == .unavailable(.micDenied))
        }
        guard input.alwaysOnSetting, status != .off else { return row(off, short: off) }
        let full = AlwaysOnCopy.status(status, keepGoing: input.keepGoing, keptSeconds: input.keptSeconds,
                                       bufferedSeconds: input.bufferedSeconds, platform: input.platform)
        switch status {
        case .listening:
            if input.isMac { return row(full, short: on) }
            return row(input.keepGoing ? AlwaysOnCopy.keepGoingTitle : "Listening", short: on)
        case .needsYou: return row(full, short: on, problem: true)
        default: return row(full, short: on)
        }
    }

    /// Models (2026-12-18, `model-providers-ui.md` "Models and Summaries"): the first ready row of the model list
    /// ("Apple’s model on this iPhone", "Claude Opus 5.5 on this iPhone"), else "No model ready".
    static func models(_ input: Input) -> SettingsOverviewRow {
        let state: String
        if let model = input.firstReadyModel, !model.isEmpty {
            state = model
        } else {
            state = SummaryCopy.noModelReady
        }
        return SettingsOverviewRow(area: .models, title: SummaryCopy.modelsTitle, state: state)
    }

    /// "On" or "Off" (automatic summaries); the model they use is the Models row's state.
    static func summaries(_ input: Input) -> SettingsOverviewRow {
        SettingsOverviewRow(area: .summaries, title: SummaryCopy.settingsTitle, state: input.autoSummaries ? on : off)
    }

    /// iPhone: "About" / "Version 0.8.0". Mac: "Version" / "0.8.0 (412)"; the sidebar says the version ("0.8.0"), or
    /// "Update" while an update waits.
    static func about(_ input: Input) -> SettingsOverviewRow {
        if input.isMac {
            let update = input.availableUpdate.flatMap { $0.isEmpty ? nil : $0 }
            return SettingsOverviewRow(area: .about, title: "Version", state: versionWithBuild(input),
                                       shortState: update == nil ? shortVersion(input) : updateBadge)
        }
        return SettingsOverviewRow(area: .about, title: "About", state: "Version \(input.appVersion)")
    }

    /// The Mac sidebar's About suffix with no update waiting: the version, or none when it is not known.
    static func shortVersion(_ input: Input) -> String? {
        input.appVersion.isEmpty ? nil : input.appVersion
    }

    /// "0.8.0 (412)", or "0.8.0" without a build. About's own line is "Version " + this.
    public static func versionWithBuild(_ input: Input) -> String {
        input.build.isEmpty ? input.appVersion : "\(input.appVersion) (\(input.build))"
    }
}
