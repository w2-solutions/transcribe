import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The headphones hint (redesign §5.6): only in a Both recording, through the built-in speakers, while Mac audio has
/// carried sound in the last 5 s.
@Suite("Headphones hint policy")
struct HeadphonesHintPolicyTests {
    static let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func lastSoundIsNowWhenTheLevelIsSound() {
        let earlier = Self.now.addingTimeInterval(-3)
        #expect(HeadphonesHintPolicy.lastSound(previous: nil, systemLevel: 0.5, now: Self.now) == Self.now)
        #expect(HeadphonesHintPolicy.lastSound(previous: earlier, systemLevel: 0.021, now: Self.now) == Self.now)
        #expect(HeadphonesHintPolicy.lastSound(previous: earlier, systemLevel: 0.02, now: Self.now) == earlier,
                "at the threshold is not sound")
        #expect(HeadphonesHintPolicy.lastSound(previous: nil, systemLevel: 0, now: Self.now) == nil)
    }

    @Test func showsOnlyInBothThroughBuiltInSpeakersWithinFiveSeconds() {
        let recent = Self.now.addingTimeInterval(-HeadphonesHintPolicy.recentWindow)
        #expect(HeadphonesHintPolicy.shows(sources: .both, outputIsBuiltInSpeakers: true, lastMacAudioSound: recent, now: Self.now))
        #expect(HeadphonesHintPolicy.shows(sources: .both, outputIsBuiltInSpeakers: true, lastMacAudioSound: Self.now, now: Self.now))
        #expect(!HeadphonesHintPolicy.shows(sources: .both, outputIsBuiltInSpeakers: true,
                                            lastMacAudioSound: recent.addingTimeInterval(-0.1), now: Self.now), "over 5 s ago")
        #expect(!HeadphonesHintPolicy.shows(sources: .both, outputIsBuiltInSpeakers: true, lastMacAudioSound: nil, now: Self.now))
        #expect(!HeadphonesHintPolicy.shows(sources: .both, outputIsBuiltInSpeakers: false, lastMacAudioSound: Self.now, now: Self.now))
        #expect(!HeadphonesHintPolicy.shows(sources: .macAudio, outputIsBuiltInSpeakers: true, lastMacAudioSound: Self.now, now: Self.now))
        #expect(!HeadphonesHintPolicy.shows(sources: .microphone, outputIsBuiltInSpeakers: true, lastMacAudioSound: Self.now, now: Self.now))
    }

    @Test func constants() {
        #expect(HeadphonesHintPolicy.recentWindow == 5)
        #expect(HeadphonesHintPolicy.soundThreshold == 0.02)
        #expect(RecordingSourceCopy.headphonesHint == "Use headphones so the other side isn't recorded twice.", "text unchanged")
    }
}
