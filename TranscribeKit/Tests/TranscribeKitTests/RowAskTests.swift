import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): the inline ask's types exist; tranche 1.6 writes the real tests here.
@Suite("RowAsk")
struct RowAskTests {
    @Test func theQuestionNamesTheSuggestion() {
        let ask = RowAsk(recordingID: UUID(), key: "S2", suggestedProfileID: UUID(), suggestedName: "Priya")
        #expect(ask.question == "Is this Priya?")
        #expect(RowAsk.resolve(recordingID: UUID(), speakers: []) == nil)
    }
}
