import Foundation
import Testing
@testable import TranscribeKit

/// "Group by tag" sections collapse and expand, remembered per device (redesign round 2, D3).
@Suite("Collapsed tag sections")
@MainActor
struct CollapsedTagSectionsTests {
    let work = UUID(uuidString: "F0000000-0000-4000-8000-000000000001")!
    let ideas = UUID(uuidString: "F0000000-0000-4000-8000-000000000003")!

    func freshDefaults() -> UserDefaults {
        let name = "collapsed-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func theSetTogglesAndKeysByTagOrUntagged() {
        var set = CollapsedSectionSet()
        #expect(!set.isCollapsed(work) && !set.isCollapsed(nil))
        set.toggle(work)
        set.toggle(nil)
        #expect(set.isCollapsed(work) && set.isCollapsed(nil) && !set.isCollapsed(ideas))
        #expect(set.keys == [work.uuidString, "untagged"])
        set.toggle(work)
        #expect(!set.isCollapsed(work))
        set.setCollapsed(ideas, true)
        set.setCollapsed(ideas, true)
        #expect(set.stored == [ideas.uuidString, "untagged"].sorted())
        #expect(CollapsedSectionSet.key(for: nil) == CollapsedSectionSet.untaggedKey)
    }

    @Test func pruningForgetsGoneTagsAndKeepsUntagged() {
        var set = CollapsedSectionSet(keys: [work.uuidString, ideas.uuidString, "untagged", "junk"])
        set.prune(existing: [ideas])
        #expect(set.keys == [ideas.uuidString, "untagged"])
    }

    @Test func theStoreRemembersAcrossInstancesAndWritesOnlyChanges() {
        let defaults = freshDefaults()
        let store = CollapsedTagSections(defaults: defaults)
        store.toggle(work)
        store.toggle(nil)
        #expect(defaults.stringArray(forKey: CollapsedTagSections.key) == [work.uuidString, "untagged"].sorted())
        let again = CollapsedTagSections(defaults: defaults)
        #expect(again.isCollapsed(work) && again.isCollapsed(nil) && !again.isCollapsed(ideas))
        again.prune(existing: [ideas])
        #expect(!again.isCollapsed(work) && again.isCollapsed(nil))
        #expect(defaults.stringArray(forKey: CollapsedTagSections.key) == ["untagged"])
        defaults.removeObject(forKey: CollapsedTagSections.key)
        again.prune(existing: [ideas])   // nothing changed: nothing written
        #expect(defaults.stringArray(forKey: CollapsedTagSections.key) == nil)
        again.setCollapsed(nil, false)
        #expect(defaults.stringArray(forKey: CollapsedTagSections.key) == [])
    }

    /// V11 (`voice-tags.md`): the Voices screen's sections are kept under their own key, so collapsing Work there
    /// leaves the Library's Work section as it was, and the other way round.
    @Test func theVoicesSectionsAreKeptApartFromTheLibrarys() {
        let defaults = freshDefaults()
        let library = CollapsedTagSections(defaults: defaults)
        let voices = CollapsedTagSections(defaults: defaults, key: CollapsedTagSections.voicesKey)
        voices.toggle(work)
        #expect(voices.isCollapsed(work) && !library.isCollapsed(work))
        #expect(defaults.stringArray(forKey: CollapsedTagSections.voicesKey) == [work.uuidString])
        #expect(defaults.stringArray(forKey: CollapsedTagSections.key) == nil)
        library.toggle(nil)
        #expect(!voices.isCollapsed(nil))
        #expect(CollapsedTagSections(defaults: defaults, key: CollapsedTagSections.voicesKey).isCollapsed(work))
    }
}
