import Foundation
import TranscribeCore

// The Mac Settings window's panes (redesign of 2026-12-16, `settings-redesign.md` "Mac"; boards S-Mac-*): a sidebar in
// groups instead of tabs. The glass build of 2026-12-19 groups it by job (Record, Dictate, After recording, Your data,
// App), adds Calls, and folds Shortcuts into General and Models into Summaries & Models: those two cases stay, so
// every stored value and every caller keeps working, and `SettingsPanes.shown(_:)` says which pane shows for them.
//
// Also: each pane's sidebar suffix (from `SettingsOverview`'s rows), the pane a Now card notice, a Settings page or an
// overview row opens, the keyboard's previous and next pane, and the remembered pane.

/// A pane of the Mac Settings window. The raw value is the `settings.pane.<raw>` id's suffix.
public enum MacSettingsPane: String, Sendable, CaseIterable, Hashable {
    case overview
    case iCloud = "icloud"
    case sharing, claude, recording, alwaysOn, shortcuts, dictation, models, summaries, general, about
    /// "Ask to record calls" and what the prompt looks like (glass build of 2026-12-19; it was part of Recording).
    case calls

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .iCloud: "iCloud"
        case .sharing: "Sharing"
        case .claude: SettingsOverview.aiAppsTitle
        case .recording: "Recording"
        case .alwaysOn: SettingsOverview.alwaysOnTitle
        case .shortcuts: "Shortcuts"
        case .dictation: "Dictation"
        case .models: SummaryCopy.modelsTitle
        case .summaries: SummaryCopy.settingsTitle
        case .general: "General"
        case .about: "About"
        case .calls: "Calls"
        }
    }

    /// The one line under the pane's title (boards S-Mac-*). Shortcuts and Models, which no longer show as panes of
    /// their own, read as the pane that holds them.
    public var subtitle: String {
        switch self {
        case .overview: "What Transcribe does on this Mac, what is on, and where your recordings go."
        case .iCloud: "Optional, and off until you turn it on. Keeps your library the same on your Mac and iPhone."
        case .sharing: "Who gets a copy of what, and who shares with you. Sharing goes through iCloud and is read-only."
        case .claude: SettingsOverview.aiAppsSubtitle + " on this Mac. Read-only, and off until you turn it on."
        case .recording: "What a new recording captures on this Mac, and how speakers are worked out."
        case .calls: "Transcribe can offer to record when a call starts in another app."
        case .alwaysOn: "Missed the start? Always-on keeps the last hour, so you can still save it."
        case .dictation: "Talk instead of typing: your words are pasted where the cursor is, in any app."
        case .summaries, .models: "What Transcribe writes when a recording ends, and which model writes it."
        case .general, .shortcuts: "How Transcribe looks and copies, and every keyboard shortcut in one place."
        case .about: "The version you have, updates, and help when something looks wrong."
        }
    }

    /// The pane a `settings:<page>` launch route or `Route.settingsPage` lands on: the old Recording page's always-on
    /// goes to Always-on, Troubleshooting and Updates to About, the model list to Models, the instructions to Summaries.
    public init(_ page: SettingsPage) {
        switch page {
        case .icloud: self = .iCloud
        case .alwaysOn: self = .alwaysOn
        case .recording: self = .recording
        case .troubleshooting, .updates, .about: self = .about
        case .general: self = .general
        case .shortcuts: self = .shortcuts
        case .claude: self = .claude
        case .models: self = .models
        case .summaries, .summaryInstructions: self = .summaries
        case .sharing: self = .sharing
        }
    }

    public var systemImage: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .iCloud: "icloud"
        case .sharing: "person.2"
        case .claude: "sparkle"
        case .recording: "mic"
        case .alwaysOn: "ear"
        case .shortcuts: "command"
        case .dictation: "text.bubble"
        case .models: "cpu"
        case .summaries: "text.alignleft"
        case .general: "gearshape"
        case .about: "info.circle"
        case .calls: "phone"
        }
    }
}

/// The two halves of Summaries & Models (a segmented control at the top of the pane).
public enum SummariesSegment: String, Sendable, CaseIterable {
    case summaries, models

    /// "Summaries", "Models".
    public var title: String {
        switch self {
        case .summaries: SummaryCopy.summariesSegmentTitle
        case .models: SummaryCopy.modelsTitle
        }
    }
}

/// The sidebar's groups, in order: Overview alone, then "Record", "Dictate", "After recording", "Your data" and "App".
public enum SettingsPanes {
    public struct PaneGroup: Equatable, Sendable {
        /// nil for the first group (Overview, no heading).
        public var heading: String?
        public var panes: [MacSettingsPane]

