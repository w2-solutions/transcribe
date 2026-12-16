import Foundation
import TranscribeCore

// Search's Whose filter and its Spaces filter (redesign of 2026-12-16, `home-timeline.md` "Search"; board
// A2-iPhone-Search): shared copies are in the results unless Whose → Mine, and never matched by a Spaces filter.
//
// SKELETON (workstream 0.3): names and signatures are final; tranche 1.5 fills them, with `SearchWhoseTests` and
// `SearchSpacesTests`.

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
}

/// Search's space filter over plain values. Pure.
public enum SearchSpaces {
    /// Whether an item passes the chosen spaces (empty = no space filter): a shared copy never matches a space, an own
    /// recording matches when its space is one of them.
    ///
    /// SKELETON: no filtering yet (tranche 1.5).
    public static func matches(spaceID: UUID?, isShared: Bool, selected: Set<UUID>) -> Bool {
        true
    }
}
