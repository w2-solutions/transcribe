import Foundation
import TranscribeCore

// The Mac Settings window's panes (redesign of 2026-12-16, `settings-redesign.md` "Mac"; boards S-Mac-*): a sidebar in
// three groups instead of tabs.
//
// Also: each pane's sidebar suffix (from `SettingsOverview`'s rows), the pane a Now card notice, a Settings page or an
// overview row opens, the keyboard's previous and next pane, and the remembered pane.

/// A pane of the Mac Settings window. The raw value is the `settings.pane.<raw>` id's suffix.
public enum MacSettingsPane: String, Sendable, CaseIterable, Hashable {
    case overview
    case iCloud = "icloud"
    case sharing, claude, recording, alwaysOn, shortcuts, dictation, models, summaries, general, about

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .iCloud: "iCloud"
        case .sharing: "Sharing"
        case .claude: SettingsOverview.aiAppsTitle
        case .recording: "Recording"
        case .alwaysOn: "Always-on"
        case .shortcuts: "Shortcuts"
        case .dictation: "Dictation"
        case .models: "Models"
        case .summaries: "Summaries"
        case .general: "General"
        case .about: "About"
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
        }
    }
}

/// The sidebar's groups, in order: Overview alone, then "Your data", "Recording" and "App".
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
        PaneGroup(heading: "Your data", panes: [.iCloud, .sharing, .claude]),
        PaneGroup(heading: "Recording", panes: [.recording, .alwaysOn, .shortcuts, .dictation]),
        PaneGroup(heading: "App", panes: [.models, .summaries, .general, .about]),
    ]

    /// Every pane in sidebar order.
    public static var all: [MacSettingsPane] { groups.flatMap(\.panes) }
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

    /// The area whose state a pane's sidebar row shows: iCloud, Sharing, AI apps, Always-on and About; nil for the
    /// rest, which show no suffix.
    static func area(of pane: MacSettingsPane) -> SettingsArea? {
        switch pane {
        case .iCloud: .icloud
        case .sharing: .sharing
        case .claude: .claude
        case .alwaysOn: .alwaysOn
        case .about: .about
        case .overview, .recording, .shortcuts, .dictation, .models, .summaries, .general: nil
        }
    }

    /// The suffix of `pane`'s sidebar row, from the Mac's `SettingsOverview.rows`; nil shows none.
    static func suffix(for pane: MacSettingsPane, rows: [SettingsOverviewRow]) -> Suffix? {
        guard let area = area(of: pane), let row = rows.first(where: { $0.area == area }),
              let text = row.shortState else { return nil }
        return Suffix(text: text, isBadge: pane == .about, isProblem: row.isProblem)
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
    /// "iCloud sync paused" open iCloud, "Shortcuts need permission" Shortcuts. The rest open something else (the
    /// update window, the Mac audio explainer) or answer in place (the audio sync card's Turn Off and OK): nil.
    static func pane(for notice: NowCardNotice) -> MacSettingsPane? {
        switch notice {
        case .iCloudDecision, .syncPaused: .iCloud
        case .shortcutsNeedPermission: .shortcuts
        case .audioSyncIntro, .updateAvailable, .macAudioNeedsOK: nil
        }
    }

    /// The pane below `pane` in the sidebar (⌘] and ↓); the last stays where it is.
    static func next(after pane: MacSettingsPane) -> MacSettingsPane {
        let list = all
        guard let i = list.firstIndex(of: pane), i + 1 < list.count else { return pane }
        return list[i + 1]
    }

    /// The pane above `pane` in the sidebar (⌘[ and ↑); the first stays where it is.
    static func previous(before pane: MacSettingsPane) -> MacSettingsPane {
        let list = all
        guard let i = list.firstIndex(of: pane), i > 0 else { return pane }
        return list[i - 1]
    }

    /// The pane to open from the remembered raw value (the last pane shown on this Mac); Overview when nothing, or
    /// a value this build doesn't know, is stored.
    static func restored(_ raw: String?) -> MacSettingsPane {
        raw.flatMap(MacSettingsPane.init(rawValue:)) ?? .overview
    }
}
