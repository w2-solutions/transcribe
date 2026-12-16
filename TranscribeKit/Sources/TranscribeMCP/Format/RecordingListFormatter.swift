import Foundation

/// The text of a list_recordings result (§3.4).
enum RecordingListFormatter {
    static let empty = "No finished recordings match."
    /// At most this many tags in a list item's `tags:` field, and in a transcript header's, which shares the header
    /// budget with the speakers; each name is cut to `tagNameLimit` characters. Tag names have no length limit.
    static let listTagLimit = 20
    static let headerTagLimit = 10
    static let tagNameLimit = 40
    /// At most this many names when a `tag` names no tag.
    static let knownTagLimit = 50
    /// A list item's `summary:` line holds at most this many characters of the overview.
    static let summaryLineLimit = 240

    static func text(_ page: MCPRecordingPage, args: ListArguments, timeZone: TimeZone) -> String {
        if let known = page.knownTags, let tag = args.tag { return unknownTag(tag, known: known) }
        guard page.total > 0 else { return empty }
        guard !page.items.isEmpty else {
            return "No recordings at this cursor; \(page.total) match in all. Call list_recordings without a cursor to start again."
        }
        let first = args.offset + 1, last = args.offset + page.items.count
        let noun = page.total == 1 ? "recording" : "recordings"
        let shown = first == last ? "\(first) shown" : "\(first)–\(last) shown"
        // Naming the tag tells Claude the filter was applied: an app from before tags ignores the argument and lists
        // everything, without this.
        let tagged = args.tag.map { " with the tag \(quoted($0))" } ?? ""
        var lines = ["\(page.total) \(noun)\(tagged) (\(shown)). Times are in the user's time zone."]
        for (i, r) in page.items.enumerated() {
            lines.append("")
            lines.append("\(first + i). \(TranscriptText.oneLine(r.title))" + (r.titleIsAuto ? TranscriptPager.autoTitleMark : ""))
            lines.append("   id: \(r.id.uuidString)")
            lines.append("   recorded: " + recordedFields(r, timeZone: timeZone, tagLimit: listTagLimit).joined(separator: " · "))
            if !r.speakers.isEmpty {
                lines.append("   speakers: " + r.speakers.map(SpeakerLabelText.bracket).joined(separator: " · "))
            }
            if let line = summaryLine(r.generated) {
                lines.append("   summary" + (r.generated?.outOfDate == true ? " (out of date)" : "") + ": " + line)
            }
            if !args.terms.isEmpty, let s = r.snippet {
                let who = s.speaker.map { "\($0): " } ?? ""
                lines.append("   match: [\(MCPTime.stamp(s.start, longForm: r.duration >= 3600))] \(who)\"\(s.text)\"")
            }
        }
        if last < page.total {
            lines.append("")
            lines.append("next_cursor: \(ListArguments.cursor(offset: last)) (call list_recordings again with this cursor)")
        }
        return lines.joined(separator: "\n")
    }

    /// The overview on one line, at most `summaryLineLimit` characters ("…" when cut); nil with no ready summary or an
    /// empty overview.
    static func summaryLine(_ g: MCPGeneratedSummary?) -> String? {
        guard let overview = g.map({ TranscriptText.collapsed($0.overview) }), !overview.isEmpty else { return nil }
        return overview.count > summaryLineLimit ? String(overview.prefix(summaryLineLimit - 1)) + "…" : overview
    }

    /// "2026-11-18T14:31:00+11:00", "length 12:48", "on Mac", "space: Work", "tags: Clients, Work", "language: en"; missing ones
    /// left out (no tags, no field).
    static func recordedFields(_ r: MCPRecordingSummary, timeZone: TimeZone, tagLimit: Int) -> [String] {
        var fields = [MCPTime.iso(r.createdAt, timeZone: timeZone), "length \(MCPTime.length(r.duration))"]
        if let sender = r.sharedBy {
            fields.append("shared by \(shortName(sender))" + (r.summaryOnly ? " (summary only)" : ""))
        }
        if let device = r.device { fields.append("on \(device)") }
        if let space = r.space { fields.append("space: \(shortName(space))") }
        if let tags = tagsField(r.tags, limit: tagLimit) { fields.append(tags) }
        if let language = r.language { fields.append("language: \(language)") }
        return fields
    }

    /// "tags: Clients, Work", or "tags: A, B (+3 more)" past `limit`; nil with no tags.
    static func tagsField(_ names: [String], limit: Int) -> String? {
        guard !names.isEmpty else { return nil }
        var text = "tags: " + names.prefix(limit).map(shortName).joined(separator: ", ")
        if names.count > limit { text += " (+\(names.count - limit) more)" }
        return text
    }

    /// The reply when `tag` names no tag: not an error (the call was well formed), and it lists the tags there are so
    /// Claude can try again without another tool.
    static func unknownTag(_ tag: String, known: [String]) -> String {
        let lead = "No tag is called \(quoted(tag)), so no recordings match."
        guard !known.isEmpty else { return lead + " There are no tags yet." }
        var list = known.prefix(knownTagLimit).map(shortName).joined(separator: ", ")
        if known.count > knownTagLimit { list += " and \(known.count - knownTagLimit) more" }
        return lead + " The tags are: \(list)."
    }

    /// A tag name on one line, cut to `tagNameLimit` characters.
    static func shortName(_ name: String) -> String {
        let line = TranscriptText.oneLine(name)
        return line.count > tagNameLimit ? String(line.prefix(tagNameLimit)) + "…" : line
    }

    /// The tag as Claude gave it, in straight double quotes, on one line and cut like a tag name.
    static func quoted(_ tag: String) -> String { "\"\(shortName(tag))\"" }
}
