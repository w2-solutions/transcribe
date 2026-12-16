import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Discard Voice where it meets code outside `LibraryStore+Discard.swift` (`people.md` "Discard Voice"): a later rematch
/// never suggests a discarded voice, naming it clears the discard, and the transcript and the old Voices list no longer
/// count it as needing a name. These pass once the workstream 1.6 hand-back's changes to `Rematcher.swift`,
/// `LibraryStore.nameSpeaker`, `Recording.speakersNeedingName` (`Schema.swift`) and `TranscriptSpeaker`
/// (`TranscriptViewState.swift`) are in.
@Suite("DiscardVoice wiring")
@MainActor
struct DiscardVoiceWiringTests {
    @Test func aRematchNeverSuggestsADiscardedVoice() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        // As `RematcherTests.aCloseVoiceBecomesASuggestionNeverAnAutoLabel`: this voice is suggested as Sam once C's
        // Speaker 2 is named Sam, unless it was discarded first.
        let id = try h.readyRecording(turns: SeedContent.conversationA,
                                      drafts: [WP3Docs.draft("S1", 1, clean: 9,
                                                             vector: SyntheticVoices.vector(near: .stranger, cosine: 0.85,
                                                                                            variant: 22))])
        _ = try h.store.discardSpeaker(recordingID: id, key: "S1")
        _ = try h.store.nameSpeaker(recordingID: Seeds.ID.recordingC, key: "S2", as: .newPerson(name: "Sam"),
                                    remember: true)
        let s1 = try #require(try h.recording(id).speaker("S1"))
        #expect(s1.label == .unnamed && s1.suggestedProfileID == nil && s1.isDiscarded)
    }

    @Test func namingADiscardedVoiceClearsTheDiscard() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        _ = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingC, key: "S2")
        _ = try h.store.nameSpeaker(recordingID: Seeds.ID.recordingC, key: "S2", as: .newPerson(name: "Sam"),
                                    remember: true)
        let s2 = try #require(try h.recording(Seeds.ID.recordingC).speaker("S2"))
        #expect(s2.label == .named && !s2.isDiscarded && s2.discardedAt == RecordingSpeaker.discardUndone)
    }

    @Test func aDiscardedVoiceNeedsNoName() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        let c = try h.recording(Seeds.ID.recordingC)
        #expect(c.speakersNeedingName.map(\.key) == ["S2"])
        _ = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingC, key: "S2")
        #expect(c.speakersNeedingName.isEmpty)
        let s2 = try #require(c.speaker("S2"))
        #expect(!TranscriptSpeaker(s2, suggestedName: nil).needsName)
        let state = TranscriptViewState(recording: c, document: c.transcript, profileNames: [:])
        #expect(state.speakersNeedingName.isEmpty)
        if case .newVoices = state.banner { Issue.record("a discarded voice is counted as a new voice") }
        #expect(VoicesListModel.waitingRows([c]).isEmpty)
    }
}
