import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): filing's types exist; tranche 1.4 writes the real tests here.
@Suite("SpaceFiling")
struct SpaceFilingTests {
    @Test func aSpaceSetByHandIsNeverChanged() {
        let input = SpaceFiling.Input(speakers: [], meProfileID: nil, deviceID: "device", spaces: [],
                                      spaceSetByHand: true)
        #expect(SpaceFiling.decide(input) == .unchanged)
        #expect(SpaceFiling.space(for: input) == nil)
    }
}
