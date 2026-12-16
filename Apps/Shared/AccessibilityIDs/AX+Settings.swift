// The new Settings' test ids (redesign of 2026-12-16, `settings-redesign.md` "Accessibility identifiers"). Controls
// inside panes keep their existing ids; `settings.screen` is `AX.Settings.screen`.
extension AX.Settings {
    /// "Where your recordings are".
    static let whereCard = "settings.where"
    /// `device`, `icloud`, `sharing`, `claude` (Mac); value the state.
    static func whereStep(_ name: String) -> String { "settings.where.\(name)" }
    /// `alwaysOn`, `recording`, `summaries`, `general`, `about`; value the state.
    static func row(_ name: String) -> String { "settings.row.\(name)" }
    /// The Mac sidebar: `MacSettingsPane.rawValue`; value the suffix.
    static func pane(_ raw: String) -> String { "settings.pane.\(raw)" }
    /// The new Mac Settings window (`MacSettingsSidebarWindow`).
    static let sidebarWindow = "settings.sidebarWindow"
    /// The iPhone Settings tab's root (`SettingsRootView`).
    static let root = "settings.root"

    /// Sharing's people and a person's page.
    enum PersonPage {
        static func person(_ i: Int) -> String { "settings.person.\(i)" }
        static let senderName = "settings.person.senderName"
        static let manageInvitation = "settings.person.manageInvitation"
        static let copyLink = "settings.person.copyLink"
        static let stopSharing = "settings.person.stopSharing"
    }

    /// The Debug "Use new home" switch (`SettingsRootView`, DEBUG builds only).
    static let useNewHome = "settings.debug.useNewHome"
}