        public init(heading: String?, panes: [MacSettingsPane]) {
            self.heading = heading; self.panes = panes
        }
    }

    public static let groups: [PaneGroup] = [
        PaneGroup(heading: nil, panes: [.overview]),
        PaneGroup(heading: "Record", panes: [.recording, .calls, .alwaysOn]),
        PaneGroup(heading: "Dictate", panes: [.dictation]),
        PaneGroup(heading: "After recording", panes: [.summaries]),
        PaneGroup(heading: "Your data", panes: [.iCloud, .sharing, .claude]),
        PaneGroup(heading: "App", panes: [.general, .about]),
    ]

    /// Every pane the sidebar shows, in sidebar order (11; Shortcuts and Models show inside General and Summaries &
    /// Models).
    public static var all: [MacSettingsPane] { groups.flatMap(\.panes) }

    /// The pane that shows for `pane`: Shortcuts is part of General and Models a segment of Summaries & Models; every
    /// other pane is itself.
    public static func shown(_ pane: MacSettingsPane) -> MacSettingsPane {
        switch pane {
        case .shortcuts: .general
        case .models: .summaries
        case .overview, .iCloud, .sharing, .claude, .recording, .alwaysOn, .dictation, .summaries, .general, .about,
             .calls: pane
        }
    }

    /// The segment of Summaries & Models a pane opens at: Models for `.models`, Summaries for `.summaries`; nil for
    /// every other pane (the segment stays as it is).
    public static func segment(for pane: MacSettingsPane) -> SummariesSegment? {
        switch pane {
        case .models: .models
        case .summaries: .summaries
        case .overview, .iCloud, .sharing, .claude, .recording, .alwaysOn, .shortcuts, .dictation, .general, .about,
             .calls: nil
        }
    }

    /// "Search Settings" in the sidebar.
    public static let searchPrompt = "Search Settings"

    /// Words a pane is found by besides its title: what its controls are about, and the panes folded into it.
    static func keywords(_ pane: MacSettingsPane) -> [String] {
        switch pane {
        case .overview: ["what Transcribe can do", "where your recordings are", "privacy", "version", "speech models"]
        case .recording: ["record from", "source", "microphone", "Mac audio", "language", "speakers", "identify",
                          "recognise", "shortcut", "speech models", "Parakeet"]
        case .calls: ["ask to record calls", "call prompt", "stop when the call ends", "Teams", "Zoom", "FaceTime"]
        case .alwaysOn: ["always-on listening", "last hour", "keep going", "save", "built-in microphone"]
        case .dictation, .shortcuts: ["dictate", "hold to talk", "hands-free", "pasting", "paste", "permission",
                                      "accessibility", "word list", "learn from my fixes", "shortcuts"]
        case .summaries, .models: ["summaries", "summarise", "models", "titles", "chat", "suggest tags",
                                   "suggest a space", "instructions", "Ollama", "LM Studio", "Claude", "API key",
                                   "Apple", "server"]
        case .iCloud: ["sync", "sync audio", "remove iCloud copy", "storage"]
        case .sharing: ["share", "people", "contacts", "invite", "shared with me", "stop sharing"]
        case .claude: ["AI apps", "Claude", "MCP", "Claude Code", "Claude Desktop", "read transcripts", "allow",
                       "spaces"]
        case .general: ["appearance", "dark", "light", "copy", "filler words", "tag icons", "emoji", "symbols",
                        "keyboard shortcuts", "shortcuts", "keys"]
        case .about: ["version", "updates", "check for updates", "acknowledgements", "licences", "troubleshooting",
                      "voice matching log", "sync log"]
        }
    }

    /// Whether the sidebar's search shows `pane`: every word of `search` is in the pane's title or one of its
    /// keywords (case and accents ignored). An empty search matches every pane.
    public static func matches(_ pane: MacSettingsPane, search: String) -> Bool {
        let words = fold(search).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return true }
        let haystack = ([pane.title] + keywords(pane)).map(fold)
        return words.allSatisfy { word in haystack.contains { $0.contains(word) } }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
    }
}

public extension SettingsPanes {
    /// A sidebar row's suffix: "On", "2 people", or About's "Update" (`isBadge`: accent blue). `isProblem`: the
    /// area's state is a problem (amber).
    struct Suffix: Equatable, Sendable {
        public var text: String
        public var isBadge: Bool
        public var isProblem: Bool

