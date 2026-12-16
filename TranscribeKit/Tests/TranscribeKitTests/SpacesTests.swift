import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): the spaces' pure types exist; tranche 1.3 writes the real tests (and `SpacesStoreTests`).
@Suite("Spaces")
struct SpacesTests {
    @Test func aSelectionOfASpaceThatIsGoneReadsAsAll() {
        let work = SpaceItem(id: UUID(), name: "Work", order: 0)
        #expect(Spaces.validSelection(work.id, in: [work]) == work.id)
        #expect(Spaces.validSelection(UUID(), in: [work]) == nil)
        #expect(Spaces.validSelection(nil, in: [work]) == nil)
        #expect(work.rules == SpaceRules())
        #expect(SpaceCounts() == SpaceCounts(recordings: 0, people: 0))
    }
}
