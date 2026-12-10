import Foundation

/// Reads the labelled plain-text summary (`summaries-engine.md` "Summarising"), the fallback when guided generation
/// fails or is missing:
///
///     TITLE: Supplier quote and drawings
///     OVERVIEW: Karan and Liam went over the supplier quote …
///     POINTS:
///     - Supplier quote
///       - The quote comes on Friday
///     DECISIONS:
///     1. Go with the second supplier
///     ACTIONS:
///     • Karan: send the quote
///
/// Labels in any case, with Markdown around them (`**Title:**`, `## Key points`), the text on the label's line or
/// after it; synonyms "summary" (overview), "key points", "main points", "action items", "next steps". Bullets `-`,
/// `•`, `*`, `–`, `1.`, `1)`; a line without a bullet continues the item above, and a list with no bullets at all
/// has one item per line. Key points can be grouped (2026-12-11): a bullet indented further than the list's own
/// bullets is a detail of the point above it, and so is a bullet under a heading-like line ("**Budget**",
/// "Budget:"), which becomes the point. Bold markers ("**") and a headline's closing colon are dropped. "None", "N/A" and "No decisions were made" are dropped. An action "Karan: send the quote"
/// gets owner Karan only when the prefix is one of the speaker names (case and accents ignored), written as the
/// speaker list writes it. A prefix that only stands in for an owner ("Name: …", "None: …", "Nobody: …"; a model
/// copying the form's placeholder, or saying nobody owns the task) is dropped and the task has no owner.
///
/// Returns nil when no label is found, or when there is no overview and no item (a title alone is not a summary).
public enum SummaryTextParser {
    enum Section: Hashable { case title, overview, points, decisions, actions }

    private static let labels: [String: Section] = [
        "title": .title,
        "overview": .overview, "summary": .overview,
        "points": .points, "key points": .points, "main points": .points, "keypoints": .points,
        "decisions": .decisions, "key decisions": .decisions,
        "actions": .actions, "action items": .actions, "next steps": .actions,
    ]
    private static let markers: Set<Character> = ["*", "_", "#"]
    private static let bullets: Set<Character> = ["-", "•", "*", "–", "—", "·", "◦", "▪"]

    public static func parse(_ text: String, speakerNames: [String]) -> SummaryDraftValue? {
        var current: Section?
        var found = false
        var lines: [Section: [String]] = [:]
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let (section, rest) = label(line) {
                current = section
                found = true
                if !rest.isEmpty { lines[section, default: []].append(rest) }
                continue
            }
            guard let current, !line.isEmpty else { continue }
            // The leading whitespace is kept (trailing dropped): the points read it to nest details.
            var kept = Substring(raw)
            while let last = kept.last, last.isWhitespace { kept.removeLast() }
            lines[current, default: []].append(String(kept))
        }
        guard found else { return nil }

