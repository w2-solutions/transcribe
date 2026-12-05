import CryptoKit
import Foundation

/// What a summary is made from (`summaries.md` "Inputs"): one line per turn, `"<Name>: <text>"`, and the recording's
/// pinned language. Every device builds the same lines from the same synced data, so the hash agrees across devices
/// and remakes converge. The prompt reads exactly these lines. The title is not an input.
///
/// Changing how lines are rendered means bumping `version` (a golden test pins the hash).
public struct SummaryInput: Sendable, Equatable {
    /// The rendering version, stored with every summary as `by.inputsVersion`.
    public static let version = 1

    public struct Line: Sendable, Equatable {
        /// The speaker's name, or the fixed English "Speaker N" (never localised).
        public var speaker: String
        /// The turn's text on one line, filler words removed.
        public var text: String
        public init(speaker: String, text: String) { self.speaker = speaker; self.text = text }

        /// `"<speaker>: <text>"` in canonical composition (NFC).
        public var rendered: String { (speaker + ": " + text).precomposedStringWithCanonicalMapping }
    }

    public var lines: [Line]
    /// The pinned language (ISO 639-1), or nil when the recording's language is automatic.
    public var language: String?

    public init(lines: [Line], language: String?) {
        self.lines = lines; self.language = language
    }

    /// Builds the lines from turns: `speaker` names each turn's speaker; each text has filler words removed (always,
    /// whatever the user's filler setting), is put on one line and trimmed; turns with no text left are left out.
    public static func make(turns: [(speaker: String, text: String)], language: String?) -> SummaryInput {
        let lines = turns.compactMap { turn -> Line? in
            let text = FillerWordFilter.filter(turn.text)
                .split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
            return text.isEmpty ? nil : Line(speaker: turn.speaker, text: text)
        }
        return SummaryInput(lines: lines, language: language)
    }

    /// The lines as the prompt reads them, one per turn.
    public var text: String { lines.map(\.rendered).joined(separator: "\n") }

    /// Words spoken (the turns' text only, not the names): tokens with at least one letter or digit.
    public var wordCount: Int {
        lines.reduce(0) { total, line in
            total + line.text.split(whereSeparator: \.isWhitespace)
                .filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }.count
        }
    }

    public var isEmpty: Bool { lines.isEmpty }

    /// `"h1:" + sha256("v<version>\n" + (language ?? "") + "\n" + lines)`, first 32 hex digits.
    public var hash: String {
        let source = "v\(Self.version)\n" + (language ?? "") + "\n" + text
        let digest = SHA256.hash(data: Data(source.utf8))
        return "h1:" + digest.map { String(format: "%02x", $0) }.joined().prefix(32)
    }
}
