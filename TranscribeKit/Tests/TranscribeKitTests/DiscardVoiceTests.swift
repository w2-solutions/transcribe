import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Discard Voice (`people.md` "Discard Voice", `LibraryStore+Discard.swift`): one voice in one recording keeps
/// "Speaker N", learns nothing and is never asked about again; Undo puts back what it had. The parts that need changes
/// in files other than the store's discard file (the rematch, naming, the transcript) are in `DiscardVoiceWiringTests`.
@Suite("DiscardVoice")
@MainActor
struct DiscardVoiceTests {
    @Test func anUndoRemembersTheSuggestion() {
        let recording = UUID(), priya = UUID()
        let discarded = DiscardedVoice(recordingID: recording, key: "S2", suggestedProfileID: priya, matchScore: 0.5)
        #expect(discarded.recordingID == recording && discarded.key == "S2" && discarded.suggestedProfileID == priya)
        #expect(discarded.matchScore == 0.5)
        let plain = DiscardedVoice(recordingID: recording, key: "S3")
        #expect(plain.suggestedProfileID == nil && plain.matchScore == nil)
    }

    /// D's Speaker 2 is suggested as Karan (0.47).
    private func suggestedHarness() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.askKaran)
        return h
    }

    @Test func discardingASuggestedVoiceClearsTheSuggestionAndLearnsNothing() throws {
        let h = try suggestedHarness()
        defer { h.cleanup() }
        let samples = try h.count(VoiceSample.self), negatives = try h.count(VoiceNegative.self)
        let before = try #require(try h.recording(Seeds.ID.recordingD).speaker("S2"))
        let rejected = before.rejectedProfileIDs

        let discarded = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingD, key: "S2")
        #expect(discarded == DiscardedVoice(recordingID: Seeds.ID.recordingD, key: "S2",
                                            suggestedProfileID: Seeds.ID.karan, matchScore: 0.47))

        let s2 = try #require(try h.recording(Seeds.ID.recordingD).speaker("S2"))
        #expect(s2.isDiscarded && s2.discardedAt == Seeds.Dates.d)
        #expect(s2.label == .unnamed && s2.suggestedProfileID == nil && s2.matchScore == nil && s2.matchMargin == nil)
        #expect(s2.profile == nil && s2.nameSnapshot == nil && s2.displayName == "Speaker 2")
        #expect(s2.rejectedProfileIDs == rejected)
        #expect(try h.count(VoiceSample.self) == samples)
        #expect(try h.count(VoiceNegative.self) == negatives)
        // Liam, auto-labelled in the same recording, is untouched.
        #expect(try h.recording(Seeds.ID.recordingD).speaker("S1")?.label == .autoLabelled)
    }

    @Test func undoPutsTheSuggestionBack() throws {
        let h = try suggestedHarness()
        defer { h.cleanup() }
        let discarded = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingD, key: "S2")
        try h.store.undoDiscardSpeaker(discarded)
        let s2 = try #require(try h.recording(Seeds.ID.recordingD).speaker("S2"))
        #expect(!s2.isDiscarded && s2.discardedAt == RecordingSpeaker.discardUndone)
        #expect(s2.label == .suggested && s2.suggestedProfileID == Seeds.ID.karan && s2.matchScore == 0.47)
    }

    @Test func undoLeavesOutASuggestionOfAForgottenPerson() throws {
        let h = try suggestedHarness()
        defer { h.cleanup() }
        let discarded = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingD, key: "S2")
        try h.store.forgetProfile(Seeds.ID.karan)
        try h.store.undoDiscardSpeaker(discarded)
        let s2 = try #require(try h.recording(Seeds.ID.recordingD).speaker("S2"))
        #expect(!s2.isDiscarded && s2.label == .unnamed && s2.suggestedProfileID == nil)
    }

    @Test func undoLeavesOutASuggestionOfSomeoneAlreadyInTheRecording() throws {
        let h = try suggestedHarness()
        defer { h.cleanup() }
        // D's Speaker 2 suggested as Liam, who is already D's Speaker 1.
        let s2 = try #require(try h.recording(Seeds.ID.recordingD).speaker("S2"))
        s2.suggestedProfileID = Seeds.ID.liam
        try h.context.save()
        let discarded = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingD, key: "S2")
        #expect(discarded.suggestedProfileID == Seeds.ID.liam)
        try h.store.undoDiscardSpeaker(discarded)
        #expect(s2.label == .unnamed && s2.suggestedProfileID == nil && !s2.isDiscarded)
    }

    @Test func discardingAPlainUnnamedVoice() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        let discarded = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingC, key: "S2")
        #expect(discarded == DiscardedVoice(recordingID: Seeds.ID.recordingC, key: "S2"))
        let s2 = try #require(try h.recording(Seeds.ID.recordingC).speaker("S2"))
        #expect(s2.isDiscarded && s2.label == .unnamed)
        try h.store.undoDiscardSpeaker(discarded)
        #expect(!s2.isDiscarded && s2.discardedAt == RecordingSpeaker.discardUndone && s2.label == .unnamed)
        #expect(s2.suggestedProfileID == nil)
    }

    @Test func aNamedVoiceIsNeverDiscarded() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        #expect(throws: StoreError.self) { try h.store.discardSpeaker(recordingID: Seeds.ID.recordingC, key: "S1") }
        #expect(throws: StoreError.self) { try h.store.discardSpeaker(recordingID: Seeds.ID.recordingA, key: "S2") }
        // A name kept as text (Remember off) is a name too.
        _ = try h.store.nameSpeaker(recordingID: Seeds.ID.recordingC, key: "S2", as: .newPerson(name: "Sam"),
                                    remember: false)
        #expect(throws: StoreError.self) { try h.store.discardSpeaker(recordingID: Seeds.ID.recordingC, key: "S2") }
        #expect(try h.recording(Seeds.ID.recordingC).speaker("S2")?.discardedAt == nil)
        #expect(throws: StoreError.self) { try h.store.discardSpeaker(recordingID: UUID(), key: "S2") }
        #expect(throws: StoreError.self) { try h.store.discardSpeaker(recordingID: Seeds.ID.recordingC, key: "S9") }
    }

    @Test func discardingTwiceKeepsTheFirstAndGivesNothingBack() throws {
        let h = try suggestedHarness()
        defer { h.cleanup() }
        _ = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingD, key: "S2")
        let again = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingD, key: "S2")
        #expect(again.suggestedProfileID == nil)
        let s2 = try #require(try h.recording(Seeds.ID.recordingD).speaker("S2"))
        #expect(s2.isDiscarded && s2.discardedAt == Seeds.Dates.d)
    }

    @Test func undoAfterTheVoiceWasNamedChangesNoName() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        let discarded = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingC, key: "S2")
        _ = try h.store.nameSpeaker(recordingID: Seeds.ID.recordingC, key: "S2", as: .newPerson(name: "Sam"),
                                    remember: true)
        try h.store.undoDiscardSpeaker(discarded)
        let s2 = try #require(try h.recording(Seeds.ID.recordingC).speaker("S2"))
        #expect(s2.label == .named && s2.displayName == "Sam" && !s2.isDiscarded)
    }

    /// A name beside a discard (what sync leaves when one device discards while another names the voice) reads as not
    /// discarded, so filing and the share sheet count the person. Before the fix the voice stayed discarded.
    @Test func aNamedVoiceIsNeverReadAsDiscarded() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        _ = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingC, key: "S2")
        let s2 = try #require(try h.recording(Seeds.ID.recordingC).speaker("S2"))
        #expect(s2.isDiscarded)
        // As the merge writes it: the label group from the device that named, the discard group from the other.
        s2.label = .named
        s2.profile = try h.store.profile(Seeds.ID.karan)
        try h.context.save()
        #expect(s2.discardedAt == Seeds.Dates.d)
        #expect(!s2.isDiscarded)
        // A name kept as text (Remember off) is a name too.
        s2.profile = nil
        s2.nameSnapshot = "Sam"
        #expect(!s2.isDiscarded)
        s2.nameSnapshot = nil
        s2.label = .unnamed
        #expect(s2.isDiscarded)
    }

    @Test func undoOfAGoneRecordingThrows() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        let discarded = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingC, key: "S2")
        try h.store.delete(id: Seeds.ID.recordingC)
        #expect(throws: StoreError.self) { try h.store.undoDiscardSpeaker(discarded) }
    }

    @Test func undoOfAVoiceNotDiscardedDoesNothing() throws {
        let h = try suggestedHarness()
        defer { h.cleanup() }
        try h.store.undoDiscardSpeaker(DiscardedVoice(recordingID: Seeds.ID.recordingD, key: "S2",
                                                      suggestedProfileID: Seeds.ID.liam))
        let s2 = try #require(try h.recording(Seeds.ID.recordingD).speaker("S2"))
        #expect(s2.discardedAt == nil && s2.suggestedProfileID == Seeds.ID.karan)
    }

    @Test func aDiscardedVoiceLeavesThePeopleListAndTheRowAsk() throws {
        let h = try suggestedHarness()
        defer { h.cleanup() }
        let recordings = try h.context.fetch(FetchDescriptor<Recording>())
        let names = [Seeds.ID.karan: "Karan", Seeds.ID.liam: "Liam"]
        func listed() -> [String] {
            let voices = PeopleListModel.unnamedVoices(in: recordings, profileNames: names)
            return PeopleListModel.content(unnamed: voices, people: [], spaceID: nil, showAllUnnamed: true)
                .unnamed.map(\.title)
        }
        let d = try h.recording(Seeds.ID.recordingD)
        #expect(listed().contains("Karan?"))
        #expect(RowAsk.resolve(recording: d, profileNames: names) != nil)

        _ = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingD, key: "S2")
        #expect(!listed().contains("Karan?"))
        #expect(RowAsk.resolve(recording: d, profileNames: names) == nil)
    }
}

