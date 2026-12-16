import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): the Now card's types exist; tranche 1.2 writes the real tests here.
@Suite("NowCard")
struct NowCardTests {
    @Test func nothingLiveOrWaitingIsAnEmptyCard() {
        #expect(NowCard.resolve(NowCard.Input()).isEmpty)
        #expect(NowCardState.resolve(NowCard.Input()) == nil)
    }

    @Test func accessibilityValues() {
        #expect(NowCardState.alwaysOnPaused(reason: "Paused · Low Power Mode").accessibilityValue == "paused")
        #expect(NowCardNotice.iCloudDecision.accessibilityValue == "syncQuestion")
        #expect(NowCardNotice.updateAvailable(version: "0.8.1").accessibilityValue == "update")
    }
}
