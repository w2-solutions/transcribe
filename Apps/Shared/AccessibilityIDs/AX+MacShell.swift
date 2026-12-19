// The Mac window shell's test ids (glass build of 2026-12-19, workstream W3; boards Main, M-FirstLaunch, M-RecordMenu,
// M-Search; `home-timeline-built.md` "Mac window shell (glass build)"). The ids that moved keep their old names
// (`AX.MacHome.recordControl`, `.source`, `.newRecording`, `.search`, `.menu(_:)`, `.recordings`, `.people`,
// `.settings`, `.footer`, `AX.Mac.toolbarStop`, `AX.Mac.toolbarRecordingPill`). Compiled into both apps and both UI
// test targets.
extension AX {
    enum MacShell {
        /// The glass sidebar (Library rows, spaces, the Now area, Settings).
        static let sidebar = "mac.shell.sidebar"
        /// Hide Sidebar / Show Sidebar: in the sidebar's top row, or at the top bar's leading edge while it is hidden.
        static let sidebarToggle = "mac.shell.sidebarToggle"
        /// The sidebar's "Shared with Me" row (only while someone shares with this account).
        static let sharedWithMe = "mac.shell.sharedWithMe"
        /// The sidebar's pinned Now area (the Now card, the always-on offer, the place line).
        static let now = "mac.shell.now"
        /// "Turn On" beside "Always-on · Off".
        static let nowAlwaysOnTurnOn = "mac.shell.now.alwaysOnTurnOn"
        /// The top bar over the content (the Record capsule and the search field).
        static let topBar = "mac.shell.topBar"
        /// The scope bar under the top bar while searching (Person, Tag, When, From; the result count; Clear).
        static let scopeBar = "mac.shell.scopeBar"
        /// A scope bar part: `scope("count")`, `scope("clear")`. The four menus keep `AX.MacHome.menu(slug)`.
        static func scope(_ kind: String) -> String { "mac.shell.scope.\(kind)" }
        /// The first-launch pane's headline (the pane has no container id of its own: it sits alone in
        /// `AX.MacHome.pane`, which would fold it).
        static let firstLaunch = "mac.shell.firstLaunch"
        /// The first-launch pane's Record button is `AX.MacHome.newRecording`; this is the same id, for tests written
        /// against the shell.
        static let firstLaunchRecord = AX.MacHome.newRecording
        static let firstLaunchImport = "mac.shell.firstLaunch.import"
        /// The first-launch pane's source menu ("Record From  Microphone and Mac audio").
        static let firstLaunchSource = "mac.shell.firstLaunch.source"
        /// A "When you want more" row (`SettingsCapability.rawValue`): the words (value the state); its button is
        /// `capabilityAction(_:)`.
        static func capability(_ raw: String) -> String { "mac.shell.capability.\(raw)" }
        static func capabilityAction(_ raw: String) -> String { "mac.shell.capability.\(raw).action" }
        /// The top bar's "Stop · 12:04" (the same element as `AX.Mac.toolbarStop`).
        static let stop = AX.Mac.toolbarStop
    }
}
