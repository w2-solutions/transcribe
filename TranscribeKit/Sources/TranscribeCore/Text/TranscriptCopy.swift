import Foundation

/// The one formatter behind every way a transcript leaves the app as text (redesign §5.1): the Copy control, ⇧⌘C and
/// ⌥⇧⌘C, the row menu's Copy transcript, auto copy, Share, Export and Copy turn. Pure, so the exact text is pinned by
/// `TranscriptCopyTests`. Claude's MCP format (`TranscribeMCP/Format`) is separate and not built from this.
///
/// Times are `DisplayFormat.turnTime` (rounded to the nearest second, as the screen shows them), in the long form on
/// every line of a recording of an hour or more. A suggestion is never printed: the caller's `name` returns the
/// speaker's display name ("Speaker 2"), never "Karan?".
public enum TranscriptCopy {
    public enum Style: Sendable, Equatable { case withSpeakersAndTimes, textOnly }

    /// The lines above an exported or shared transcript.
    public struct Header: Sendable, Equatable {
        /// nil (or blank) = untitled: the header starts with the date line.
        public var title: String?
        public var start: Date
        public var duration: TimeInterval
        /// Display names, in ordinal order.
        public var speakers: [String]
        /// Tag names, in display order.
        public var tags: [String]
        public init(title: String?, start: Date, duration: TimeInterval, speakers: [String] = [], tags: [String] = []) {
            self.title = title; self.start = start; self.duration = duration; self.speakers = speakers; self.tags = tags
        }
    }

    public static let speakersLabel = "Speakers:"
    public static let tagsLabel = "Tags:"

    /// Turns separated by one blank line. With speakers and times each turn is headed "Liam · 0:01" (a turn without a
    /// speaker, while processing or with Identify speakers off, by its time alone); text only is the turns' text. The
    /// effective key (a "Just this turn" override) names each turn. Turns that are empty, after filler removal when
    /// `hideFillers` is on, are left out.
    public static func body(_ document: TranscriptDocument, style: Style, hideFillers: Bool, longForm: Bool,
                            name: (SpeakerKey) -> String) -> String {
        var blocks: [String] = []
        for turn in document.turns {
            let text = turnText(turn.text, hideFillers: hideFillers)
            guard !text.isEmpty else { continue }
            switch style {
            case .textOnly:
                blocks.append(text)
            case .withSpeakersAndTimes:
                blocks.append(self.turn(text: text, speakerName: turn.effectiveSpeakerKey.map(name),
                                        start: turn.range.start, longForm: longForm))
            }
        }
        return blocks.joined(separator: "\n\n")
    }

    /// The title (left out when untitled), "Wed 18 Nov 2026 · 2:29 pm · 12:48", then "Speakers: a, b" and "Tags: a, b"
    /// (each left out when empty). No trailing blank line: `export` adds the one before the body.
    public static func header(_ h: Header, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var lines: [String] = []
        if let title = h.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { lines.append(title) }
        lines.append(DisplayFormat.longDate(h.start, locale: locale, timeZone: timeZone) + " · " + DisplayFormat.duration(h.duration))
        if !h.speakers.isEmpty { lines.append("\(speakersLabel) " + h.speakers.joined(separator: ", ")) }
        if !h.tags.isEmpty { lines.append("\(tagsLabel) " + h.tags.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    /// Share and Export: the header, a blank line, and the body with speakers and times (an hour or more: long times).
    public static func export(_ document: TranscriptDocument, header: Header, hideFillers: Bool,
                              name: (SpeakerKey) -> String) -> String {
        export(document, header: header, hideFillers: hideFillers, locale: .current, timeZone: .current, name: name)
    }

    /// `export` with the header's date written in `locale` and `timeZone` (tests pin these).
    public static func export(_ document: TranscriptDocument, header: Header, hideFillers: Bool, locale: Locale,
                              timeZone: TimeZone, name: (SpeakerKey) -> String) -> String {
        let top = self.header(header, locale: locale, timeZone: timeZone)
        let text = body(document, style: .withSpeakersAndTimes, hideFillers: hideFillers,
                        longForm: DisplayFormat.usesLongTimes(duration: header.duration), name: name)
        return text.isEmpty ? top : top + "\n\n" + text
    }

    /// One turn: "Liam · 0:07\nUh yes, …", or "0:07\nUh yes, …" without a speaker.
    public static func turn(text: String, speakerName: String?, start: TimeInterval, longForm: Bool) -> String {
        let time = DisplayFormat.turnTime(start, longForm: longForm)
        return (speakerName.map { "\($0) · \(time)" } ?? time) + "\n" + text
    }

    /// The longest title part of a file name, in characters.
    public static let fileNameTitleLimit = 80

    /// "Weekly sync.txt": the title with "/", ":" and "\" replaced by "-", trimmed and cut at 80 characters. Untitled
    /// (or a title with nothing left): "Transcript 2026-11-18 14.29.txt" in `timeZone`.
    public static func fileName(title: String?, start: Date, timeZone: TimeZone = .current) -> String {
        var name = (title ?? "")
        for bad in ["/", ":", "\\"] { name = name.replacingOccurrences(of: bad, with: "-") }
        name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(fileNameTitleLimit))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
            f.timeZone = timeZone; f.dateFormat = "yyyy-MM-dd HH.mm"
            name = "Transcript " + f.string(from: start)
        }
        return name + ".txt"
    }

    /// A turn's text as copied: fillers removed when `hideFillers` is on, trimmed.
    public static func turnText(_ raw: String, hideFillers: Bool) -> String {
        (hideFillers ? FillerWordFilter.filter(raw) : raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public extension CopyFormat {
    /// What "Copy when a recording finishes" copies; nil when it is off.
    var style: TranscriptCopy.Style? {
        switch self {
        case .off: nil
        case .textOnly: .textOnly
        case .withSpeakers: .withSpeakersAndTimes
        }
    }
}
