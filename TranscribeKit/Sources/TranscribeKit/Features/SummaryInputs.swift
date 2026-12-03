import Foundation
import TranscribeCore

/// A stored recording's summary inputs (`summaries.md` "Inputs"). One line per turn of the transcript, named by the
/// turn's effective speaker: the speaker's `displayName` when it is named or auto-labelled, else the fixed English
/// "Speaker N" (a suggestion is never used); filler words always removed. The language is the recording's pinned
/// language (nil when automatic). The title is not an input.
@MainActor public enum SummaryInputs {
    /// What a turn prints as when the recording has no speaker with its key, or the turn has none. Fixed English.
    public static let unknownSpeakerName = "Speaker"

    public static func make(_ r: Recording) -> SummaryInput {
        let byKey = Dictionary(r.speakers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let turns = (r.transcript?.turns ?? []).map { turn -> (speaker: String, text: String) in
            (speaker: turn.effectiveSpeakerKey.flatMap { byKey[$0] }.map(name) ?? unknownSpeakerName, text: turn.text)
        }
        return SummaryInput.make(turns: turns, language: r.languageRaw)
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
