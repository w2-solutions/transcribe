import Foundation
import TranscribeCore

// Search's Whose filter and its Spaces filter (redesign of 2026-12-16, `home-timeline.md` "Search"; board
// A2-iPhone-Search): shared copies are in the results unless Whose → Mine, and never matched by a Spaces filter
// (decision 4: recordings shared with you are never in a space). The query that carries both, with the Library
// search's person, tag and When filters, is `SearchTabQuery` (`SearchQuery+Spaces.swift`).

/// Search's Whose (the rule file's `SearchWhose { everything, mine, sharedWithMe }`): the same choice as home's.
public typealias SearchWhose = WhoseFilter

public extension WhoseFilter {
    /// Whether a result is kept: an own recording unless `.sharedWithMe`, a shared copy unless `.mine`.
    func includes(isShared: Bool) -> Bool {
        switch self {
        case .all: true
        case .mine: !isShared
        case .sharedWithMe: isShared
        }
    }

    /// The pill's, chip's and menu item's title: "Everything", "Mine", "Shared with me".
    var title: String {
        switch self {
        case .all: "Everything"
        case .mine: "Mine"
        case .sharedWithMe: "Shared with me"
        }
    }

    /// The identifier slug: `everything`, `mine`, `shared` (`search.whose.mine`, `search.whose.shared`,
    /// `mac.home.menu.whose` items).
    var slug: String {
        switch self {
        case .all: "everything"
        case .mine: "mine"
        case .sharedWithMe: "shared"
        }
    }

    /// Search's Whose pills, in board order ("Everything" is no pill: it is what removing the chip gives).
    static let searchPills: [WhoseFilter] = [.mine, .sharedWithMe]

    /// The Mac's Whose ▾ menu, in order (a choice of one, Everything first).
    static let menuChoices: [WhoseFilter] = [.all, .mine, .sharedWithMe]
}

/// Search's space filter over plain values. Pure.
public enum SearchSpaces {
    /// Whether an item passes the chosen spaces (empty = no space filter): a shared copy never matches a space
    /// (decision 4), an own recording matches when its space is one of them (any of them: choosing Work and Personal
    /// shows both). A recording in no space, or naming a space that is not here, matches no chosen space.
    public static func matches(spaceID: UUID?, isShared: Bool, selected: Set<UUID>) -> Bool {
        guard !selected.isEmpty else { return true }
        guard !isShared, let spaceID else { return false }
        return selected.contains(spaceID)
    }
}
