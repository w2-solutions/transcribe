import Foundation
import TranscribeCore

/// Redo Summary, Tags and Space, and the AI pass's steps (`AIPass`, `redo-pass.md`).
extension SummaryJobs {
    /// Whether ⋯ offers Redo for this recording now: the same rule as Summarise Again (a ready model here, the
    /// recording summarisable here), and no pass already running on it.
    public func offersRedo(_ recording: Recording) -> Bool {
        guard passes[recording.id] == nil, let status = viewStatus(of: recording) else { return false }
        return SummarySectionModel.offersSummariseAgain(status: status,
                                                        available: ranking.firstReadyOwn() != nil)
    }

    /// Makes the recording's summary again (with `row` when the user chose a model, as Summarise again with does),
    /// then picks its tags and space again and finds its sections, whatever the switches say. The model's picks
    /// replace the tags and space; the result shows on the Summary card with Undo (`redoResults`).
    public func redoAll(_ id: UUID, with row: RowRef? = nil) {
        redoResults[id] = nil
        redoUndo[id] = RedoUndo(recordingID: id)
        redoSet[id] = (nil, nil)
        // The summary step waits ("Waiting to redo the summary…") until its job starts (`execute` marks it running).
        passes[id] = AIPass(byHand: true)
        // The stamp `summariseNow` is about to give this request, recorded first so a job the line starts at once is
        // already known as the Redo's.
        redoAsked[id] = nextAskedStamp + 1
        summariseNow(id, with: row)
        revision += 1
    }

    /// Puts back the tags and space a finished Redo replaced, and drops its result. Returns whether anything changed.
    @discardableResult
    public func undoRedo(_ id: UUID) -> Bool {
        guard let result = redoResults[id] else { return false }
        redoResults[id] = nil
        revision += 1
        do {
            return try store.undoRedo(result.undo)
        } catch {
            log.error("redo \(id, privacy: .public): undo failed")
            return false
        }
    }

    /// The user closed a finished Redo's line.
    public func dismissRedoResult(_ id: UUID) {
        guard redoResults[id] != nil else { return }
        redoResults[id] = nil
        revision += 1
    }

    // MARK: Inside the jobs

    /// The job is a Redo's summary job (a request by hand with the stamp the Redo recorded).
    func isRedo(_ job: Job) -> Bool {
        job.shared == nil && job.how == .asked && job.stamp != nil && redoAsked[job.id] == job.stamp
    }

    /// Sets one step of the recording's pass (nothing when there is no pass).
    func mark(_ id: UUID, _ step: AIPass.Step, _ state: AIPass.State) {
        guard var pass = passes[id] else { return }
        pass.set(step, state)
        passes[id] = pass
        revision += 1
    }

    /// Notes what a Redo's step wrote, for its result line and Undo.
    func noteRedoTags(_ id: UUID, before: Set<UUID>, after: Set<UUID>, titles: [String]) {
        var undo = redoUndo[id] ?? RedoUndo(recordingID: id)
        if undo.tagsBefore == nil { undo.tagsBefore = before }
        undo.tagsAfter = after
        redoUndo[id] = undo
        redoSet[id, default: (nil, nil)].tags = titles
    }

    func noteRedoSpace(_ id: UUID, before: (space: UUID?, byHand: Bool), after: UUID, name: String) {
        var undo = redoUndo[id] ?? RedoUndo(recordingID: id)
        if undo.spaceBefore == nil { undo.spaceBefore = (before.space, before.byHand) }
        undo.spaceAfter = after
        redoUndo[id] = undo
        redoSet[id, default: (nil, nil)].space = name
    }

    /// Ends a recording's pass: a Redo leaves its result (Undo included) on the card; an automatic pass just goes.
    /// `summaryMade` is false when a Redo's summary was not written (it failed, declined, lost to iCloud, or its model
    /// was not ready).
    func endPass(_ id: UUID, summaryMade: Bool) {
        let pass = passes[id]
        passes[id] = nil
        redoAsked[id] = nil
        let undo = redoUndo.removeValue(forKey: id) ?? RedoUndo(recordingID: id)
        let set = redoSet.removeValue(forKey: id)
        if pass?.byHand == true {
            redoResults[id] = RedoResult(tagTitles: set?.tags, spaceName: set?.space, summaryMade: summaryMade,
                                         undo: undo)
            log.notice("redo \(id, privacy: .public): ended (summary \(summaryMade ? "made" : "not made", privacy: .public), tags \(set?.tags == nil ? "kept" : "replaced", privacy: .public), space \(set?.space == nil ? "kept" : "moved", privacy: .public))")
        }
        revision += 1
    }

    /// A Redo's request left the line without a job writing its summary (its model was not ready, the recording
    /// changed, or the job ended without a ready summary): the pass ends with the summary not made.
    func redoRequestEnded(_ id: UUID) {
        guard passes[id]?.byHand == true, redoAsked[id] != nil else { return }
        endPass(id, summaryMade: false)
    }
}
