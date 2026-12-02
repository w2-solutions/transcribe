import Foundation
import Testing
@testable import TranscribeKit

/// The tag picker's list, its Create row, renaming and its wording (redesign §5.9).
@Suite("Tag picker model")
struct TagPickerModelTests {
    static let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
    static func option(_ name: String, applied: Bool = false, count: Int = 0, age: TimeInterval = 0,
                       id: UUID = UUID()) -> TagOption {
        TagOption(id: id, name: name, count: count, isApplied: applied, createdAt: base.addingTimeInterval(age))
    }

    static let work = option("Work", applied: true, count: 2)
    static let ideas = option("Ideas", count: 1)
    static let personal = option("Personal")
    static let workshop = option("Workshop")
    static let homework = option("Homework", applied: true)
    static let all = [work, ideas, personal, workshop, homework]

    static func names(_ model: TagPickerModel) -> [String] { model.visibleOptions.map(\.name) }

    @Test func manageModeListsEveryTagInDisplayOrder() {
        #expect(Self.names(TagPickerModel(options: Self.all, query: "", mode: .manage))
                == ["Homework", "Ideas", "Personal", "Work", "Workshop"])
    }

    @Test func applyModeListsAppliedTagsFirst() {
        #expect(Self.names(TagPickerModel(options: Self.all, query: "", mode: .apply))
                == ["Homework", "Work", "Ideas", "Personal", "Workshop"])
    }

    @Test func queryFiltersPrefixFirstThenContains() {
        #expect(Self.names(TagPickerModel(options: Self.all, query: "work", mode: .manage)) == ["Work", "Workshop", "Homework"])
        #expect(Self.names(TagPickerModel(options: Self.all, query: "  WORK ", mode: .manage)) == ["Work", "Workshop", "Homework"])
        // Apply mode: applied first, then prefix before contains within each part.
        #expect(Self.names(TagPickerModel(options: Self.all, query: "work", mode: .apply)) == ["Work", "Homework", "Workshop"])
        #expect(Self.names(TagPickerModel(options: Self.all, query: "zebra", mode: .apply)).isEmpty)
    }

    @Test func equalNamesSortOldestFirstThenByID() {
        let older = Self.option("Same", age: -10), newer = Self.option("Same", age: 10)
        #expect(TagPickerModel(options: [newer, older], query: "", mode: .manage).visibleOptions.map(\.id) == [older.id, newer.id])
        #expect(Self.names(TagPickerModel(options: [Self.option("Tag 10"), Self.option("Tag 2")], query: "", mode: .manage))
                == ["Tag 2", "Tag 10"])
    }

    @Test func trimmedQueryIsTrimmedAndCutAt40() {
        #expect(TagPickerModel(options: [], query: "  Client X  ", mode: .apply).trimmedQuery == "Client X")
        let long = String(repeating: "x", count: 45)
        #expect(TagPickerModel(options: [], query: long, mode: .apply).trimmedQuery.count == 40)
        #expect(TagPickerModel.maxLength == 40)
    }

    @Test func createNameOnlyForANewName() {
        #expect(TagPickerModel(options: Self.all, query: " Client X ", mode: .apply).createName == "Client X")
        #expect(TagPickerModel(options: Self.all, query: "work", mode: .apply).createName == nil, "same nameKey as Work")
        #expect(TagPickerModel(options: Self.all, query: "  WORK  ", mode: .apply).createName == nil)
        #expect(TagPickerModel(options: Self.all, query: "Wor", mode: .apply).createName == "Wor")
        #expect(TagPickerModel(options: Self.all, query: "   ", mode: .apply).createName == nil)
    }

    @Test func clampCutsAt40Characters() {
        #expect(TagPickerModel.clamp("Short") == "Short")
        #expect(TagPickerModel.clamp(String(repeating: "é", count: 41)) == String(repeating: "é", count: 40))
        #expect(TagPickerModel.clamp(String(repeating: "a", count: 40)).count == 40)
    }

    @Test func renameOutcomes() {
        let opts = Self.all
        #expect(TagPickerModel.renameOutcome(id: Self.work.id, to: "Work", among: opts) == .unchanged)
        #expect(TagPickerModel.renameOutcome(id: Self.work.id, to: "  Work ", among: opts) == .unchanged)
        #expect(TagPickerModel.renameOutcome(id: Self.work.id, to: "Jobs", among: opts) == .rename("Jobs"))
        #expect(TagPickerModel.renameOutcome(id: Self.work.id, to: "work", among: opts) == .rename("work"), "a case change renames")
        #expect(TagPickerModel.renameOutcome(id: Self.work.id, to: " ideas ", among: opts)
                == .merge(intoID: Self.ideas.id, name: "Ideas"))
        #expect(TagPickerModel.renameOutcome(id: Self.work.id, to: "   ", among: opts) == .invalid)
        #expect(TagPickerModel.renameOutcome(id: Self.work.id, to: String(repeating: "x", count: 41), among: opts) == .invalid)
        #expect(TagPickerModel.renameOutcome(id: Self.work.id, to: String(repeating: "x", count: 40), among: opts)
                == .rename(String(repeating: "x", count: 40)))
    }

    @Test func deleteMessages() {
        #expect(TagCopy.deleteMessage(count: 0, syncOn: false) == "No recordings use it.")
        #expect(TagCopy.deleteMessage(count: 0, syncOn: true) == "No recordings use it.")
        #expect(TagCopy.deleteMessage(count: 1, syncOn: false) == "It comes off 1 recording. The recording stays.")
        #expect(TagCopy.deleteMessage(count: 1, syncOn: true) == "It comes off 1 recording on all your devices. The recording stays.")
        #expect(TagCopy.deleteMessage(count: 4, syncOn: false) == "It comes off 4 recordings. The recordings stay.")
        #expect(TagCopy.deleteMessage(count: 4, syncOn: true) == "It comes off 4 recordings on all your devices. The recordings stay.")
    }

    @Test func titlesAndRows() {
        #expect(TagCopy.deleteTitle("Work") == "Delete the tag “Work”?")
        #expect(TagCopy.mergeTitle("Work") == "Merge with “Work”?")
        #expect(TagCopy.mergeMessage(from: "Wrok", into: "Work") == "Recordings tagged Wrok will be tagged Work instead.")
        #expect(TagCopy.createRow("Client X") == "Create “Client X”")
        let work = TagOption(id: UUID(), name: "Work", count: 2, isApplied: true, createdAt: Date())
        #expect(TagCopy.highlightAnnouncement(work, applies: true) == "Work, applied, 2 recordings")
        let ideas = TagOption(id: UUID(), name: "Ideas", count: 1, createdAt: Date())
        #expect(TagCopy.highlightAnnouncement(ideas, applies: true) == "Ideas, not applied, 1 recording")
        #expect(TagCopy.highlightAnnouncement(ideas, applies: false) == "Ideas, 1 recording")
        #expect(TagCopy.chipLabel("Work") == "Tag, Work")
        #expect(TagCopy.sectionHeader("Work", count: 2) == "Work · 2")
        #expect(TagCopy.sectionHeader(nil, count: 1) == "No tag · 1")
        #expect(TagCopy.sectionAccessibilityLabel("Work", count: 2) == "Work, 2 recordings")
        #expect(TagCopy.sectionAccessibilityLabel(nil, count: 1) == "No tag, 1 recording")
    }
}
