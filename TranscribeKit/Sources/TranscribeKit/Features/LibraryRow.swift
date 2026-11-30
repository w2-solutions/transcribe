import Foundation
import TranscribeCore

/// One speaker of a recording, as a Library row sees it.
public struct RowSpeaker: Sendable, Equatable {
    public var name: String
    public var label: SpeakerLabelState
    public var cleanSeconds: Double
    public var ordinal: Int

    public init(name: String, label: SpeakerLabelState, cleanSeconds: Double, ordinal: Int) {
        self.name = name; self.label = label; self.cleanSeconds = cleanSeconds; self.ordinal = ordinal
    }

    /// The stored speaker, by its display name (a suggested speaker's is "Speaker N", never the suggestion).
    @MainActor public init(_ speaker: RecordingSpeaker) {
        self.init(name: speaker.displayName, label: speaker.label, cleanSeconds: speaker.cleanSeconds,
                  ordinal: speaker.ordinal)
    }

    /// Named by the user or recognised automatically: the row prints the name.
    public var isNamed: Bool { label == .named || label == .autoLabelled }
}

/// The text of a Library row (redesign §2.1.1, §5.3). Pure.
public enum LibraryRowText {
    /// "Liam", "Liam and Karan", "Liam and 1 other", "Liam, Karan and 3 others", "2 voices", or "" with no speakers.
    ///
    /// Named and auto-labelled people print by name, at most two, in ordinal order. Everyone else counts as "other":
    /// unnamed and suggested voices with enough clean speech to identify (`MatchPolicy.minIdentifySeconds`), and named
    /// people past the first two. A suggestion is never printed in a list.
    public static func speakers(_ speakers: [RowSpeaker]) -> String {
        let sorted = speakers.sorted { $0.ordinal < $1.ordinal }
        let named = sorted.filter(\.isNamed).map(\.name)
        let unnamed = sorted.filter { !$0.isNamed && $0.cleanSeconds >= MatchPolicy.default.minIdentifySeconds }.count
        let shown = Array(named.prefix(2))
        let others = unnamed + Swift.max(0, named.count - shown.count)
        switch shown.count {
        case 0:
            return others == 0 ? "" : others == 1 ? "1 voice" : "\(others) voices"
        case 1:
            return others == 0 ? shown[0] : "\(shown[0]) and \(otherCount(others))"
        default:
            return others == 0 ? "\(shown[0]) and \(shown[1])" : "\(shown[0]), \(shown[1]) and \(otherCount(others))"
        }
    }

    /// `speakers(_:)` for a stored recording's speakers.
    @MainActor public static func speakers(of recording: Recording) -> String {
        speakers(recording.speakers.map(RowSpeaker.init))
    }

    /// The tag chips a row shows: the first `max` names (in display order) and how many more there are.
    public static func tags(_ names: [String], max: Int = 2) -> (shown: [String], more: Int) {
        let shown = Array(names.prefix(Swift.max(0, max)))
        return (shown, names.count - shown.count)
    }

    /// "Weekly sync, 12 minutes 48 seconds, Liam and 1 other, tagged Ideas, Work and 1 more. Favourite. New."
    /// Parts that are empty are left out; `tags` are every tag name, in display order (the first two are read out).
    public static func accessibilitySummary(title: String, spokenDuration: String, speakers: String,
                                            tags: [String], isFavourite: Bool, isNew: Bool) -> String {
        var parts = [title, spokenDuration, speakers].filter { !$0.isEmpty }
        let chips = self.tags(tags)
        if !chips.shown.isEmpty {
            parts.append("tagged " + chips.shown.joined(separator: ", ") + (chips.more > 0 ? " and \(chips.more) more" : ""))
        }
        var text = parts.joined(separator: ", ")
        if !text.isEmpty { text += "." }
        if isFavourite { text += (text.isEmpty ? "" : " ") + "Favourite." }
        if isNew { text += (text.isEmpty ? "" : " ") + "New." }
        return text
    }

    /// A tag chip's VoiceOver label on a row.
    public static func tagFilterLabel(_ name: String) -> String { "Filter by tag \(name)" }

    private static func otherCount(_ n: Int) -> String { n == 1 ? "1 other" : "\(n) others" }
}

/// A Library row's status (redesign §5.3, §7.5): the trailing text while it records, processes, waits or failed, and
/// the accessibility value UI tests wait on ("processing finished" is `new` or `ready`).
public enum LibraryRowStatus: Equatable, Sendable {
    case recording
    /// "Transcribing… 1/3", "Separating speakers… 2/3"; `fraction` is the overall progress (0...1).
    case processing(text: String, fraction: Double)
    /// "Waiting for setup" or "Setup couldn't finish".
    case waiting(text: String)
    case failed
    /// Finished; `isNew` while its result has not been seen (the accent dot).
    case ready(isNew: Bool)

    public static let recordingText = "Recording"
    public static let failedText = "Couldn't process"

    /// "recording" | "processing" | "waiting" | "failed" | "new" | "ready".
    public var accessibilityValue: String {
        switch self {
        case .recording: "recording"
        case .processing: "processing"
        case .waiting: "waiting"
        case .failed: "failed"
        case .ready(let isNew): isNew ? "new" : "ready"
        }
    }

    /// The visible status text; nil for a finished recording (its row shows no status).
    public var text: String? {
        switch self {
        case .recording: Self.recordingText
        case .processing(let text, _): text
        case .waiting(let text): text
        case .failed: Self.failedText
        case .ready: nil
        }
    }

    /// - Parameter setupFailed: `ModelManager.hasFailed`.
    public static func make(stage: RecordingStage, queueReason: QueueReason?, hasUnseenResult: Bool,
                            snapshot: ProcessingSnapshot?, setupFailed: Bool) -> LibraryRowStatus {
        if stage == .capturing { return .recording }
        if stage == .failed { return .failed }
        guard stage.isProcessing else { return .ready(isNew: hasUnseenResult) }
        let state = ProcessingViewState(stage: stage, queueReason: queueReason, snapshot: snapshot,
                                        setupFailed: setupFailed)
        if state.isWaitingForModels {
            return .waiting(text: setupFailed ? ProcessingViewState.modelsFailedHeading : ProcessingViewState.modelsShort)
        }
        // Setup failed and nothing of this recording is running: it cannot start until setup is tried again.
        if setupFailed, case .waiting = state.mode { return .waiting(text: ProcessingViewState.modelsFailedHeading) }
        return .processing(text: state.cardText, fraction: state.overall)
    }
}
