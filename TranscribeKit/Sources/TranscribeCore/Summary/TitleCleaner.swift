import Foundation

/// Tidies a title a model wrote (`summaries-engine.md` "Summarising"): the first non-empty line only (the next one
/// when the first is only a "Title" label), a leading "Title:" label, Markdown markers and a bullet removed,
/// surrounding quotes removed (straight, curly, guillemets, backticks; also when unbalanced), trailing punctuation
/// removed, whitespace collapsed. A trailing `?` stays: a question can be a fair title. Returns nil when nothing is
/// left. Length limits are `RecordingSummary.limited()`'s.
public enum TitleCleaner {
    private static let quotes: Set<Character> = ["\"", "'", "`", "“", "”", "‘", "’", "«", "»", "„", "‚", "‹", "›", "「", "」"]
    private static let trailing: Set<Character> = [".", ",", ";", ":", "!", "…", "-", "–", "—", "。", "、"]
    private static let markers: Set<Character> = ["*", "_", "#"]

    public static func clean(_ raw: String) -> String? {
        let lines = raw.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !stripMarkers($0).isEmpty }
        // A label on its own line ("**Title**", "## Title", "Title:") puts the title on the next line.
        let line = (lines.first.map(isLabelOnly) == true ? lines.dropFirst().first : lines.first) ?? ""
        var s = stripMarkers(line)
        s = stripLabel(s)
        s = stripBullet(s)
        // Quotes, markers and trailing punctuation in any order ("\"Title.\"", "**Title**.").
        var previous = ""
        while s != previous {
            previous = s
            s = stripMarkers(s)
            while let first = s.first, quotes.contains(first) { s.removeFirst() }
            while let last = s.last, quotes.contains(last) || trailing.contains(last) { s.removeLast() }
            s = s.trimmingCharacters(in: .whitespaces)
        }
        let collapsed = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }

    private static func stripMarkers(_ s: String) -> String {
        var t = Substring(s)
        while let first = t.first, markers.contains(first) || first.isWhitespace { t.removeFirst() }
        while let last = t.last, markers.contains(last) || last.isWhitespace { t.removeLast() }
        return String(t)
    }

    /// "Title", "**Title:**", "## Title", "Title -": the label alone, with nothing after it.
    private static func isLabelOnly(_ line: String) -> Bool {
        var t = Substring(stripMarkers(line).lowercased())
        while let last = t.last, [":", "-", "–", "—"].contains(last) || markers.contains(last) || last.isWhitespace {
            t.removeLast()
        }
        return t == "title"
    }

    /// "Title: x", "TITLE - x" → "x".
    private static func stripLabel(_ s: String) -> String {
        let lower = s.lowercased()
        guard lower.hasPrefix("title") else { return s }
        var rest = s.dropFirst("title".count)
        rest = rest.drop(while: { markers.contains($0) || $0.isWhitespace })
        guard let first = rest.first, [":", "-", "–", "—"].contains(first) else { return s }
        return stripMarkers(String(rest.dropFirst()))
    }

    /// "- x", "• x", "1. x" → "x".
    private static func stripBullet(_ s: String) -> String {
        SummaryTextParser.bulletContent(Substring(s)).map(String.init) ?? s
    }
}
