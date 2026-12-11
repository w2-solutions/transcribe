import Foundation
import Observation

/// Which "Group by tag" sections are collapsed (redesign round 2, D3). Pure: `CollapsedTagSections` stores it. A
/// section's key is its tag's `uuidString`, or `untaggedKey` for "No tag" (`key(for:)`).
public struct CollapsedSectionSet: Equatable, Sendable {
    /// The key of the "No tag" section.
    public static let untaggedKey = "untagged"

    public private(set) var keys: Set<String>

    public init(keys: some Sequence<String> = []) { self.keys = Set(keys) }

    /// The section key of a tag, or of "No tag" for nil (`TagSection.id`).
    public static func key(for tagID: UUID?) -> String { tagID?.uuidString ?? untaggedKey }

    public func isCollapsed(_ tagID: UUID?) -> Bool { keys.contains(Self.key(for: tagID)) }

    /// Collapses an expanded section and expands a collapsed one.
    public mutating func toggle(_ tagID: UUID?) {
        let key = Self.key(for: tagID)
        if keys.contains(key) { keys.remove(key) } else { keys.insert(key) }
    }

    public mutating func setCollapsed(_ tagID: UUID?, _ collapsed: Bool) {
        let key = Self.key(for: tagID)
        if collapsed { keys.insert(key) } else { keys.remove(key) }
    }

    /// Forgets tags that no longer exist (deleted, or merged into another). "No tag" is always kept. Keys that are not
    /// a tag id or "untagged" are dropped too.
    public mutating func prune(existing tagIDs: some Sequence<UUID>) {
        let alive = Set(tagIDs.map(\.uuidString)).union([Self.untaggedKey])
        keys.formIntersection(alive)
    }

    /// The stored array, sorted so equal sets write equal values.
    public var stored: [String] { keys.sorted() }
}

/// The collapsed "Group by tag" sections of this device, kept in `UserDefaults` under "library.collapsedTagSections"
/// (the settings' suite; a fresh suite in UI tests), or for the Voices screen under "voices.collapsedTagSections"
/// (V11). Never synced: collapsing Work on the Mac leaves it open on the iPhone. Owned by the app environment, like
/// `AskDismissals`.
@MainActor @Observable public final class CollapsedTagSections {
    public static let key = "library.collapsedTagSections"
    /// The Voices screen's sections (V11, `voice-tags.md`), kept apart from the Library's.
    public static let voicesKey = "voices.collapsedTagSections"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storageKey: String
    public private(set) var set: CollapsedSectionSet

    public init(defaults: UserDefaults, key: String = CollapsedTagSections.key) {
        self.defaults = defaults
        self.storageKey = key
        set = CollapsedSectionSet(keys: defaults.stringArray(forKey: key) ?? [])
    }

    public func isCollapsed(_ tagID: UUID?) -> Bool { set.isCollapsed(tagID) }

    /// Collapses or expands the section (the header button; animate the change in the view).
    public func toggle(_ tagID: UUID?) {
        var next = set
        next.toggle(tagID)
        write(next)
    }

    public func setCollapsed(_ tagID: UUID?, _ collapsed: Bool) {
        var next = set
        next.setCollapsed(tagID, collapsed)
        write(next)
    }

    /// Forgets sections of tags that no longer exist; call it when the tag list changes. Writes only when something
    /// went.
    public func prune(existing tagIDs: some Sequence<UUID>) {
        var next = set
        next.prune(existing: tagIDs)
        write(next)
    }

    private func write(_ next: CollapsedSectionSet) {
        guard next != set else { return }
        set = next
        defaults.set(next.stored, forKey: storageKey)
    }
}
