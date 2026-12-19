import Foundation
import Observation
import TranscribeCore
import TranscribeKit

/// The tabs of the Mac Settings window (redesign §3.7), in toolbar order.
enum MacSettingsTab: String, CaseIterable, Hashable {
    case general, recording, summaries, icloud, sharing, shortcuts, claude, updates, about

    var title: String {
        switch self {
        case .general: "General"
        case .recording: "Recording"
        case .summaries: SummaryCopy.settingsTitle
        case .icloud: "iCloud"
        case .sharing: SharingCopy.settingsTitle
        case .shortcuts: "Shortcuts"
        case .claude: SettingsOverview.aiAppsTitle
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
        case .sharing: "person.2"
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
        case .summaries, .models, .summaryInstructions: self = .summaries
        case .sharing: self = .sharing
        }
    }
}

/// Which Settings tab or pane is selected, shared by the Settings window and everything that opens it at a tab or pane:
/// "Shortcuts…", the Now card's "Shortcuts need permission" and the HUD's Accessibility click choose Shortcuts,
/// "Speaker settings" in People Recording. ⌘, and the home's Settings button open the last one.
///
/// `pane` is the Settings window's (`MacSettingsSidebarWindow`, the redesign of 2026-12-16); `tab` is the old tabbed
/// window's, kept as a coarser way to name a place (that window went at the swap, 2026-12-16). Setting `tab` also
/// selects its pane (`MacSettingsPane(tab)`), so callers that still set a
/// tab land on the right pane of either window; `show(_:)` sets both from a Settings page, keeping the finer pane
/// (Always-on has a pane of its own, but lives in the Recording tab). The tab is remembered while the app runs only;
/// the sidebar window also stores the last pane per Mac (`AppSettings.macSettingsPane`) and opens there the first time
/// in a run unless something chose a pane first (`restoreIfNeeded`).
///
/// Glass build (2026-12-19, `settings-glass.md`): the sidebar has 11 entries. `pane` maps `.shortcuts` to `.general`
/// and `.models` to `.summaries` as it is set, and `summariesSegment` says which half of Summaries & Models shows, so
/// `show(.models)`, `tab = .shortcuts` and every launch route land on a shown pane.
@MainActor @Observable
final class MacSettingsNavigator {
    var tab: MacSettingsTab = .general {
        didSet { pane = MacSettingsPane(tab) }
    }
    var pane: MacSettingsPane = .overview {
        didSet {
            paneChosen = true
            // The glass build (2026-12-19): Shortcuts shows inside General and Models is a segment of Summaries &
            // Models, so `pane` only ever rests on one of the sidebar's 11 (`SettingsPanes.shown`). The segment is set
            // first, from the pane that was asked for; the flag keeps the mapped assignment from choosing it again.
            guard !isMappingPane else { return }
            if let segment = SettingsPanes.segment(for: pane) { summariesSegment = segment }
            let shown = SettingsPanes.shown(pane)
            if shown != pane {
                isMappingPane = true
                pane = shown
                isMappingPane = false
            }
        }
    }
    /// Which half of Summaries & Models shows: `show(.models)`, the Models page and the pane's own control set it.
    var summariesSegment: SummariesSegment = .summaries
    @ObservationIgnored private var isMappingPane = false
    /// The person whose detail the Sharing tab or pane shows (pushed on its own stack); nil = the Sharing page.
    var sharePerson: UUID?
    /// Something chose a pane this run (a caller, the sidebar, or the restore itself).
    @ObservationIgnored private(set) var paneChosen = false

    /// Selects the tab and the pane a Settings page lands on (`settings:<page>` launch routes, `Route.settingsPage`).
    func show(_ page: SettingsPage) {
        tab = MacSettingsTab(page)
        pane = MacSettingsPane(page)
    }

    /// Selects `pane`, and the tab that holds it for the tabbed window.
    func show(_ pane: MacSettingsPane) {
        tab = MacSettingsTab(pane)
        self.pane = pane
    }

    /// Opens at the pane last shown on this Mac (`SettingsPanes.restored`), once a run, unless a pane was already chosen.
    func restoreIfNeeded(_ raw: String?) {
        guard !paneChosen else { return }
        pane = SettingsPanes.restored(raw)
    }
}

extension MacSettingsPane {
    /// The pane that shows what a tab of the tabbed window held: Updates is in About.
    init(_ tab: MacSettingsTab) {
        switch tab {
        case .general: self = .general
        case .recording: self = .recording
        case .summaries: self = .summaries
        case .icloud: self = .iCloud
        case .sharing: self = .sharing
        case .shortcuts: self = .shortcuts
        case .claude: self = .claude
        case .updates, .about: self = .about
        }
    }
}

extension MacSettingsTab {
    /// The tab of the tabbed window that holds a pane's controls: Always-on and Calls are in Recording, Dictation in
    /// Shortcuts, Overview opens General.
    init(_ pane: MacSettingsPane) {
        switch pane {
        case .overview, .general: self = .general
        case .iCloud: self = .icloud
        case .sharing: self = .sharing
        case .claude: self = .claude
        case .recording, .alwaysOn, .calls: self = .recording
        case .shortcuts, .dictation: self = .shortcuts
        case .models, .summaries: self = .summaries
        case .about: self = .about
        }
    }
}
