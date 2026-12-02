import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes

/// `TRANSCRIBE_STRETCH`: long talk repeated to a long transcript, for measuring follow playback on hundreds of turns.
@Suite("Stretched long talk")
struct StretchedLongTalkTests {
    @Test func ninetyMinutesIsSixtyBlocksOfLongTalk() {
        let (turns, duration) = SeedContent.stretchedLongTalk(minutes: 90)
        #expect(duration == 90 * 60)
        #expect(turns.count == SeedContent.longTalk.count * 60)
        #expect(turns.count >= 300)
        // In order, never overlapping, and all inside the recording.
        for (a, b) in zip(turns, turns.dropFirst()) { #expect(a.segment.end <= b.segment.start) }
        #expect((turns.last?.segment.end ?? .infinity) <= duration)
        // Block 2 is block 1 shifted by 90 s.
        let first = SeedContent.longTalk[0], second = turns[SeedContent.longTalk.count]
        #expect(second.text == first.text && second.key == first.key)
        #expect(abs(second.segment.start - (first.segment.start + SeedContent.longTalkDuration)) < 1e-9)
    }

    @Test func shortStretchesKeepOneBlock() {
        let (turns, duration) = SeedContent.stretchedLongTalk(minutes: 1)
        #expect(duration == SeedContent.longTalkDuration)
        #expect(turns == SeedContent.longTalk)
    }
}
