import Foundation
import SwiftData
import TranscribeCore

// Discard Voice (redesign of 2026-12-16, `people.md` "Discard Voice"): one voice in one recording keeps "Speaker N",
// learns nothing and is never asked about again (`RecordingSpeaker.markDiscarded(at:)`, V11 `discardedAt`, synced). Undo
// clears it and restores the suggestion it had. The requirements are in `LibraryStoring` ("Discard Voice").
//
// What keeps a discarded voice from being asked about: the discard clears its suggestion here, and every reader that
// lists or asks skips `isDiscarded` (`Recording.speakersNeedingName`, `Rematcher`, `TranscriptSpeaker`, `RowAsk`,
// `PeopleListModel`). It stays in the matching cohort (`matchCohort`), as every unnamed voice does: that only protects
// other people from a wrong label.

/// What a discard took away, for its Undo: the speaker and the suggestion it had (nil when none).
public struct DiscardedVoice: Equatable, Sendable {
    public var recordingID: UUID
    public var key: SpeakerKey
    public var suggestedProfileID: UUID?
    /// The suggestion's score, put back with it.
    public var matchScore: Double?

    public init(recordingID: UUID, key: SpeakerKey, suggestedProfileID: UUID? = nil, matchScore: Double? = nil) {
        self.recordingID = recordingID; self.key = key; self.suggestedProfileID = suggestedProfileID
        self.matchScore = matchScore
    }
}

public extension LibraryStore {
    /// See `LibraryStoring.discardSpeaker(recordingID:key:)`.
    ///
    /// Only a voice without a name can be discarded: a named or auto-labelled speaker (a saved voice, or a name kept
    /// as text) throws `StoreError.invariant`. Sets `discardedAt` to now, clears the suggestion and its scores, and
    /// leaves the label `unnamed`; writes no sample and no negative, and never touches `rejectedProfileIDs`. A voice
    /// already discarded keeps its date and returns no suggestion (there is none to give back). One save, which syncs
    /// the speaker's `discard` and `label` groups like any other speaker edit.
    @discardableResult
    func discardSpeaker(recordingID: UUID, key: SpeakerKey) throws -> DiscardedVoice {
        let r = try recording(recordingID)
        let s = try speaker(key, in: r)
        guard s.label == .unnamed || s.label == .suggested, !s.hasName else {
            throw StoreError.invariant("speaker \(key) in \(recordingID) has a name; only an unnamed voice is discarded")
        }
        guard !s.isDiscarded else { return DiscardedVoice(recordingID: recordingID, key: key) }
        let suggestion = s.label == .suggested ? s.suggestedProfileID : nil
        let discarded = DiscardedVoice(recordingID: recordingID, key: key, suggestedProfileID: suggestion,
                                       matchScore: suggestion == nil ? nil : s.matchScore)
        s.markDiscarded(at: clock.now)
        s.label = .unnamed
        s.suggestedProfileID = nil
        s.matchScore = nil
        s.matchMargin = nil
        try context.save()
        return discarded
    }

    /// See `LibraryStoring.undoDiscardSpeaker(_:)`.
    ///
    /// Clears the discard (`RecordingSpeaker.undoDiscard()`, a value that syncs) and puts the suggestion back when it
    /// still holds: the speaker is still unnamed with no suggestion of its own, the person still exists here, the
    /// speaker has not rejected them since, and nobody else in the recording is that person or suggested as them (a
    /// person appears at most once per recording, as `Rematcher` keeps it). Nothing happens when the voice is not
    /// discarded any more (named since, or undone on another device). Throws `StoreError.notFound` when the recording
    /// or the speaker is gone.
    func undoDiscardSpeaker(_ discarded: DiscardedVoice) throws {
        let r = try recording(discarded.recordingID)
        let s = try speaker(discarded.key, in: r)
        guard s.isDiscarded else { return }
        s.undoDiscard()
        if let id = discarded.suggestedProfileID, s.label == .unnamed, s.suggestedProfileID == nil, !s.hasName,
           !s.rejectedProfileIDs.contains(id), (try? profile(id)) != nil,
           !r.speakers.contains(where: { $0.id != s.id && ($0.profile?.id == id || $0.suggestedProfileID == id) }) {
            s.label = .suggested
            s.suggestedProfileID = id
            s.matchScore = discarded.matchScore
            s.matchMargin = nil
        }
        try context.save()
    }
}
