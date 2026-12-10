import Foundation

/// A summary's content as a model made it, before the summariser adds the status, method and provenance: what
/// `TextGenerating.generateDraft` returns (guided generation) and what `SummaryTextParser` reads from the labelled
/// plain text. Holds model output: never log it.
public struct SummaryDraftValue: Sendable, Equatable {
    public var title: String?
    public var overview: String
    public var keyPoints: [String]
    /// The details under each key point, by index (`RecordingSummary.keyPointDetails`); may be shorter than
    /// `keyPoints`, and empty when the points are flat.
    public var keyPointDetails: [[String]]
    public var decisions: [String]
    public var actionItems: [RecordingSummary.ActionItem]

    public init(title: String? = nil, overview: String = "", keyPoints: [String] = [],
                keyPointDetails: [[String]] = [], decisions: [String] = [],
                actionItems: [RecordingSummary.ActionItem] = []) {
        self.title = title; self.overview = overview; self.keyPoints = keyPoints
        self.keyPointDetails = keyPointDetails; self.decisions = decisions
        self.actionItems = actionItems
    }

    /// The details under key point `i` (none when out of range).
    public func details(ofPoint i: Int) -> [String] {
        keyPointDetails.indices.contains(i) ? keyPointDetails[i] : []
    }

    /// No overview and no item in any list (a title alone is not a summary).
    public var isEmpty: Bool {
        overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && keyPoints.isEmpty && decisions.isEmpty && actionItems.isEmpty
    }
}
