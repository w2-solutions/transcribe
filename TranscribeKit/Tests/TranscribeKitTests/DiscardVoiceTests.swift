import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): Discard Voice's types exist; tranche 1.6 writes the real tests here.
@Suite("DiscardVoice")
struct DiscardVoiceTests {
    @Test func anUndoRemembersTheSuggestion() {
        let recording = UUID(), priya = UUID()
        let discarded = DiscardedVoice(recordingID: recording, key: "S2", suggestedProfileID: priya)
        #expect(discarded.recordingID == recording && discarded.key == "S2" && discarded.suggestedProfileID == priya)
        #expect(DiscardedVoice(recordingID: recording, key: "S3").suggestedProfileID == nil)
    }
}
