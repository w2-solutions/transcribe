import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): Whose and the space filter exist; tranche 1.5 writes the real tests (and
// `SearchSpacesTests`).
@Suite("SearchWhose")
struct SearchWhoseTests {
    @Test func whoseKeepsWhatItSays() {
        #expect(SearchWhose.all.includes(isShared: true) && SearchWhose.all.includes(isShared: false))
        #expect(SearchWhose.mine.includes(isShared: false) && !SearchWhose.mine.includes(isShared: true))
        #expect(SearchWhose.sharedWithMe.includes(isShared: true) && !SearchWhose.sharedWithMe.includes(isShared: false))
    }

    @Test func noSpaceChosenKeepsEverything() {
        #expect(SearchSpaces.matches(spaceID: nil, isShared: true, selected: []))
    }
}
