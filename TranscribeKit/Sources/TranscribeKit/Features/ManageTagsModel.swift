import Foundation
import TranscribeCore

/// Manage Tags (Liam, 2026-12-18: "should have all the tag settings in there, should have the UI not have a massive box
/// with unused real estate"). A list of tags and the chosen tag's detail: side by side in one Mac sheet sized to what
/// it holds, a list and pushed pages on the iPhone. Pure parts of the screen; the views are `ManageTagsView`.
public enum ManageTagsModel {
    /// The tag the detail shows: the chosen one while it is still listed, else the first listed, else none.
    public static func shown(_ chosen: UUID?, in ids: [UUID]) -> UUID? {
        if let chosen, ids.contains(chosen) { return chosen }
        return ids.first
    }

    /// The tag to show once `id` is gone (deleted or merged away): the next one listed, else the one before, else none.
    public static func afterRemoving(_ id: UUID, from ids: [UUID]) -> UUID? {
        guard let i = ids.firstIndex(of: id) else { return shown(nil, in: ids) }
        if ids.indices.contains(i + 1) { return ids[i + 1] }
        return i > 0 ? ids[i - 1] : nil
    }

    /// The tags another tag can merge into: every other tag, in the order given.
    public static func mergeTargets(for id: UUID, in options: [TagOption]) -> [TagOption] {
        options.filter { $0.id != id }
    }
}

/// The Mac sheet's size: a fixed width, and a height that follows the list (`rows`, the tags and the create row) between
/// a floor that fits the detail and the options and a ceiling past which the list scrolls. No empty box: with few tags
/// the sheet is short.
public enum ManageTagsMacSize {
    public static let width: Double = 640
    public static let listWidth: Double = 230
    public static let rowHeight: Double = 30
    /// The title bar (44), the search field (40) and the list's own padding (12).
    static let listChrome: Double = 96
    /// The options bar under both columns.
    static let optionsHeight: Double = 200
    public static let minHeight: Double = 480
    public static let maxHeight: Double = 700

    public static func height(rows: Int) -> Double {
        let natural = listChrome + Double(max(rows, 0)) * rowHeight + optionsHeight
        return min(max(natural, minHeight), maxHeight)
    }
}

public extension TagCopy {
    static let manageMacTitle = "Manage Tags"
    static let options = "Options"
    static let newTag = "New Tag"
    static let mergeInto = "Merge Into"
    static let share = "Share…"
    static let changeIcon = "Change Icon"
    static let chooseATag = "Choose a tag to see its details."
    static let suggestTagsNote = "When a recording’s first summary is made, the same model adds up to 2 of your tags that fit it."
    static let tagIconsNote = "How this device draws tags. Each tag keeps its emoji either way."

    // V13 (`tag-sections.md`): descriptions and sections.
    static let descriptionLabel = "Description"
    static let descriptionPlaceholder = "What goes under this tag? The AI reads this when it files recordings."
    static let writtenByYou = "Written by you"
    static let writeWithAI = "Write with AI"
    static let rewriteWithAI = "Rewrite with AI"
    static let writingWithAI = "Writing…"
    static let describeNoSummaries = "No recording with this tag has a summary yet."
    static let describeNoModel = "No model is ready on this device. Add one in Settings → Summaries."
    static let describeFailed = "Couldn’t write a description. Try again later."
    static let describeTagsSwitch = "Write tag descriptions with AI"
    static let describeTagsNote = "Keeps each tag’s description up to date from its recordings’ summaries, so tags and sections are picked better. Never changes one you wrote."
    static let findSectionsSwitch = "Find sections automatically"
    static let findSectionsNote = "Splits recordings of 10 minutes or more into sections with their own tags, when a model can read the whole transcript."

    /// "Written by AI · 18 Dec", the date in the user's format.
    static func writtenByAI(_ date: Date) -> String {
        "Written by AI · " + date.formatted(.dateTime.day().month(.abbreviated))
    }

    static func describeOutcome(_ outcome: TagDescribeOutcome) -> String? {
        switch outcome {
        case .written, .busy: nil
        case .noSummaries: describeNoSummaries
        case .noModel: describeNoModel
        case .failed: describeFailed
        }
    }

    /// What a tag is used on: "3 recordings · 1 voice", "1 recording", "Not used yet".
    static func usage(recordings: Int, voices: Int) -> String {
        var parts: [String] = []
        if recordings > 0 { parts.append(recordings == 1 ? "1 recording" : "\(recordings) recordings") }
        if voices > 0 { parts.append(voices == 1 ? "1 voice" : "\(voices) voices") }
        return parts.isEmpty ? "Not used yet" : parts.joined(separator: " · ")
    }
}