        let title = (lines[.title] ?? []).lazy.compactMap(TitleCleaner.clean).first
        let overview = (lines[.overview] ?? [])
            .map { bulletContent(Substring($0)).map(String.init) ?? $0 }
            .joined(separator: " ")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let actions = actionGroups(lines[.actions] ?? [], speakerNames: speakerNames)
        let storedActions = RecordingSummary.actionStorage(actions)
        let groups = pointGroups(lines[.points] ?? [])
        let draft = SummaryDraftValue(title: title, overview: overview, keyPoints: groups.map(\.point),
                                      keyPointDetails: groups.contains { !$0.details.isEmpty } ? groups.map(\.details) : [],
                                      decisions: items(lines[.decisions] ?? []), actionItems: storedActions.items,
                                      actionGroups: storedActions.groups ?? [])
        return draft.isEmpty ? nil : draft
    }

    /// The action items, grouped as the key points are (`pointGroups`): a line with tasks under it is their topic,
    /// and a line with none is a task of its own, shown flat. With no task under any line, every line is a task, as
    /// before grouping.
    static func actionGroups(_ lines: [String], speakerNames: [String]) -> [RecordingSummary.ActionItemGroup] {
        let groups = pointGroups(lines)
        guard groups.contains(where: { !$0.details.isEmpty }) else {
            let flat = items(lines).map { actionItem($0, speakerNames: speakerNames) }
            return flat.isEmpty ? [] : [.init(title: nil, items: flat)]
        }
        var out: [RecordingSummary.ActionItemGroup] = []
        for g in groups {
            if g.details.isEmpty {
                let task = actionItem(g.point, speakerNames: speakerNames)
                if let last = out.indices.last, out[last].title == nil {
                    out[last].items.append(task)
                } else {
                    out.append(.init(title: nil, items: [task]))
                }
            } else {
                out.append(.init(title: g.point, items: g.details.map { actionItem($0, speakerNames: speakerNames) }))
            }
        }
        return out
    }

    /// An action line: "Karan: send the quote" gets owner Karan when the prefix is a speaker name. A prefix that is
    /// an owner placeholder ("Name: add captions", "None: book the room") gives the rest as the text with no owner;
    /// a speaker really called "None" still wins, since speaker names are checked first. Anything else, and a prefix
    /// with nothing after its colon, keeps the whole line as the text with no owner.
    static func actionItem(_ item: String, speakerNames: [String]) -> RecordingSummary.ActionItem {
        guard let colon = item.firstIndex(of: ":") else { return .init(text: item) }
        let rest = stripMarkers(item[item.index(after: colon)...])
        guard !rest.isEmpty else { return .init(text: item) }
        let prefix = String(item[..<colon])
        if let name = speakerName(prefix, in: speakerNames) { return .init(text: rest, owner: name) }
        if isOwnerPlaceholder(prefix) { return .init(text: rest) }
        return .init(text: item)
    }

    /// Words a model writes in the owner's place when it copies the form's placeholder or nobody owns the task,
    /// folded as `speakerName` folds them.
    private static let ownerPlaceholders: Set<String> = ["name", "none", "nobody", "no one", "unassigned", "n/a",
                                                         "someone", "anyone", "unknown", "tbd"]

    /// Whether `text` (case, accents, Markdown and spacing ignored) is an owner placeholder rather than a name.
    static func isOwnerPlaceholder(_ text: String) -> Bool {
        ownerPlaceholders.contains(fold(stripMarkers(Substring(text))))
    }

    /// The speaker name `text` names (case, accents, Markdown and spacing ignored), written as the list writes it.
    static func speakerName(_ text: String, in speakerNames: [String]) -> String? {
        let key = fold(stripMarkers(Substring(text)))
        guard !key.isEmpty else { return nil }
        return speakerNames.first { fold($0) == key }
    }

    /// The text after a list bullet ("- x", "• x", "1. x", "2) x"), or nil when the line has no bullet. A bullet
    /// needs whitespace after it, so "-5 degrees" and "**Bold**" are not bullets.
    static func bulletContent(_ s: Substring) -> Substring? {
        let t = s.drop(while: { $0.isWhitespace })
        guard let first = t.first else { return nil }
        if bullets.contains(first) {
            let rest = t.dropFirst()
            guard let next = rest.first, next.isWhitespace else { return nil }
            return rest.drop(while: { $0.isWhitespace })
        }
        let digits = t.prefix(while: { $0.isASCII && $0.isNumber })
        guard (1...3).contains(digits.count) else { return nil }
        let rest = t.dropFirst(digits.count)
        guard let mark = rest.first, mark == "." || mark == ")" else { return nil }
        let after = rest.dropFirst()
        guard let next = after.first, next.isWhitespace else { return nil }
        return after.drop(while: { $0.isWhitespace })
    }

    /// The section a line starts, and the text after its label. A bulleted line is never a label.
    private static func label(_ line: String) -> (Section, String)? {
        guard !line.isEmpty, bulletContent(Substring(line)) == nil else { return nil }
        if let colon = line.firstIndex(of: ":") {
            let head = labelKey(line[..<colon])
            guard let section = labels[head] else { return nil }
            return (section, stripMarkers(line[line.index(after: colon)...]))
        }
        // A heading with no colon: "## Key points", "**DECISIONS**".
        guard let section = labels[labelKey(Substring(line))] else { return nil }
        return (section, "")
    }

    private static func labelKey(_ s: Substring) -> String {
        stripMarkers(s).lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The key points with their details. A bullet indented further than the least-indented bullet is a detail of
    /// the point above; a line without a bullet that reads as a heading ("**Budget**", "Budget:") starts a point whose
    /// bullets at the list's own indent are its details, until the next heading. Any other line without a bullet
    /// continues the item above. A point that is "None" goes with its details; a "None" detail is dropped.
    static func pointGroups(_ lines: [String]) -> [RecordingSummary.KeyPointGroup] {
        let bulletIndents = lines.filter { bulletContent(Substring($0)) != nil }.map(indent)
        guard let base = bulletIndents.min() else {
            return items(lines).map { .init(point: pointText($0)) }
        }
        var groups: [RecordingSummary.KeyPointGroup] = []
        var underHeading = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let content = bulletContent(Substring(line)).map({ pointText(String($0)) }) {
                if (indent(line) > base || underHeading), let last = groups.indices.last {
                    groups[last].details.append(content)
                } else {
                    groups.append(.init(point: content))
                }
            } else if isHeading(trimmed) {
                groups.append(.init(point: pointText(trimmed)))
                underHeading = true
            } else if let last = groups.indices.last {
                let text = pointText(trimmed)
                if let d = groups[last].details.indices.last {
                    groups[last].details[d] += " " + text
                } else {
                    groups[last].point += " " + text
                }
            } else {
                groups.append(.init(point: pointText(trimmed)))
            }
        }
        return groups.compactMap { g in
            let point = g.point.trimmingCharacters(in: .whitespaces)
            guard !point.isEmpty, !isNone(point) else { return nil }
            let details = g.details.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !isNone($0) }
            return .init(point: point, details: details)
        }
    }

    /// Columns of leading whitespace (a tab counts 4).
    private static func indent(_ line: String) -> Int {
        line.prefix(while: { $0 == " " || $0 == "\t" }).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    /// A line without a bullet that reads as a group's heading: wholly bold ("**Budget**") or ending with a colon.
    private static func isHeading(_ line: String) -> Bool {
        let bold = line.hasPrefix("**") && line.hasSuffix("**") && line.count > 4
        return bold || (line.hasSuffix(":") && line.count > 1)
    }

    /// A point or detail as shown: bold markers dropped, a closing colon dropped, trimmed.
    private static func pointText(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        while t.hasSuffix(":") { t.removeLast(); t = t.trimmingCharacters(in: .whitespaces) }
        return t
    }

    private static func items(_ lines: [String]) -> [String] {
        let lines = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        let anyBullet = lines.contains { bulletContent(Substring($0)) != nil }
        var items: [String] = []
        for line in lines {
            if let content = bulletContent(Substring(line)) {
                items.append(String(content))
            } else if anyBullet, let last = items.indices.last {
                items[last] += " " + line
            } else {
                items.append(line)
            }
        }
        return items.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !isNone($0) }
    }

    private static let noneWords: Set<String> = [
        "none", "n/a", "na", "nil", "nothing", "no", "none noted", "none mentioned", "none recorded",
        "none identified", "not applicable",
    ]

    /// Words that may stand between "no" and the list's noun ("No key points", "No further action items").
    private static let noneQualifiers: Set<String> = [
        "key", "main", "major", "further", "specific", "clear", "formal", "firm", "other", "new", "concrete",
    ]
    /// The nouns of an empty list, as whole words.
    private static let noneNouns: Set<String> = ["decision", "decisions", "action", "actions", "point", "points",
                                                 "item", "items", "step", "steps"]
    /// The only words that may follow the noun in an empty-list line ("were made in this meeting").
    private static let noneFiller: Set<String> = [
        "was", "were", "have", "has", "had", "been", "made", "agreed", "reached", "noted", "recorded", "identified",
        "mentioned", "discussed", "taken", "assigned", "raised", "given", "set", "specified", "upon", "on", "in",
        "at", "during", "this", "the", "conversation", "meeting", "call", "discussion", "yet", "so", "far",
    ]

    /// "None.", "N/A", "No decisions were made", "No action items.", "No next steps": "no", qualifiers, the list's
    /// noun as whole words, and nothing after it but filler. "No appointments before 9 am" and "No change to the
    /// action plan" are real items and stay.
    static func isNone(_ item: String) -> Bool {
        let t = stripMarkers(Substring(item)).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!;:-–— ").union(.whitespaces))
        if noneWords.contains(t) || t.isEmpty { return true }
        let words = t.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard words.first == "no" else { return false }
        var rest = words.dropFirst().drop(while: { noneQualifiers.contains($0) })
        if rest.first == "next", rest.dropFirst().first.map({ $0 == "step" || $0 == "steps" }) == true {
            rest = rest.dropFirst()
        }
        let nouns = rest.prefix(while: { noneNouns.contains($0) })
        guard !nouns.isEmpty, nouns.count <= 2 else { return false }
        return rest.dropFirst(nouns.count).allSatisfy { noneFiller.contains($0) }
    }

    private static func stripMarkers(_ s: Substring) -> String {
        var t = s
        while let first = t.first, markers.contains(first) || first.isWhitespace { t.removeFirst() }
        while let last = t.last, markers.contains(last) || last.isWhitespace { t.removeLast() }
        return String(t)
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
