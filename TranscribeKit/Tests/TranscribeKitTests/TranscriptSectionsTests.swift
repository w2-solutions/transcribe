import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

@Suite("Transcript sections (V13)")
struct TranscriptSectionsTests {
    @Test func aSectionSitsAboveTheFirstTurnAtOrAfterItsStart() {
        let a = RecordingSection(start: 0, title: "A", byHand: true)
        let b = RecordingSection(start: 59.8, title: "B", byHand: true)
        let late = RecordingSection(start: 500, title: "Late", byHand: true)
        let starts = TranscriptSections.starts(RecordingSections(sections: [a, b, late]), turnStarts: [1, 30, 60, 90])
        #expect(starts[0]?.title == "A" && starts[2]?.title == "B" && starts.count == 2)
        #expect(TranscriptSections.title(RecordingSection(start: 754, title: "", byHand: true)) == "Section at 12:34")
    }

    @MainActor @Test func foundSectionsKeepHandOnesAndDropNearOnes() {
        let hand = RecordingSection(start: 100, title: "Mine", byHand: true)
        let oldAI = RecordingSection(start: 400, title: "Old", byHand: false)
        let near = RecordingSection(start: 150, title: "Near", byHand: false)
        let far = RecordingSection(start: 700, title: "Far", tagIDs: [UUID()], byHand: false)
        let merged = LibraryStore.merged(current: RecordingSections(sections: [hand, oldAI]), found: [near, far],
                                         foundBy: "m", tagIndex: [:])
        #expect(merged.sections.map(\.title) == ["Mine", "Far"])
        #expect(merged.sections[1].tagIDs.isEmpty, "a tag not on this device is dropped")
        #expect(merged.aiDone && merged.foundBy == "m")
    }
}
