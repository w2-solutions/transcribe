import Foundation
import TranscribeCore

// The AI pass over a recording (`redo-pass.md`, Liam 2026-12-18: "allow the ability to re-run the full summary and auto
// classify tags and spaces. and be easy to see that it is processing"). Like a production line with a board above it:
// the summary, then tags, then a space, then the tags' descriptions, then sections, each lit while it runs and ticked
// or marked when it ends. The board shows on the transcript's Summary card and, as one line, on the recording's row.
//
// A pass runs by itself after a recording's first ready summary (only the steps their switches allow), and by hand from
// the transcript's ⋯ Redo Summary, Tags and Space, which runs every step whatever the switches say and lets the
// model's picks replace the recording's tags and space, with Undo (Liam chose "Replace, with Undo", 2026-12-18).

/// The steps of a pass and where each is. Pure.
public struct AIPass: Equatable, Sendable {
    public enum Step: String, CaseIterable, Sendable {
        case summary, tags, space, descriptions, sections
    }

    public enum State: Equatable, Sendable {
        /// Not reached yet.
        case waiting
        case running
        /// Ran; `changed` is false when the model's answer left things as they were ("No change").
        case done(changed: Bool)
        /// Not run: its switch is off, there is nothing to pick from, the recording is too short, or no model fits.
        case skipped
        /// The model failed, refused or was cancelled: nothing written.
        case failed
    }

    /// Started by hand (Redo): every step runs, and the steps the user never sees by themselves are shown too.
    public var byHand: Bool
    public private(set) var states: [Step: State]

    public init(byHand: Bool) {
        self.byHand = byHand
        var states: [Step: State] = [:]
        for step in Step.allCases { states[step] = .waiting }
        // By itself, a pass starts once the summary is written.
        if !byHand { states[.summary] = .done(changed: true) }
        self.states = states
    }

    public subscript(step: Step) -> State { states[step] ?? .waiting }

    public mutating func set(_ step: Step, _ state: State) { states[step] = state }

    /// The step running now (the first that is), if any.
    public var current: Step? { Step.allCases.first { self[$0] == .running } }

    /// Every step has ended.
    public var isFinished: Bool {
        Step.allCases.allSatisfy { step in
            switch self[step] {
            case .waiting, .running: false
            case .done, .skipped, .failed: true
            }
        }
    }

    /// The steps the card lists: every step of a pass by hand; by itself, only those that ran or are to run (a pass
    /// with every switch off shows nothing).
    public var shownSteps: [Step] {
        Step.allCases.filter { step in
            if byHand { return true }
            if step == .summary { return false }
            return self[step] != .skipped
        }
    }

    /// Whether there is anything to show: a pass by hand always; by itself, while a step that is not skipped remains.
    public var isShown: Bool { !shownSteps.isEmpty && !isFinished }
}

/// What Undo of a Redo puts back: the recording's tags and space as they were just before the pass first wrote either,
/// and what the pass wrote, so Undo changes only what is still as the pass left it.
public struct RedoUndo: Equatable, Sendable {
    public var recordingID: UUID
    /// The tags (spaces in the tag list left out) before the pass, and after it; nil when the pass did not change them.
    public var tagsBefore: Set<UUID>?
    public var tagsAfter: Set<UUID>?
    /// The space and whether it was set by hand, before the pass; and the space the pass set. nil: not changed.
    public var spaceBefore: (id: UUID?, byHand: Bool)?
    public var spaceAfter: UUID?

    public init(recordingID: UUID) { self.recordingID = recordingID }

    public var isEmpty: Bool { tagsBefore == nil && spaceBefore == nil }

    public static func == (a: RedoUndo, b: RedoUndo) -> Bool {
        a.recordingID == b.recordingID && a.tagsBefore == b.tagsBefore && a.tagsAfter == b.tagsAfter
            && a.spaceBefore?.id == b.spaceBefore?.id && a.spaceBefore?.byHand == b.spaceBefore?.byHand
            && a.spaceAfter == b.spaceAfter
    }
}

/// What a finished Redo says on the Summary card, with Undo while it changed tags or a space.
public struct RedoResult: Equatable, Sendable {
    /// The tags' titles the pass set, in the model's order; nil when the tags were not changed.
    public var tagTitles: [String]?
    /// The space's name the pass moved the recording to; nil when the space was not changed.
    public var spaceName: String?
    /// The summary was made again (false: it failed or the model declined, and the old one stays).
    public var summaryMade: Bool
    public var undo: RedoUndo

    public init(tagTitles: [String]? = nil, spaceName: String? = nil, summaryMade: Bool, undo: RedoUndo) {
        self.tagTitles = tagTitles; self.spaceName = spaceName; self.summaryMade = summaryMade; self.undo = undo
    }

    public var canUndo: Bool { !undo.isEmpty }
}

/// The words of the pass (both apps).
public enum AIPassCopy {
    /// The ⋯ item, and its submenu with two or more ready models.
    public static let redo = "Redo Summary, Tags and Space"
    public static let redoPhone = "Redo summary, tags and space"
    public static let redoWith = "Redo With"
    public static let redoWithPhone = "Redo with"
    public static let redoHint = "Makes the summary again, then picks the tags, space and sections again. You can undo the tags and space."

    public static func title(_ step: AIPass.Step) -> String {
        switch step {
        case .summary: "Summary"
        case .tags: "Tags"
        case .space: "Space"
        case .descriptions: "Tag descriptions"
        case .sections: "Sections"
        }
    }

    /// The running step in the card's header and on the row ("Picking tags…").
    public static func running(_ step: AIPass.Step) -> String {
        switch step {
        case .summary: "Making the summary…"
        case .tags: "Picking tags…"
        case .space: "Picking a space…"
        case .descriptions: "Updating tag descriptions…"
        case .sections: "Finding sections…"
        }
    }

    /// The row's line while a pass by hand waits for its summary job to start.
    public static let queued = "Waiting to redo the summary…"

    public static func state(_ state: AIPass.State) -> String {
        switch state {
        case .waiting: "Waiting"
        case .running: "Working"
        case .done(let changed): changed ? "Done" : "No change"
        case .skipped: "Skipped"
        case .failed: "Didn't work"
        }
    }

    /// The finished Redo's line: "Tagged Work, Ideas · Moved to Clients", "Summary made again · Tags and space
    /// unchanged", "Couldn't make the summary again".
    public static func result(_ r: RedoResult) -> String {
        var parts: [String] = []
        if let tags = r.tagTitles { parts.append(tags.isEmpty ? "Tags removed" : "Tagged " + tags.joined(separator: ", ")) }
        if let space = r.spaceName { parts.append("Moved to " + space) }
        if parts.isEmpty {
            parts.append(r.summaryMade ? "Summary made again" : "Couldn't make the summary again")
            parts.append("Tags and space unchanged")
        } else if !r.summaryMade {
            parts.insert("Summary unchanged", at: 0)
        }
        return parts.joined(separator: " · ")
    }

    public static let undo = "Undo"
    public static let dismiss = "Done"
    public static let undone = "Tags and space put back"
}
