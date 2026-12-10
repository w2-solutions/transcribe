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

    @Guide(description: "The main topics discussed, one per topic, each a short headline with its details. Empty if there were none.")
    var keyPoints: [KeyPoint]

    @Guide(description: "What was decided, each one short sentence. Empty if nothing was decided.")
    var decisions: [String]

    @Guide(description: "Things someone agreed to do, grouped by topic. Empty if there were none.")
    var actionItems: [ActionTopic]

    @Generable(description: "The tasks about one topic.")
    struct ActionTopic {
        @Guide(description: "The topic as a short headline of a few words.")
        var topic: String

        @Guide(description: "The tasks about this topic.")
        var items: [ActionItem]
    }

    @Generable(description: "One topic of the conversation.")
    struct KeyPoint {
        @Guide(description: "The topic as a short headline of a few words.")
        var headline: String

        @Guide(description: "The facts about this topic, each one short sentence.")
        var details: [String]
    }

    @Generable(description: "One thing someone agreed to do.")
    struct ActionItem {
        @Guide(description: "The speaker's name exactly as the notes write it, or nil when no one was named.")
        var owner: String?

        @Guide(description: "What is to be done, one short sentence.")
        var text: String
    }

    /// TranscribeCore's value.
    var value: SummaryDraftValue {
        SummaryDraftValue(title: title, overview: overview, keyPoints: keyPoints.map(\.headline),
                          keyPointDetails: keyPoints.map(\.details), decisions: decisions,
                          actionItems: stored.items, actionGroups: stored.groups ?? [])
    }

    private var stored: (items: [RecordingSummary.ActionItem], groups: [RecordingSummary.ActionGroup]?) {
        RecordingSummary.actionStorage(actionItems.map { topic in
            RecordingSummary.ActionItemGroup(
                title: topic.topic,
                items: topic.items.map { RecordingSummary.ActionItem(text: $0.text, owner: $0.owner) })
        })
    }
}

extension SummaryDraft {
    /// Whether `guard` trips on any one section (`summaries-engine.md` "As built (M09, `TranscribeAppleModel`)"):
    /// the overview on its own, and the key points, the decisions and the action items' texts each as their own list,
    /// one item per line. A loop repeats within one section; one sentence written once in each of three sections
    /// (the overview, a key point and a decision) is not a loop, so the sections are never read as one text.
    static func loops(overview: String?, keyPoints: [String]?, decisions: [String]?, actionTexts: [String]?,
                      guard repetitionGuard: RepetitionGuard = .standard) -> Bool {
        let sections = [overview ?? ""] + [keyPoints, decisions, actionTexts].map { ($0 ?? []).joined(separator: "\n") }
        return sections.contains { repetitionGuard.check($0) != nil }
    }
}

extension SummaryDraft.PartiallyGenerated {
    /// Whether the draft written so far loops within one of its sections (`SummaryDraft.loops`).
    func loops(guard repetitionGuard: RepetitionGuard = .standard) -> Bool {
        SummaryDraft.loops(overview: overview,
                           keyPoints: keyPoints.map { $0.flatMap { [$0.headline ?? ""] + ($0.details ?? []) } },
                           decisions: decisions,
                           actionTexts: (actionItems ?? []).flatMap { [$0.topic ?? ""] + ($0.items ?? []).compactMap(\.text) },
                           guard: repetitionGuard)
    }
}