extension SyncSuites {
    /// A discard and its Undo, made through the store, reach the other device (the field itself: `SyncSpaceFieldsTests`).
    @Suite("Sync: Discard Voice")
    @MainActor
    struct SyncDiscardVoiceTests {
        @Test func aDiscardAndItsUndoReachTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            // r2's Speaker 1 is suggested as Karan on A, and so on B after the first settle.
            #expect(t.b.recording(t.r2)?.speaker("S1")?.suggestedProfileID == t.karan)

            let discarded = try t.a.store.discardSpeaker(recordingID: t.r2, key: "S1")
            #expect(discarded.suggestedProfileID == t.karan)
            await t.settleBoth()
            for d in t.devices {
                let s1 = d.recording(t.r2)?.speaker("S1")
                #expect(s1?.isDiscarded == true && s1?.label == .unnamed && s1?.suggestedProfileID == nil, "\(d.name)")
            }
            expectConverged(t.devices)

            try t.a.store.undoDiscardSpeaker(discarded)
            await t.settleBoth()
            for d in t.devices {
                let s1 = d.recording(t.r2)?.speaker("S1")
                #expect(s1?.isDiscarded == false && s1?.discardedAt == RecordingSpeaker.discardUndone, "\(d.name)")
                #expect(s1?.label == .suggested && s1?.suggestedProfileID == t.karan, "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// One device discards a voice while the other names it, and the naming device saves last: the name wins on
        /// both devices and the voice reads as not discarded (its `discardedAt` from the other device stays, harmless).
        @Test func aNamingMeetingADiscardElsewhereWins() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            _ = try t.a.store.discardSpeaker(recordingID: t.r2, key: "S1")
            _ = try t.b.store.nameSpeaker(recordingID: t.r2, key: "S1", as: .existing(profileID: t.karan), remember: true)
            await t.a.sync.syncNow()
            await t.b.sync.syncNow()   // B meets A's discard and keeps its own label
            await t.settleBoth()
            for d in t.devices {
                let s1 = d.recording(t.r2)?.speaker("S1")
                #expect(s1?.label == .named && s1?.profile?.id == t.karan, "\(d.name)")
                #expect(s1?.isDiscarded == false, "\(d.name)")
            }
            expectConverged(t.devices)
        }
    }
}
