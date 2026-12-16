import Foundation

// The iPhone home's small decisions (redesign of 2026-12-16, tranche 2.1; `home-timeline.md` "iPhone shell" and
// "Recordings tab"; board Main): where Recordings is (the switcher's choice as a timeline scope), what its ⋯ menu
// offers, what "Always-On Listening…" does, and each tab's own navigation path. Pure, so the views hold no rules
// (`HomeScreenModelTests`).

/// Where Recordings is: the timeline's scope and, in a space, the space's name (for the empty state).
public struct HomePlace: Equatable, Sendable {
    public var scope: TimelineScope
    public var spaceName: String?

    public init(scope: TimelineScope, spaceName: String? = nil) {
        self.scope = scope; self.spaceName = spaceName
    }
}

public enum HomeScreen {
    /// The switcher's choice (`AppSettings.selectedSpaceID`, nil = All) as a scope: a space that is not here (deleted,
    /// here or on another device) reads as All, as the switcher draws it (`Spaces.validSelection`).
    public static func place(selected: UUID?, spaces: [SpaceItem]) -> HomePlace {
        guard let id = Spaces.validSelection(selected, in: spaces), let space = spaces.first(where: { $0.id == id })
        else { return HomePlace(scope: .all) }
        return HomePlace(scope: .space(id), spaceName: space.name)
    }

    /// The switcher's stored choice once the spaces have changed: nil (All) when it names a space that is gone, else
    /// unchanged. nil means "write nothing".
    public static func fallbackSelection(_ selected: UUID?, spaces: [SpaceItem]) -> UUID?? {
        guard let selected, Spaces.validSelection(selected, in: spaces) == nil else { return nil }
        return .some(nil)
    }

    /// The ⋯ menu's "Show:" choice (Whose) applies under All only: in a space shared copies never show (decision 4).
    public static func offersWhose(_ scope: TimelineScope) -> Bool { scope == .all }

    /// What "Always-On Listening…" does (`home-timeline.md` "Recordings tab": it opens the always-on panel, or the
    /// consent sheet the first time).
    public enum AlwaysOnAction: Equatable, Sendable {
        /// Always-on is on: the panel.
        case openPanel
        /// Off, and the consent sheet was never answered: the sheet (it turns it on itself).
        case askConsent
        /// Off, consent given before: turn it on, then the panel.
        case turnOnAndOpenPanel
    }

    /// The item's action, or nil when the menu leaves it out: always-on cannot run here (no built-in microphone,
    /// another copy owns it), or it is off and its setting cannot be changed in this build.
    public static func alwaysOnAction(isOn: Bool, consentShown: Bool, mayChangeSetting: Bool,
                                      isUnavailable: Bool) -> AlwaysOnAction? {
        if isOn { return .openPanel }
        guard mayChangeSetting, !isUnavailable else { return nil }
        return consentShown ? .turnOnAndOpenPanel : .askConsent
    }

    /// The ⋯ menu's entries.
    public enum MoreItem: String, CaseIterable, Sendable {
        case importAudio, alwaysOn, manageSpaces, manageTags, groupBy, whose

        /// The rule file's titles: "Import Audio File…", "Always-On Listening…", "Manage Spaces…", "Manage Tags…",
        /// "Group By", "Show".
        public var title: String {
            switch self {
            case .importAudio: "Import Audio File…"
            case .alwaysOn: "Always-On Listening…"
            case .manageSpaces: "Manage Spaces…"
            case .manageTags: "Manage Tags…"
            case .groupBy: "Group By"
            case .whose: "Show"
            }
        }
    }

    /// The ⋯ menu in order: Import, Always-on (when it has an action), Manage Spaces, Manage Tags, Group By, and
    /// under All only Show (Everything, Mine, Shared with me).
    public static func moreItems(scope: TimelineScope, alwaysOn: AlwaysOnAction?) -> [MoreItem] {
        var items: [MoreItem] = [.importAudio]
        if alwaysOn != nil { items.append(.alwaysOn) }
        items += [.manageSpaces, .manageTags, .groupBy]
        if offersWhose(scope) { items.append(.whose) }
        return items
    }

    /// "No Space": the last entry of Move to Space (the row's menu and its swipe).
    public static let noSpaceTitle = "No Space"
    /// The row menu's and swipe's "Move to Space".
    public static let moveToSpaceTitle = "Move to Space"
}

/// Each tab's own navigation path (`TabShell`): the app's views push onto one shared path (`Router.path`), which
/// belongs to the tab on screen. Switching tabs keeps the old tab's path and gives back the new tab's; choosing the
/// tab already shown pops it to its root, as iOS tab bars do.
public struct TabPaths<Tab: Hashable, Element: Hashable>: Equatable {
    private var stored: [Tab: [Element]] = [:]

    public init() {}

    /// The path kept for `tab` (empty when it never had one).
    public func path(for tab: Tab) -> [Element] { stored[tab] ?? [] }

    /// Switches from `old` (showing `current`) to `new`. Returns the path the shared path takes now.
    public mutating func select(_ new: Tab, from old: Tab, current: [Element]) -> [Element] {
        if new == old {
            stored[old] = []
            return []
        }
        stored[old] = current
        let next = stored[new] ?? []
        stored[new] = nil
        return next
    }
}
