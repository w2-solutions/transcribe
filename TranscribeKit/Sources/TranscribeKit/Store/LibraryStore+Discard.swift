import Foundation
import SwiftData
import TranscribeCore

// Discard Voice (redesign of 2026-12-16, `people.md` "Discard Voice"): one voice in one recording keeps "Speaker N",
// learns nothing and is never asked about again (`RecordingSpeaker.markDiscarded(at:)`, V11 `discardedAt`, synced). Undo
// clears it and restores the suggestion it had. The requirements are in `LibraryStoring` ("Discard Voice").
//
// SKELETON (workstream 0.3): both methods are stubs; tranche 1.6 implements them here (`DiscardVoiceTests`).

/// What a discard took away, for its Undo: the speaker and the suggestion it had (nil when none).
public struct DiscardedVoice: Equatable, Sendable {
    public var recordingID: UUID
    public var key: SpeakerKey
    public var suggestedProfileID: UUID?

    public init(recordingID: UUID, key: SpeakerKey, suggestedProfileID: UUID? = nil) {
        self.recordingID = recordingID; self.key = key; self.suggestedProfileID = suggestedProfileID
    }
}

public extension LibraryStore {
    /// See `LibraryStoring.discardSpeaker(recordingID:key:)`.
    @discardableResult
    func discardSpeaker(recordingID: UUID, key: SpeakerKey) throws -> DiscardedVoice {
        throw StoreError.notImplemented("discardSpeaker")
    }

    /// See `LibraryStoring.undoDiscardSpeaker(_:)`.
    func undoDiscardSpeaker(_ discarded: DiscardedVoice) throws {
        throw StoreError.notImplemented("undoDiscardSpeaker")
    }
}
