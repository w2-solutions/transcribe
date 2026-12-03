import Foundation
import FoundationModels
import TranscribeCore

/// The structured summary Apple's model writes from the notes (guided generation, `summaries-engine.md`
/// "Summarising"). The summariser tidies it afterwards (titles cleaned, "None" items dropped, owners checked against
/// the speakers), so the guides only steer; the stored limits are `RecordingSummary`'s.
@Generable(description: "A summary of a recorded conversation, written from notes on it.")
struct SummaryDraft {
    @Guide(description: "A short title for the conversation, at most 6 words, with no quotes.")
    var title: String

    @Guide(description: "Two to four sentences on what the conversation was about and how it went.")
    var overview: String

    @Guide(description: "The main points discussed, each one short sentence. Empty if there were none.")
    var keyPoints: [String]

    @Guide(description: "What was decided, each one short sentence. Empty if nothing was decided.")
    var decisions: [String]

    @Guide(description: "Things someone agreed to do. Empty if there were none.")
    var actionItems: [ActionItem]

    @Generable(description: "One thing someone agreed to do.")
    struct ActionItem {
        @Guide(description: "The speaker's name exactly as the notes write it, or nil when no one was named.")
        var owner: String?

        @Guide(description: "What is to be done, one short sentence.")
        var text: String
    }

    /// TranscribeCore's value.
    var value: SummaryDraftValue {
        SummaryDraftValue(title: title, overview: overview, keyPoints: keyPoints, decisions: decisions,
                          actionItems: actionItems.map { RecordingSummary.ActionItem(text: $0.text, owner: $0.owner) })
    }
}

extension SummaryDraft.PartiallyGenerated {
    /// The text written so far, one field or item per line, for the repetition guard.
    var guardText: String {
        var lines: [String] = []
        if let overview { lines.append(overview) }
        lines += keyPoints ?? []
        lines += decisions ?? []
        lines += (actionItems ?? []).compactMap { $0.text }
        return lines.joined(separator: "\n")
    }
}
