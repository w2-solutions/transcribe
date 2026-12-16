import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The inline ask on a home row (`home-timeline.md` "A row", `RowAsk.swift`): which speaker is asked, which never are,
/// and Yes and No reaching the existing confirm and reject paths.
@Suite("RowAsk")
@MainActor
struct RowAskTests {
    let recording = UUID(), priya = UUID(), karan = UUID()

    private func suggested(_ key: SpeakerKey, _ profile: UUID, _ name: String?, seconds: Double,
                           discarded: Bool = false, source: SpeakerSource = .mic) -> RowAsk.Candidate {
        RowAsk.Candidate(key: key, label: .suggested, suggestedProfileID: profile, suggestedName: name, seconds: seconds,
                         isDiscarded: discarded, source: source)
    }

    @Test func theQuestionNamesTheSuggestion() {
        let ask = RowAsk(recordingID: UUID(), key: "S2", suggestedProfileID: UUID(), suggestedName: "Priya")
        #expect(ask.question == "Is this Priya?")
        #expect(ask.toast(for: .yes) == "Saved as Priya" && ask.toast(for: .no) == "Not Priya")
        #expect(RowAsk.resolve(recordingID: UUID(), speakers: []) == nil)
    }

    @Test func asksAboutTheSuggestedSpeakerWithTheMostSpeakingTime() {
        let speakers = [
            RowAsk.Candidate(key: "S1", label: .autoLabelled, seconds: 300),
            suggested("S2", priya, "Priya", seconds: 40),
            suggested("S3", karan, "Karan", seconds: 90),
            RowAsk.Candidate(key: "S4", label: .unnamed, seconds: 500),
        ]
        #expect(RowAsk.resolve(recordingID: recording, speakers: speakers)
                == RowAsk(recordingID: recording, key: "S3", suggestedProfileID: karan, suggestedName: "Karan"))
        // A tie goes to the first in ordinal order.
        let tie = [suggested("S2", priya, "Priya", seconds: 40), suggested("S3", karan, "Karan", seconds: 40)]
        #expect(RowAsk.resolve(recordingID: recording, speakers: tie)?.key == "S2")
    }

    @Test func neverAsksAboutDiscardedMixedOrUnnamedVoices() {
        let speakers = [
            suggested("S1", priya, "Priya", seconds: 90, discarded: true),
            suggested("S2", karan, "Karan", seconds: 80, source: .mixed),
            suggested("S3", karan, nil, seconds: 70),            // the person has not arrived here
            suggested("S4", karan, "  ", seconds: 60),
            RowAsk.Candidate(key: "S5", label: .suggested, suggestedProfileID: nil, suggestedName: "Karan", seconds: 50),
            RowAsk.Candidate(key: "S6", label: .named, suggestedProfileID: karan, suggestedName: "Karan", seconds: 40),
            RowAsk.Candidate(key: "S7", label: .unnamed, seconds: 30),
        ]
        #expect(RowAsk.resolve(recordingID: recording, speakers: speakers) == nil)
        // A voice heard through Mac audio alone is asked.
        let system = [suggested("S1", priya, "Priya", seconds: 10, source: .system)]
        #expect(RowAsk.resolve(recordingID: recording, speakers: system)?.key == "S1")
    }

    @Test func aDismissedQuestionGivesWayToTheNext() {
        let speakers = [suggested("S2", priya, "Priya", seconds: 90), suggested("S3", karan, "Karan", seconds: 40)]
        #expect(RowAsk.resolve(recordingID: recording, speakers: speakers, isDismissed: { $0 == "S2" })?.key == "S3")
        #expect(RowAsk.resolve(recordingID: recording, speakers: speakers, isDismissed: { _ in true }) == nil)
    }

    @Test func theNameIsShownTrimmed() {
        let speakers = [suggested("S2", priya, " Priya ", seconds: 9)]
        #expect(RowAsk.resolve(recordingID: recording, speakers: speakers)?.question == "Is this Priya?")
    }

    @Test func yesNamesTheShownPersonAndNoRejects() {
        let ask = RowAsk(recordingID: recording, key: "S2", suggestedProfileID: priya, suggestedName: "Priya")
        #expect(ask.call(for: .yes) == .name(recordingID: recording, key: "S2", target: .existing(profileID: priya),
                                             remember: true))
        #expect(ask.call(for: .no) == .rejectSuggestion(recordingID: recording, key: "S2"))
    }

    // MARK: Through the store (D's Speaker 2 is suggested as Karan)

    private func harness() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.askKaran)
        return h
    }

    private let names = [Seeds.ID.karan: "Karan", Seeds.ID.liam: "Liam"]

    @Test func aRecordingsAsk() throws {
        let h = try harness()
        defer { h.cleanup() }
        let d = try h.recording(Seeds.ID.recordingD)
        #expect(RowAsk.resolve(recording: d, profileNames: names)
                == RowAsk(recordingID: Seeds.ID.recordingD, key: "S2", suggestedProfileID: Seeds.ID.karan,
                          suggestedName: "Karan"))
        #expect(RowAsk.resolve(recording: d, profileNames: [:]) == nil)
        let c = try h.recording(Seeds.ID.recordingC)
        #expect(RowAsk.resolve(recording: c, profileNames: names) == nil)
    }

    @Test func yesConfirmsAsTheTranscriptDoes() throws {
        let h = try harness()
        defer { h.cleanup() }
        let d = try h.recording(Seeds.ID.recordingD)
        let ask = try #require(RowAsk.resolve(recording: d, profileNames: names))
        let result = try ask.answer(.yes, using: h.store)
        #expect(result?.profileID == Seeds.ID.karan)

        // The same as the transcript's Yes (`confirmSuggestion`) on a fresh copy.
        let other = try harness()
        defer { other.cleanup() }
        let expected = try other.store.confirmSuggestion(recordingID: Seeds.ID.recordingD, key: "S2")
        #expect(result == expected)

        let s2 = try #require(d.speaker("S2"))
        #expect(s2.label == .named && s2.profile?.id == Seeds.ID.karan && s2.suggestedProfileID == nil)
        #expect(RowAsk.resolve(recording: d, profileNames: names) == nil)
    }

    @Test func noRejectsAsTheTranscriptDoes() throws {
        let h = try harness()
        defer { h.cleanup() }
        let negatives = try h.store.profile(Seeds.ID.karan).negatives.count
        let d = try h.recording(Seeds.ID.recordingD)
        let ask = try #require(RowAsk.resolve(recording: d, profileNames: names))
        #expect(try ask.answer(.no, using: h.store) == nil)
        let s2 = try #require(d.speaker("S2"))
        #expect(s2.label == .unnamed && s2.suggestedProfileID == nil && s2.rejectedProfileIDs.contains(Seeds.ID.karan))
        #expect(try h.store.profile(Seeds.ID.karan).negatives.count == negatives + 1)
        #expect(RowAsk.resolve(recording: d, profileNames: names) == nil)
    }

    @Test func aStaleAskChangesNothing() throws {
        let h = try harness()
        defer { h.cleanup() }
        // The row showed Liam, but the store suggests Karan now: neither Yes nor No acts.
        let stale = RowAsk(recordingID: Seeds.ID.recordingD, key: "S2", suggestedProfileID: Seeds.ID.liam,
                           suggestedName: "Liam")
        #expect(try stale.answer(.no, using: h.store) == nil)
        #expect(try stale.answer(.yes, using: h.store) == nil)
        let s2 = try #require(try h.recording(Seeds.ID.recordingD).speaker("S2"))
        #expect(s2.label == .suggested && s2.suggestedProfileID == Seeds.ID.karan && s2.rejectedProfileIDs.isEmpty)

        // Discarded since the row was drawn.
        let ask = RowAsk(recordingID: Seeds.ID.recordingD, key: "S2", suggestedProfileID: Seeds.ID.karan,
                         suggestedName: "Karan")
        _ = try h.store.discardSpeaker(recordingID: Seeds.ID.recordingD, key: "S2")
        #expect(try ask.answer(.yes, using: h.store) == nil)
        #expect(s2.label == .unnamed && s2.profile == nil)

        // A recording that is gone.
        let gone = RowAsk(recordingID: UUID(), key: "S2", suggestedProfileID: Seeds.ID.karan, suggestedName: "Karan")
        #expect(try gone.answer(.no, using: h.store) == nil)
    }
}
