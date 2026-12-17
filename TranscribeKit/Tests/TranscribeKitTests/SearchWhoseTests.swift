import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Search's Whose filter and the space filter over plain values (`home-timeline.md` "Search", decision 4: a shared
/// copy is never in a space).
@Suite("Search: Whose and spaces")
struct SearchWhoseTests {
    @Test func whoseKeepsWhatItSays() {
        #expect(SearchWhose.all.includes(isShared: true) && SearchWhose.all.includes(isShared: false))
        #expect(SearchWhose.mine.includes(isShared: false) && !SearchWhose.mine.includes(isShared: true))
        #expect(SearchWhose.sharedWithMe.includes(isShared: true) && !SearchWhose.sharedWithMe.includes(isShared: false))
    }

    @Test func whoseWordsAndSlugs() {
        #expect(WhoseFilter.all.title == "Everything")
        #expect(WhoseFilter.mine.title == "Mine")
        #expect(WhoseFilter.sharedWithMe.title == "Shared with me")
        #expect(WhoseFilter.mine.slug == "mine")
        #expect(WhoseFilter.sharedWithMe.slug == "shared")
        #expect(WhoseFilter.searchPills == [.mine, .sharedWithMe])
        #expect(WhoseFilter.menuChoices == [.all, .mine, .sharedWithMe])
    }

    @Test func noSpaceChosenKeepsEverything() {
        #expect(SearchSpaces.matches(spaceID: nil, isShared: true, selected: []))
        #expect(SearchSpaces.matches(spaceID: nil, isShared: false, selected: []))
        #expect(SearchSpaces.matches(spaceID: UUID(), isShared: false, selected: []))
    }

    @Test func aSharedCopyNeverMatchesASpace() {
        let work = UUID()
        #expect(!SearchSpaces.matches(spaceID: nil, isShared: true, selected: [work]))
        // Even a copy that somehow carried the id.
        #expect(!SearchSpaces.matches(spaceID: work, isShared: true, selected: [work]))
    }

    @Test func anOwnRecordingMatchesAnyChosenSpace() {
        let work = UUID(), personal = UUID(), footy = UUID()
        #expect(SearchSpaces.matches(spaceID: work, isShared: false, selected: [work]))
        #expect(SearchSpaces.matches(spaceID: personal, isShared: false, selected: [work, personal]))
        #expect(!SearchSpaces.matches(spaceID: footy, isShared: false, selected: [work, personal]))
        // In no space, or in a space that is not here: matches no chosen space.
        #expect(!SearchSpaces.matches(spaceID: nil, isShared: false, selected: [work]))
        #expect(!SearchSpaces.matches(spaceID: UUID(), isShared: false, selected: [work]))
    }
}
