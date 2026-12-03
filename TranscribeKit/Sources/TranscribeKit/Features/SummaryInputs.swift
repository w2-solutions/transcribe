import Foundation
import TranscribeCore

/// A stored recording's summary inputs (`summaries.md` "Inputs"). One line per turn of the transcript, named by the
/// turn's effective speaker: the speaker's `displayName` when it is named or auto-labelled, else the fixed English
/// "Speaker N" (a suggestion is never used); filler words always removed. The language is the recording's pinned
/// language (nil when automatic). The title is not an input.
@MainActor public enum SummaryInputs {
    /// What a turn prints as when the recording has no speaker with its key, or the turn has none. Fixed English.
    public nonisolated static let unknownSpeakerName = "Speaker"

    /// What the inputs are made from, read from a recording on the main actor without decoding anything: the
    /// transcript's JSON, the pinned language and each speaker's printed name by key. `make(_:)` on a `Source` does
    /// the decoding and rendering anywhere, so the hash cache can do it off the main actor.
    public struct Source: Sendable, Equatable {
        public var transcriptData: Data?
        public var language: String?
        /// The printed name of each speaker key. When several speakers share a key (two devices separated the
        /// recording again at once, and sync kept both new sets), the one with the smallest id names it, so every
        /// device renders the same lines whatever order its store returns the speakers in.
        public var names: [String: String]
    }

    /// The cheap part, on the main actor: reads stored values and the speakers, decodes nothing.
    public static func source(_ r: Recording) -> Source {
        var names: [String: String] = [:]
        for s in r.speakers.sorted(by: { $0.id.uuidString < $1.id.uuidString }) where names[s.key] == nil {
            names[s.key] = name(s)
        }
        return Source(transcriptData: r.transcriptData, language: r.languageRaw, names: names)
    }

    /// The expensive part (the transcript's JSON decoded, every turn rendered), callable off the main actor.
    public nonisolated static func make(_ source: Source) -> SummaryInput {
        let transcript = source.transcriptData.flatMap { try? TranscriptDocument.decode($0) }
        let turns = (transcript?.turns ?? []).map { turn -> (speaker: String, text: String) in
            (speaker: turn.effectiveSpeakerKey.flatMap { source.names[$0] } ?? unknownSpeakerName, text: turn.text)
        }
        return SummaryInput.make(turns: turns, language: source.language)
    }

    public static func make(_ r: Recording) -> SummaryInput {
        make(source(r))
    }

    /// The recording's eligibility, from its no-speech flag and its inputs.
    public static func eligibility(_ r: Recording) -> SummaryEligibility {
        SummaryEligibility.check(noSpeech: r.noSpeech, input: make(r))
    }

    /// A named or auto-labelled speaker's display name; anyone else is "Speaker N", never localised.
    static func name(_ s: RecordingSpeaker) -> String {
        switch s.label {
        case .named, .autoLabelled: s.displayName
        case .unnamed, .suggested: "Speaker \(s.ordinal)"
        }
    }
}
