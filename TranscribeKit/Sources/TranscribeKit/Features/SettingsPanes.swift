import Foundation

// The Mac Settings window's panes (redesign of 2026-12-16, `settings-redesign.md` "Mac"; boards S-Mac-*): a sidebar in
// three groups instead of tabs.
//
// SKELETON (workstream 0.3): names and signatures are final; tranche 1.9 checks them with `SettingsPanesTests`.

/// A pane of the Mac Settings window. The raw value is the `settings.pane.<raw>` id's suffix.
public enum MacSettingsPane: String, Sendable, CaseIterable, Hashable {
    case overview
    case iCloud = "icloud"
    case sharing, claude, recording, alwaysOn, shortcuts, dictation, summaries, general, about

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .iCloud: "iCloud"
        case .sharing: "Sharing"
        case .claude: "Claude"
        case .recording: "Recording"
        case .alwaysOn: "Always-on"
        case .shortcuts: "Shortcuts"
        case .dictation: "Dictation"
        case .summaries: "Summaries"
        case .general: "General"
        case .about: "About"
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
        PaneGroup(heading: "App", panes: [.summaries, .general, .about]),
    ]

    /// Every pane in sidebar order.
    public static var all: [MacSettingsPane] { groups.flatMap(\.panes) }
}
