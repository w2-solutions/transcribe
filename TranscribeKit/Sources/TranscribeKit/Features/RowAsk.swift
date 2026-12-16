import Foundation
import SwiftData
import TranscribeCore

// The inline ask on a home row (redesign of 2026-12-16, `home-timeline.md` "A row"; board Main): "Is this Priya?" with
// No and Yes, for the suggested speaker with the most speaking time that is not answered or discarded. Yes runs the
// existing confirm path (`LibraryStoring.nameSpeaker` with the suggested person and Remember on, which is what
// `confirmSuggestion` does, by the id the row showed), No the existing reject path (`rejectSuggestion`), as the
// transcript's ask buttons do.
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
        /// Speaking time ("spoke for", `RecordingSpeaker.totalSeconds`): the ask goes to the speaker with the most.
        public var seconds: Double
        public var isDiscarded: Bool
        /// The stream the voice was heard on; a `mixed` voice is never asked about on a row (the transcript still asks).
        public var source: SpeakerSource

        public init(key: SpeakerKey, label: SpeakerLabelState, suggestedProfileID: UUID? = nil,
                    suggestedName: String? = nil, seconds: Double, isDiscarded: Bool = false,
                    source: SpeakerSource = .mic) {
            self.key = key; self.label = label; self.suggestedProfileID = suggestedProfileID
            self.suggestedName = suggestedName; self.seconds = seconds; self.isDiscarded = isDiscarded
            self.source = source
        }

        /// Whether this speaker can be asked about on a row: a suggestion with a person and a name to show, not
        /// discarded, not heard on both streams.
        public var isAskable: Bool {
            guard label == .suggested, suggestedProfileID != nil, !isDiscarded, source != .mixed,
                  let name = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty
            else { return false }
            return true
        }
    }

    /// The row's ask, or nil. Pure. `speakers` in ordinal order; among the askable speakers that are not dismissed
    /// (`isDismissed`, the per-device Not now of `AskDismissals`), the one with the most speaking time, the first one
    /// on a tie.
    public static func resolve(recordingID: UUID, speakers: [Candidate],
                               isDismissed: (SpeakerKey) -> Bool = { _ in false }) -> RowAsk? {
        var best: Candidate?
        for s in speakers where s.isAskable && !isDismissed(s.key) {
            if let current = best, s.seconds <= current.seconds { continue }
            best = s
        }
        guard let best, let id = best.suggestedProfileID, let name = best.suggestedName else { return nil }
        return RowAsk(recordingID: recordingID, key: best.key, suggestedProfileID: id,
                      suggestedName: name.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: Answering

    /// The row's two buttons.
    public enum Answer: Equatable, Sendable { case yes, no }

    /// The store call an answer makes. Yes names the speaker as the person the row showed with Remember on (what
    /// `confirmSuggestion` does, but by the id the user saw, as `NameSpeakerModel` saves a confirmation); No rejects
    /// the suggestion (stores the negative, leaves "Speaker N").
    public enum Call: Equatable, Sendable {
        case name(recordingID: UUID, key: SpeakerKey, target: NameTarget, remember: Bool)
        case rejectSuggestion(recordingID: UUID, key: SpeakerKey)
    }

    public func call(for answer: Answer) -> Call {
        switch answer {
        case .yes: .name(recordingID: recordingID, key: key, target: .existing(profileID: suggestedProfileID), remember: true)
        case .no: .rejectSuggestion(recordingID: recordingID, key: key)
        }
    }

    /// The toast after an answer: "Saved as Priya" or "Not Priya".
    public func toast(for answer: Answer) -> String {
        switch answer {
        case .yes: "Saved as \(suggestedName)"
        case .no: "Not \(suggestedName)"
        }
    }

    /// Answers through the store. Returns the naming's result for Yes, nil for No and for a stale ask.
    ///
    /// A row can be stale (the suggestion changed on another device, or the voice was named or discarded since): the
    /// answer is applied only while the speaker is still suggested as the person the row showed and not discarded;
    /// otherwise nothing changes and nil is returned (the row redraws from the store). So No never rejects a person
    /// the user did not see.
    @MainActor @discardableResult
    public func answer(_ answer: Answer, using store: any LibraryStoring) throws -> NameResult? {
        let recordingID = self.recordingID
        var descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.id == recordingID })
        descriptor.fetchLimit = 1
        guard let r = try store.context.fetch(descriptor).first, let s = r.speaker(key),
              s.label == .suggested, s.suggestedProfileID == suggestedProfileID, !s.isDiscarded else { return nil }
        switch call(for: answer) {
        case .name(let recordingID, let key, let target, let remember):
            return try store.nameSpeaker(recordingID: recordingID, key: key, as: target, remember: remember)
        case .rejectSuggestion(let recordingID, let key):
            try store.rejectSuggestion(recordingID: recordingID, key: key)
            return nil
        }
    }
}

public extension RowAsk.Candidate {
    /// A speaker as the ask reads it; `suggestedName` is the suggested person's name (nil when unknown here).
    @MainActor init(_ speaker: RecordingSpeaker, suggestedName: String?) {
        self.init(key: speaker.key, label: speaker.label, suggestedProfileID: speaker.suggestedProfileID,
                  suggestedName: suggestedName, seconds: speaker.totalSeconds, isDiscarded: speaker.isDiscarded,
                  source: speaker.source)
    }
}

public extension RowAsk {
    /// The ask of a library recording: nil unless it is finished. `profileNames` resolves a suggestion's id to its
    /// name (a suggestion of a person not here yet is not asked). Speakers in ordinal order.
    @MainActor static func resolve(recording: Recording, profileNames: [UUID: String],
                                   isDismissed: (SpeakerKey) -> Bool = { _ in false }) -> RowAsk? {
        guard recording.stage == .ready else { return nil }
        let candidates = recording.sortedSpeakers.map { s in
            Candidate(s, suggestedName: s.suggestedProfileID.flatMap { profileNames[$0] })
        }
        return resolve(recordingID: recording.id, speakers: candidates, isDismissed: isDismissed)
    }
}
