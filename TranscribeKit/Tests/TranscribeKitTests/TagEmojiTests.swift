import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// A tag's emoji (redesign round 2, D2): the first character of its synced name, "💼 Work". Titles are matched whatever
/// the emoji, so typing "work" reuses "💼 Work". On the `library` seed: "💼 Work", "Personal", "💡 Ideas".
@Suite("Tags: emoji")
@MainActor
struct TagEmojiTests {
    typealias ID = Seeds.ID

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    @Test func folderSplitsItsName() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let work = try h.store.folder(ID.tagWork), personal = try h.store.folder(ID.tagPersonal)
        #expect(work.emoji == "💼" && work.title == "Work" && work.displayEmoji == "💼")
        #expect(personal.emoji == nil && personal.title == "Personal" && personal.displayEmoji == "🙂")
        #expect(Folder.titleKey("💼 Work") == "work" && Folder.titleKey("work ") == "work")
        #expect(Folder.sameTag("💼 Work", "work") && Folder.sameTag("📁 work", "💼 Work") && !Folder.sameTag("💼", "📁"))
        // The repair key is unchanged: the emoji is part of it.
        #expect(Folder.nameKey("💼 Work") == "💼 work")
    }

    @Test func createWithAnEmojiOrReuseByTitle() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let travel = try h.store.createTag(name: " Travel ", emoji: "✈️")
        #expect(try h.store.folder(travel).name == "✈️ Travel")
        // Typing a title another tag has reuses it, whatever emoji is typed or given; its emoji stays.
        #expect(try h.store.createTag(name: "work") == ID.tagWork)
        #expect(try h.store.createTag(name: "📁 WORK") == ID.tagWork)
        #expect(try h.store.createTag(name: "Work", emoji: "📁") == ID.tagWork)
        #expect(try h.store.folder(ID.tagWork).name == "💼 Work")
        #expect(try h.store.addTag(named: "ideas", toRecording: ID.recordingC) == ID.tagIdeas)
        #expect(try h.recording(ID.recordingC).tagIDSet == [ID.tagIdeas])
        let typed = try h.store.createTag(name: "🎧Podcast")
        #expect(try h.store.folder(typed).name == "🎧 Podcast")
        #expect(try h.count(Folder.self) == 5)
    }

    @Test func invalidNamesAndEmoji() throws {
        let h = try seeded()
        defer { h.cleanup() }
        #expect(throws: StoreError.invalidName) { try h.store.createTag(name: "💼") }
        #expect(throws: StoreError.invalidName) { try h.store.createTag(name: "  ", emoji: "💼") }
        #expect(throws: StoreError.invalidName) { try h.store.createTag(name: "Clients", emoji: "ab") }
        #expect(throws: StoreError.invalidName) { try h.store.createTag(name: "Clients", emoji: "💼💼") }
        // The 40-character limit is on the title; the emoji does not count.
        let forty = String(repeating: "x", count: 40)
        let id = try h.store.createTag(name: forty, emoji: "👨‍👩‍👧")
        #expect(try h.store.folder(id).title == forty)
        #expect(throws: StoreError.invalidName) { try h.store.createTag(name: forty + "y", emoji: "💼") }
    }

    @Test func renameKeepsTheEmojiUnlessTheTextHasOne() throws {
        let h = try seeded()
        defer { h.cleanup() }
        try h.store.renameTag(id: ID.tagWork, name: "Clients")
        #expect(try h.store.folder(ID.tagWork).name == "💼 Clients")
        try h.store.renameTag(id: ID.tagWork, name: "🤝 Clients")
        #expect(try h.store.folder(ID.tagWork).name == "🤝 Clients")
        try h.store.renameTag(id: ID.tagPersonal, name: "Home")
        #expect(try h.store.folder(ID.tagPersonal).name == "Home")
        // A title another tag has merges into it, whatever the emoji.
        try h.store.renameTag(id: ID.tagPersonal, name: "📁 ideas")
        #expect(throws: StoreError.self) { try h.store.folder(ID.tagPersonal) }
        #expect(try h.store.folder(ID.tagIdeas).name == "💡 Ideas")
        #expect(throws: StoreError.invalidName) { try h.store.renameTag(id: ID.tagWork, name: "🤝") }
    }

    @Test func setAndClearTheEmoji() throws {
        let h = try seeded()
        defer { h.cleanup() }
        try h.store.setTagEmoji(id: ID.tagPersonal, emoji: "🏠")
        #expect(try h.store.folder(ID.tagPersonal).name == "🏠 Personal")
        try h.store.setTagEmoji(id: ID.tagWork, emoji: nil)
        let work = try h.store.folder(ID.tagWork)
        #expect(work.name == "Work" && work.emoji == nil && work.displayEmoji == "💼")
        #expect(throws: StoreError.invalidName) { try h.store.setTagEmoji(id: ID.tagWork, emoji: "1") }
        #expect(throws: StoreError.self) { try h.store.setTagEmoji(id: UUID(), emoji: "💼") }
        // The emoji is part of the name, so it syncs as a rename: the save marks the tag.
        let detector = ChangeDetector(store: h.store, clock: .frozen(Seeds.Dates.d))
        detector.startObserving()
        defer { detector.stopObserving() }
        try h.store.setTagEmoji(id: ID.tagWork, emoji: nil)
        #expect(!detector.hasCollected, "no change, no save")
        try h.store.setTagEmoji(id: ID.tagWork, emoji: "🧑‍💻")
        #expect(detector.hasCollected)
    }

    @Test func displayOrderIsByTitle() throws {
        let h = try seeded()
        defer { h.cleanup() }
        _ = try h.store.createTag(name: "Apple", emoji: "🍎")
        _ = try h.store.createTag(name: "zoo")
        let titles = try h.context.fetch(FetchDescriptor<Folder>()).sorted(by: Folder.displayOrder).map(\.title)
        #expect(titles == ["Apple", "Ideas", "Personal", "Work", "zoo"])
    }

    @Test func searchMatchesTheTitleAndTheFullName() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let all = try h.context.fetch(FetchDescriptor<Recording>())
        let tags = try h.context.fetch(FetchDescriptor<Folder>())
        func ids(_ term: String) -> Set<UUID> { Set(LibraryQuery(searchText: term).apply(to: all, tags: tags).map(\.id)) }
        #expect(ids("ideas") == [ID.recordingB])
        #expect(ids("💡") == [ID.recordingB])
        #expect(ids("💼 work") == [ID.recordingA, ID.recordingB])
    }

    // MARK: Picker

    func options() -> [TagOption] {
        [TagOption(id: ID.tagWork, name: "💼 Work", count: 2, createdAt: Seeds.Dates.tagWork),
         TagOption(id: ID.tagPersonal, name: "Personal", createdAt: Seeds.Dates.tagPersonal),
         TagOption(id: ID.tagIdeas, name: "💡 Ideas", count: 1, createdAt: Seeds.Dates.tagIdeas)]
    }

    @Test func pickerMatchesTitles() {
        var model = TagPickerModel(options: options(), query: "", mode: .manage)
        #expect(model.visibleOptions.map(\.title) == ["Ideas", "Personal", "Work"])
        #expect(model.visibleOptions.map(\.displayEmoji) == ["💡", "🙂", "💼"])
        model.query = "wo"
        #expect(model.visibleOptions.map(\.id) == [ID.tagWork] && model.createName == "wo")
        model.query = "work"
        #expect(model.exactMatch?.id == ID.tagWork && model.createName == nil)
        model.query = "📁 Work"
        #expect(model.exactMatch?.id == ID.tagWork && model.createName == nil)
        model.query = "💼"
        #expect(model.createName == nil, "an emoji alone is not a name")
        model.query = "Travel"
        #expect(model.exactMatch == nil && model.createName == "Travel")
    }

    @Test func renameOutcomesKeepTheEmoji() {
        let o = options()
        #expect(TagPickerModel.renameOutcome(id: ID.tagWork, to: "Work", among: o) == .unchanged)
        #expect(TagPickerModel.renameOutcome(id: ID.tagWork, to: "Clients", among: o) == .rename("💼 Clients"))
        #expect(TagPickerModel.renameOutcome(id: ID.tagWork, to: "🤝 Clients", among: o) == .rename("🤝 Clients"))
        #expect(TagPickerModel.renameOutcome(id: ID.tagWork, to: "work", among: o) == .rename("💼 work"))
        #expect(TagPickerModel.renameOutcome(id: ID.tagPersonal, to: "ideas", among: o)
                == .merge(intoID: ID.tagIdeas, name: "💡 Ideas"))
        #expect(TagPickerModel.renameOutcome(id: ID.tagWork, to: "💼", among: o) == .invalid)
    }

    @Test func copyReadsTitles() {
        let work = options()[0]
        #expect(TagCopy.highlightAnnouncement(work, applies: false) == "Work, 2 recordings")
        #expect(TagCopy.sectionHeader("Work", count: 2) == "Work · 2")
        #expect(TagCopy.sectionAccessibilityValue(isCollapsed: true) == "Collapsed")
        #expect(TagCopy.sectionAccessibilityHint(isCollapsed: false) == "Hides these recordings")
    }
}
