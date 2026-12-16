import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): the share sheet's types exist; tranche 1.7 writes the real tests here.
@Suite("ShareSheetModel")
struct ShareSheetModelTests {
    @Test func startsAtTranscriptWithNobodyTicked() {
        let model = ShareSheetModel(targetTitle: "Site handover with Karan", people: [])
        #expect(model.level == .transcript && model.ticked.isEmpty)
        #expect(model.buttonTitle == "Share")
        #expect(SharePairing.allCases == [.paired, .invited, .notInvited])
    }
}