        public init(text: String, isBadge: Bool = false, isProblem: Bool = false) {
            self.text = text; self.isBadge = isBadge; self.isProblem = isProblem
        }
    }

    /// The area whose state a pane's sidebar row shows: iCloud, Sharing, AI app access, Always-on and About; nil for
    /// the rest (Calls and Dictation take theirs from the input: `suffix(for:rows:input:)`).
    static func area(of pane: MacSettingsPane) -> SettingsArea? {
        switch pane {
        case .iCloud: .icloud
        case .sharing: .sharing
        case .claude: .claude
        case .alwaysOn: .alwaysOn
        case .about: .about
        case .overview, .recording, .shortcuts, .dictation, .models, .summaries, .general, .calls: nil
        }
    }

    /// The suffix of `pane`'s sidebar row, from the Mac's `SettingsOverview.rows`; nil shows none. About says
    /// "Update" (a badge) while an update waits, else the version ("0.15.0"). Calls and Dictation need the input:
    /// `suffix(for:rows:input:)`.
    static func suffix(for pane: MacSettingsPane, rows: [SettingsOverviewRow]) -> Suffix? {
        guard let area = area(of: pane), let row = rows.first(where: { $0.area == area }),
              let text = row.shortState else { return nil }
        return Suffix(text: text, isBadge: pane == .about && text == SettingsOverview.updateBadge,
                      isProblem: row.isProblem)
    }

    /// Every pane's suffix: `suffix(for:rows:)`, and from `input` Calls' "On" or "Off" ("Ask to record calls") and
    /// Dictation's hold-to-talk key ("fn X"; none while that shortcut is Off).
    static func suffix(for pane: MacSettingsPane, rows: [SettingsOverviewRow],
                       input: SettingsOverview.Input) -> Suffix? {
        switch pane {
        case .calls:
            return Suffix(text: input.askToRecordCalls ? SettingsOverview.on : SettingsOverview.off)
        case .dictation:
            guard let key = input.dictateKey, !key.isEmpty else { return nil }
            return Suffix(text: key)
        case .overview, .iCloud, .sharing, .claude, .recording, .alwaysOn, .shortcuts, .models, .summaries, .general,
             .about:
            return suffix(for: pane, rows: rows)
        }
    }

    /// The pane an overview step or row opens: This Mac and Speech models open Recording.
    static func pane(for area: SettingsArea) -> MacSettingsPane {
        switch area {
        case .device, .recording, .speechModels: .recording
        case .icloud: .iCloud
        case .sharing: .sharing
        case .claude: .claude
        case .alwaysOn: .alwaysOn
        case .models: .models
        case .summaries: .summaries
        case .general: .general
        case .about: .about
        }
    }

    /// The pane a Now card notice opens, when it opens Settings (`home-timeline.md`): "iCloud needs a decision" and
    /// "iCloud sync paused" open iCloud, "Shortcuts need permission" Dictation (where the permissions block is since
    /// the glass build of 2026-12-19). The rest open something else (the
    /// update window, the Mac audio explainer) or answer in place (the audio sync card's Turn Off and OK): nil.
    static func pane(for notice: NowCardNotice) -> MacSettingsPane? {
        switch notice {
        case .iCloudDecision, .syncPaused: .iCloud
        case .shortcutsNeedPermission: .dictation
        case .audioSyncIntro, .updateAvailable, .macAudioNeedsOK: nil
        }
    }

    /// The pane below `pane` in the sidebar (⌘] and ↓); the last stays where it is. Counted from the pane that shows
    /// for `pane` (`shown(_:)`).
    static func next(after pane: MacSettingsPane) -> MacSettingsPane {
        let list = all
        let pane = shown(pane)
        guard let i = list.firstIndex(of: pane), i + 1 < list.count else { return pane }
        return list[i + 1]
    }

    /// The pane above `pane` in the sidebar (⌘[ and ↑); the first stays where it is. Counted from the pane that shows
    /// for `pane` (`shown(_:)`).
    static func previous(before pane: MacSettingsPane) -> MacSettingsPane {
        let list = all
        let pane = shown(pane)
        guard let i = list.firstIndex(of: pane), i > 0 else { return pane }
        return list[i - 1]
    }

    /// The pane to open from the remembered raw value (the last pane shown on this Mac); Overview when nothing, or
    /// a value this build doesn't know, is stored. A stored "shortcuts" or "models" (an older build's) opens the pane
    /// that holds it now.
    static func restored(_ raw: String?) -> MacSettingsPane {
        shown(raw.flatMap(MacSettingsPane.init(rawValue:)) ?? .overview)
    }
}
