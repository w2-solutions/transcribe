import Observation
import TranscribeCore
import TranscribeKit

/// The tabs of the Mac Settings window (redesign §3.7), in toolbar order.
enum MacSettingsTab: String, CaseIterable, Hashable {
    case general, recording, summaries, icloud, shortcuts, claude, updates, about

    var title: String {
        switch self {
        case .general: "General"
        case .recording: "Recording"
        case .summaries: SummaryCopy.settingsTitle
        case .icloud: "iCloud"
        case .shortcuts: "Shortcuts"
        case .claude: "Claude"
        case .updates: "Updates"
        case .about: "About"
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .recording: "record.circle"
        case .summaries: "text.append"
        case .icloud: "icloud"
        case .shortcuts: "keyboard"
        case .claude: "sparkle"
        case .updates: "arrow.down.circle"
        case .about: "info.circle"
        }
    }

    /// The tab a shared Settings page lands on (`settings:<page>` launch routes, `Route.settingsPage`).
    init(_ page: SettingsPage) {
        switch page {
        case .icloud: self = .icloud
        case .alwaysOn, .recording: self = .recording
        case .troubleshooting, .about: self = .about
        case .general: self = .general
        case .shortcuts: self = .shortcuts
        case .claude: self = .claude
        case .updates: self = .updates
        case .summaries: self = .summaries
        }
    }
}

/// Which Settings tab is selected, shared by the Settings window and everything that opens it at a tab: "Shortcuts…",
/// the sidebar's "Shortcuts need permission" and the HUD's Accessibility click choose Shortcuts, the sidebar status
/// line iCloud, "Speaker settings" in Voices Recording. ⌘, and the toolbar gear open the last tab. Remembered while the
/// app runs only.
@MainActor @Observable
final class MacSettingsNavigator {
    var tab: MacSettingsTab = .general
}
