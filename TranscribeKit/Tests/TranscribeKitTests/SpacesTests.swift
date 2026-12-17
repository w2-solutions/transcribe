import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The spaces' pure helpers (`spaces.md`): the selection, the order, the name check New Space and Rename use, which
/// folders a tag list shows, and Manage Spaces' count lines. (`Testing.Tag` shadows the `Tag` alias here, so the tests
/// say `Folder`.)
@Suite("Spaces")
@MainActor
struct SpacesTests {
    static let made = Date(timeIntervalSince1970: 1_765_000_000)

    func space(_ name: String, order: Int?, id: UUID = UUID(), made: Date = made) -> Folder {
        let f = Folder(id: id, name: name, createdAt: made)
        f.kind = .space
        f.spaceOrder = order
        return f
    }

    func tag(_ name: String) -> Folder { Folder(name: name, createdAt: Self.made) }

    @Test func aSelectionOfASpaceThatIsGoneReadsAsAll() {
        let work = SpaceItem(id: UUID(), name: "Work", order: 0)
        #expect(Spaces.validSelection(work.id, in: [work]) == work.id)
        #expect(Spaces.validSelection(UUID(), in: [work]) == nil)
        #expect(Spaces.validSelection(nil, in: [work]) == nil)
        #expect(work.rules == SpaceRules())
        #expect(SpaceCounts() == SpaceCounts(recordings: 0, people: 0))
    }

    /// Spaces only, by `spaceOrder`; equal or missing orders by name, so the list never jumps.
    @Test func orderedListsSpacesByOrderThenName() {
        let work = space("Work", order: 0), personal = space("Personal", order: 1)
        let club = space("Footy club", order: 1), loose = space("Aardvark", order: nil)
        let ideas = tag("Ideas")
        #expect(Spaces.ordered([loose, ideas, personal, club, work]).map(\.name) == ["Work", "Footy club", "Personal", "Aardvark"])
        #expect(Spaces.items([club, ideas]).map(\.name) == ["Footy club"])
        #expect(Spaces.plainTags([work, ideas, club]).map(\.name) == ["Ideas"])
        #expect(Spaces.spaceIDs([work, ideas]) == [work.id])
    }

    /// One name space for tags and spaces: the tag rules, and a name taken by either refused with its own message.
    @Test func checkNameFollowsTheTagRulesAcrossTagsAndSpaces() {
        let workTag = tag("💼 Work"), club = space("Footy club", order: 0)
        let all = [workTag, club]
        #expect(Spaces.checkName("  Renovation ", among: all) == .valid(name: "Renovation"))
        #expect(Spaces.checkName("🔨Renovation", among: all) == .valid(name: "🔨 Renovation"))
        #expect(Spaces.checkName("", among: all) == .empty)
        #expect(Spaces.checkName("   ", among: all) == .empty)
        #expect(Spaces.checkName("🔨", among: all) == .empty)
        #expect(Spaces.checkName(String(repeating: "x", count: 41), among: all) == .tooLong)
        #expect(Spaces.checkName(String(repeating: "x", count: 40), among: all).name != nil)

        let byTag = Spaces.checkName("work", among: all)
        #expect(byTag == .taken(kind: .tag, title: "Work"))
        #expect(byTag.message == "A tag is already called “Work”.")
        #expect(byTag.name == nil)
        let bySpace = Spaces.checkName("FOOTY CLUB", among: all)
        #expect(bySpace.message == "A space is already called “Footy club”.")
        // The space being renamed doesn't count against itself.
        #expect(Spaces.checkName("FOOTY CLUB", among: all, excluding: club.id) == .valid(name: "FOOTY CLUB"))
        #expect(Spaces.checkName("Renovation", among: all).message == nil)
    }

    @Test func countLines() {
        #expect(SpaceCounts(recordings: 42, people: 6).line == "42 recordings · 6 people")
        #expect(SpaceCounts(recordings: 1, people: 1).line == "1 recording · 1 person")
        #expect(SpaceCounts().line == "No recordings · No people")
        #expect(Spaces.recordingsText(5) == "5 recordings")
    }
}
