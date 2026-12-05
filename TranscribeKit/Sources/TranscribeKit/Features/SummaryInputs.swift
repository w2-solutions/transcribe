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

    /// The cheap part: reads stored values and the speakers, decodes nothing. Nonisolated so that a reader with its
    /// own context (Claude access's `LibraryReader`) can read a recording's inputs as the app does.
    public nonisolated static func source(_ r: Recording) -> Source {
        Source(transcriptData: r.transcriptData, language: r.languageRaw, names: names(r))
    }

    /// The printed name of each speaker key, the speaker with the smallest id naming a key several share.
    public nonisolated static func names(_ r: Recording) -> [String: String] {
        var names: [String: String] = [:]
        for s in r.speakersByID where names[s.key] == nil {
            names[s.key] = name(s)
        }
        return names
    }

    /// The expensive part (the transcript's JSON decoded, every turn rendered), callable off the main actor.
    public nonisolated static func make(_ source: Source) -> SummaryInput {
        make(source.transcriptData.flatMap { try? TranscriptDocument.decode($0) }, language: source.language,
             names: source.names)
    }

    /// The inputs from a transcript that is already decoded (nil reads as no turns), the same lines as `make(_:)`.
    public nonisolated static func make(_ transcript: TranscriptDocument?, language: String?,
                                        names: [String: String]) -> SummaryInput {
        let turns = (transcript?.turns ?? []).map { turn -> (speaker: String, text: String) in
            (speaker: turn.effectiveSpeakerKey.flatMap { names[$0] } ?? unknownSpeakerName, text: turn.text)
        }
        return SummaryInput.make(turns: turns, language: language)
    }

    public static func make(_ r: Recording) -> SummaryInput {
        make(source(r))
    }

    /// The recording's eligibility, from its no-speech flag and its inputs.
    public static func eligibility(_ r: Recording) -> SummaryEligibility {
        SummaryEligibility.check(noSpeech: r.noSpeech, input: make(r))
    }

    /// A named or auto-labelled speaker's display name; anyone else is "Speaker N", never localised.
    nonisolated static func name(_ s: RecordingSpeaker) -> String {
        switch s.label {
        case .named, .autoLabelled: s.displayName
        case .unnamed, .suggested: "Speaker \(s.ordinal)"
        }
    }
}
