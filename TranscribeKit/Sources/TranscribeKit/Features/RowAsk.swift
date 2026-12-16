import Foundation
import TranscribeCore

// The inline ask on a home row (redesign of 2026-12-16, `home-timeline.md` "A row"; board Main): "Is this Priya?" with
// No and Yes, for the suggested speaker with the most speaking time that is not answered or discarded. Yes runs the
// existing confirm path (`LibraryStoring.confirmSuggestion`), No the existing reject path (`rejectSuggestion`).
//
// SKELETON (workstream 0.3): names and signatures are final; `resolve` is a stub that tranche 1.6 fills, with
// `RowAskTests`.
public struct RowAsk: Equatable, Sendable {
    public var recordingID: UUID
    public var key: SpeakerKey
    public var suggestedProfileID: UUID
    public var suggestedName: String

    public init(recordingID: UUID, key: SpeakerKey, suggestedProfileID: UUID, suggestedName: String) {
        self.recordingID = recordingID; self.key = key; self.suggestedProfileID = suggestedProfileID
        self.suggestedName = suggestedName
    }

    /// "Is this Priya?"
    public var question: String { "Is this \(suggestedName)?" }

    /// One speaker of the row's recording, as the ask reads it.
    public struct Candidate: Equatable, Sendable {
        public var key: SpeakerKey
        public var label: SpeakerLabelState
        public var suggestedProfileID: UUID?
        public var suggestedName: String?
        public var seconds: Double
        public var isDiscarded: Bool

        public init(key: SpeakerKey, label: SpeakerLabelState, suggestedProfileID: UUID? = nil,
                    suggestedName: String? = nil, seconds: Double, isDiscarded: Bool = false) {
            self.key = key; self.label = label; self.suggestedProfileID = suggestedProfileID
            self.suggestedName = suggestedName; self.seconds = seconds; self.isDiscarded = isDiscarded
        }
    }

    /// The row's ask, or nil. Pure.
    ///
    /// SKELETON: never asks (tranche 1.6).
    public static func resolve(recordingID: UUID, speakers: [Candidate]) -> RowAsk? {
        nil
    }
}
