import Foundation
import NaturalLanguage
import os
import TranscribeCore

/// The job loop (`summaries-engine.md` "Decisions: the jobs", `model-providers.md` §4): job choice, the gates, the run
/// down a job's plan, the write and the wake.
extension SummaryJobs {
    struct Job: Equatable {
        let id: UUID
        let kind: SummaryPlanner.Kind
        let how: RecordingSummary.How
        /// The stored summary bytes when the job was chosen: the compare-and-set's `expected`. Read at the decision,
        /// not when the job's task first runs, so a summary arriving in between is never overwritten.
        let expected: Data?
        /// The recipient's own summary of a shared copy (`makeOwnSummary`): `id` is then its `ReceivedSummary` id.
        var shared: SharedSummarySource? = nil
        /// The rows to try, in order, fixed when the job was chosen (D16): each is tried at most once, and a reorder
        /// meanwhile is ignored. Empty for a shared copy (always the on-device provider).
        var plan: [RowRef] = []
        /// Another device has a row available for this recording: the job is reported (D30).
        var reported = false
        /// "Summarise again with": the row the user chose (the plan is that one row), nil otherwise.
        var pin: RowRef? = nil
        /// The request's stamp (`SummaryJobs.askedStamp`) when it was chosen; nil for automatic and shared jobs.
        var stamp: Int? = nil
    }

    /// Why a job was cancelled. None counts as a failure. A capture, the background time ending and a pre-emption by
    /// hand leave the recording in the backlog (it runs again later); the switch, the job's row leaving the list (or
    /// its model going) and a deleted recording drop it (the planner no longer picks it on that row).
    enum CancelReason: String { case capture, background, preempted, dropped }

    struct Running {
        let token: Int
        let job: Job
        let task: Task<Void, Never>
        var reason: CancelReason?
        /// The row of the plan being tried now.
        var row: RowRef?
        /// The model answered `busy` (D14): a request by hand stays in line and runs again once the wait is over.
        var retryLater = false
    }

    // MARK: Loop

    func loop(id: Int) async {
        attempted = []
        while !Task.isCancelled, loopID == id {
            guard let job = await nextJob() else { break }
            await perform(job)
        }
    }

    func loopEnded(_ id: Int) {
        guard loopID == id else { return }
        loopTask = nil
        if rerun {
            rerun = false
            pump()
        }
    }

    /// The next job: requests by hand first (whenever a row of this device is ready), then, only while automatic work
    /// may run, the planner's jobs in order: opened transcripts, own recordings newest first, other devices' newest
    /// first, then remakes (and retries by another model), at most `remakesPerPass` in any `remakePassGap` (the budget
    /// is kept across passes). Arms the wake task for the earliest dated wait. The only place a route's `wantsServer`
    /// is acted on (D23).
    func nextJob() async -> Job? {
        ranking.refresh()
        refreshCapability()
        // Nothing starts while a capture holds the microphone, nor on the iPhone out of the front (a job cancelled for
        // either stays in line, so it must not be picked again at once).
        guard captureOwner() == nil, platform == .mac || isInFront() else {
            armWake(nil)
            return nil
        }
        // A request by hand whose model was busy (D14) stays in line until its wait is over; the wake comes then.
        let askedNow = clock.now
        var askedWake: Date?
        var index = 0
        while index < asked.count {
            let id = asked[index]
            if let until = jobBackoff[id], until > askedNow {
                askedWake = min(askedWake ?? until, until)
                index += 1
                continue
            }
            if let r = try? store.recording(id), r.stage == .ready, !r.noSpeech {
                switch r.storedSummary {
                case .newer, .unreadable: break
                case .none, .ready, .declined:
                    var kind = SummaryPlanner.Kind.remake
                    if case .none = r.storedSummary { kind = .first }
                    if let pin = pinned[id] {
                        // "Summarise again with": that row only, never another model (the user chose it).
                        if pinIsReady(pin) {
                            return Job(id: id, kind: kind, how: .asked, expected: r.summaryData, plan: [pin], pin: pin,
                                       stamp: askedStamp[id])
                        }
                        notePinMiss(id, row: pin, stored: r.storedSummary)
                    } else if ranking.firstReadyOwn() != nil, let plan = byHandPlan(r) {
                        return Job(id: id, kind: kind, how: .asked, expected: r.summaryData, plan: plan,
                                   stamp: askedStamp[id])
                    }
                }
            }
            asked.remove(at: index)
            pinned[id] = nil
            askedStamp[id] = nil
            // A Redo whose summary job can't run (its model not ready, the recording changed) ends here.
            redoRequestEnded(id)
        }
        // The recipient's own summaries of shared copies, by hand only (`sharing.md` "Own summary").
        while let key = askedShared.first {
            if let source = sharedSource?(key), ownSummaryRefusal(source) == nil {
                let own = try? store.receivedSummary(ownerKey: source.ownerKey, recordingID: source.recordingID)
                return Job(id: source.receivedSummaryID, kind: own == nil ? .first : .remake, how: .asked,
                           expected: own?.summaryData, shared: source)
            }
            askedShared.removeFirst()
        }
        holdChecks += 1
        guard automaticHold() == nil else {
            armWake(askedWake)
            return nil
        }
        // The hashes are filled off the main actor even when this device makes nothing (its switch off, no row, a
        // device without the model), so a view's `status(of:)` rarely has to compute one on the main actor. Not while
        // automatic work is held (a recording, processing, Low Power Mode, heat).
        let recordings = (try? store.readyRecordings()) ?? []
        await hashes.ensure(recordings)
        guard !Task.isCancelled else {
            armWake(askedWake)
            return nil
        }
        // Automatic jobs need a row of this device in the list and the switch on.
        guard settings.autoSummaries, ownListedRows.contains(where: { $0.ref.key.isChoosable }) else {
            armWake(askedWake)
            return nil
        }
        let now = clock.now
        let context = routeContext(now: now)
        var openedRuns: [Job] = [], own: [Job] = [], others: [Job] = [], remakes: [Job] = []
        var earliest: Date? = askedWake
        var wantsServer: RowRef?
        func note(_ date: Date?) {
            guard let date else { return }
            earliest = earliest.map { min($0, date) } ?? date
        }
        for r in recordings where !hashes.isDirty(r.id) {
            guard let entry = hashes.entry(r.id) else { continue }
            var (facts, result) = self.facts(r, entry: entry, context: context, now: now, gates: false)
            var decision = SummaryPlanner.decide(facts)
            if decision == .nothing {
                // Nothing is due: the next summary due (a remake, a retry) is an episode of its own.
                firstSeen[r.id] = nil
                firstSeenEpisode[r.id] = nil
                continue
            }
            // D9, D10: the hand-over and the custom wait count from when this device had the recording ready and
            // settled with this summary due, so a long recording's processing and sync do not use them up, and a
            // remake hours later waits as a first summary does. (Until then a route reads it as now, so setting it
            // changes nothing in this pass.)
            let episode = dueEpisode(r, entry: entry)
            if firstSeenHere(r.id, episode: episode) == nil, sync?.isSettled(recordingID: r.id) ?? true {
                firstSeen[r.id] = now
                firstSeenEpisode[r.id] = episode
            }
            if case .run = decision {
                (facts, result) = self.facts(r, entry: entry, context: context, now: now, gates: true)
                decision = SummaryPlanner.decide(facts)
            }
            if wantsServer == nil { wantsServer = result.wantsServer }
            switch decision {
            case .nothing: continue
            case .wait(_, let wait): note(wait.until)
            case .run(let kind):
                guard case .run(let row, let plan) = result.choice,
                      !attempted.contains(RowFailureKey(recordingID: r.id, row: row)) else { continue }
                let job = Job(id: r.id, kind: kind, how: .auto, expected: r.summaryData, plan: plan,
                              reported: context.othersAvailable(createdAt: r.createdAt))
                if opened.contains(r.id) {
                    openedRuns.append(job)
                } else {
                    switch kind {
                    case .first:
                        if r.captureChannel == nil || r.captureChannel == store.localChannel {
                            own.append(job)
                        } else {
                            others.append(job)
                        }
                    case .remake, .retryDeclined: remakes.append(job)
                    }
                }
            }
        }
        // D23: a server app opened now holds its row for `openingHold`, so this pass's choice is made again with the
        // hold (at most once: an app is opened at most once every 10 minutes).
        if let wantsServer, actOnWantsServer(wantsServer) { return await nextJob() }
        if let start = remakeWindowStart, now >= start.addingTimeInterval(SummaryPolicy.remakePassGap) {
            remakeWindowStart = nil
            remakesInWindow = 0
        }
        if remakesInWindow >= SummaryPolicy.remakesPerPass, !remakes.isEmpty, let start = remakeWindowStart {
            remakes = []
            note(start.addingTimeInterval(SummaryPolicy.remakePassGap))
        }
        // A row's server app being opened, or its server being looked at, ends its hold by the clock.
        for until in heldRows(now: now).values where until > now { note(until) }
        armWake(earliest)
        return (openedRuns + own + others + remakes).first
    }

    /// The rows a request by hand tries (D11): this device's rows that are ready, top first, whatever the waits,
    /// backoffs and declines. nil when none is ready.
    func byHandPlan(_ r: Recording) -> [RowRef]? {
        let now = clock.now
        let context = routeContext(now: now)
        let input = ModelChooser.Input(list: context.list, selfID: context.selfID, selfAuto: true,
                                       ownReady: context.ownReady, ownIdentity: context.ownIdentity,
                                       recordingID: r.id, dueAt: now, firstSeenHere: now, createdAt: r.createdAt,
                                       automatic: false, now: now)
        guard case .run(_, let plan) = ModelChooser.choose(input).choice else { return nil }
        return plan
    }

    /// A pinned row ("Summarise again with") can run now: this device's, a kind that can be chosen, ready in the list,
    /// with a provider. Backoffs, declines and the wait do not count, as for any request by hand (D11).
    func pinIsReady(_ row: RowRef) -> Bool {
        row.device == ranking.selfID && row.key.isChoosable && ranking.isReady(row)
            && providers.provider(for: row.key) != nil
    }

    /// The pinned row was not ready when its job was picked: nothing runs (no other model is used), and the Summary
    /// section says so, naming the model, while the summary on screen is the one it was asked over.
    func notePinMiss(_ id: UUID, row: RowRef, stored: StoredSummary) {
        var over: RecordingSummary.Provenance?
        if case .ready(let s) = stored { over = s.by }
        pinMissed[id] = SummaryPinMiss(row: row, model: ModelList.displayModel(row.key), over: over)
        log.notice("summary \(id, privacy: .public): the chosen model isn't ready; nothing run")
        revision += 1
    }

    /// Runs a job in a task of its own, so it can be cancelled (a capture, the background time, a pre-emption, the
    /// switch, its row leaving the list) while the loop goes on.
    func perform(_ job: Job) async {
        // Any job for the recording replaces what a missed model said; an automatic one also forgets the model a
        // request by hand chose, so Try again on its failure uses the list.
        if job.shared == nil {
            pinMissed[job.id] = nil
            if job.how == .auto, askedStamp[job.id] == nil { lastPinned[job.id] = nil }
        }
        if job.how == .auto {
            for row in job.plan { attempted.insert(RowFailureKey(recordingID: job.id, row: row)) }
            if job.kind != .first {
                if remakeWindowStart == nil { remakeWindowStart = clock.now }
                remakesInWindow += 1
            }
        }
        startedJobs.append(job.id)
        if startedJobs.count > 100 { startedJobs.removeFirst() }
        jobToken += 1
        let token = jobToken
        let task = Task { [weak self] () -> Void in await self?.execute(job, token: token) }
        current = Running(token: token, job: job, task: task)
        runningJobs += 1
        maxConcurrentJobs = max(maxConcurrentJobs, runningJobs)
        jobsRun += 1
        revision += 1
        if platform != .mac, !isInFront() { holdBackgroundTime() }
        await task.value
        runningJobs -= 1
        let reason = current?.token == token ? current?.reason : nil
        let retryLater = current?.token == token ? (current?.retryLater ?? false) : false
        if current?.token == token { current = nil }
        // A request made while this job ran (a newer stamp) stays in line with its own model.
        if job.how == .asked, reason != .capture, reason != .background, !retryLater,
           job.shared != nil || askedStamp[job.id] == job.stamp {
            asked.removeAll { $0 == job.id }
            if job.shared == nil {
                pinned[job.id] = nil
                askedStamp[job.id] = nil
                // A Redo whose job ended without a ready summary (failed, declined, lost to iCloud): its pass ends.
                // One that wrote its summary has already ended in `afterFirstSummary`.
                redoRequestEnded(job.id)
            }
            if let shared = job.shared { askedShared.removeAll { $0 == shared.copyKey } }
        }
        // The chosen model left the list (or its model went) while it ran: nothing else is used, and the section says so.
        if reason == .dropped, let pin = job.pin {
            notePinMiss(job.id, row: pin, stored: (try? store.recording(job.id))?.storedSummary ?? .none)
        }
        progress[job.id] = nil
        heldNow = nil
        if let granted = backgroundToken, let background {
            backgroundToken = nil
            Task { await background.end(granted, success: true) }
        }
        revision += 1
    }

    /// One job (`model-providers.md` §4 "execute"): the inputs, then the plan's rows in order, each with its own
    /// provider, the language pre-check and a new chunked summariser (the gate before every call). A row that fails
    /// (D13) backs off and the next row starts again from the beginning, so a summary never mixes models; a decline
    /// (D15) moves on before anything is written; `busy` waits and tries the same row again later (D14); a cancel
    /// records nothing. The first ready result is written. A decline is written only when every row declined.
    func execute(_ job: Job, token: Int) async {
        if let shared = job.shared {
            await executeShared(job, source: shared, token: token)
            return
        }
        let id = job.id
        guard let r = try? store.recording(id) else { return }
        // Only stored values are read here; the transcript is decoded and rendered off the main actor. The write
        // compares the recording's values with this source again, so a change meanwhile is never missed.
        let source = SummaryInputs.source(r)
        let input = await Task.detached { SummaryInputs.make(source) }.value
        guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled else { return }
        let hash = input.hash
        guard let device = store.deviceRecordID else {
            log.error("summary \(id, privacy: .public): no device id yet")
            noteJobFailure(id, .unavailable(.notSetUp))
            return
        }
        let byHand = job.how == .asked
        // Automatic tags come only with a recording's first ready summary (`auto-tags.md`): none, or only a declined
        // one, before this job.
        var firstReady = true
        if case .ready = r.storedSummary { firstReady = false }
        // Redo Summary, Tags and Space (`redo-pass.md`): every step runs after this summary, whatever came before.
        let redo = isRedo(job)
        if redo { mark(job.id, .summary, .running) }
        // D25: the user's summary instructions as they are when the job starts, for every row of its plan; an edit
        // meanwhile is used from the next job. Logged only as custom or not, never the text.
        let guidance = SummaryPrompts.customGuidance(ranking.promptText)
        log.notice("summary \(id, privacy: .public): prompt v\(SummaryPrompts.promptVersion, privacy: .public) \(guidance == nil ? "default" : "custom", privacy: .public)")
        if job.reported { reporter?.setJob(id) }
        // D30: a ready summary written clears the report with the next write; otherwise (nothing written, or a decline
        // written, which another device's model is to retry) it is written cleared at once.
        var savedReady = false
        defer { if job.reported { reporter?.endJob(savedSummary: savedReady) } }
        // The pinned language, else (automatic only) a confident guess, read once for every row.
        var code = input.language
        if code == nil, !byHand { code = await Self.dominantLanguage(input) }
        guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled else { return }

        var lastDecline: (summary: RecordingSummary, outcome: ChunkedSummariser.Outcome)?
        var failed = false
        for row in job.plan {
            guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled else { return }
            // D16: a row removed from the list (or whose model went) is never used; the job is dropped.
            guard isListed(row), let provider = providers.provider(for: row.key) else {
                log.notice("summary \(id, privacy: .public): its row left the list; dropped")
                cancelCurrent(.dropped)
                return
            }
            current?.row = row
            let attempt = await run(job, row: row, provider: provider, input: input, language: code,
                                    guidance: guidance, token: token)
            switch attempt {
            case .stopped:
                return
            case .busy:
                log.notice("summary \(id, privacy: .public): the model is busy; the same row later")
                noteBusy(id)
                // By hand it stays in line and runs again after the wait (`nextJob`), rather than being dropped.
                if byHand, current?.token == token { current?.retryLater = true }
                return
            case .failed(let e):
                log.error("summary \(id, privacy: .public): failed \(e.logName, privacy: .public); the next row")
                noteFailure(id, row: row, e)
                failed = true
            case .declined(let outcome, let generator):
                declinedRows.insert(DeclinedRow(recordingID: id, inputsHash: SummaryPlanner.declineKey(
                    hash, promptID: SummaryPrompts.promptID(guidance)), row: row))
                lastDecline = (outcome.summary(by: provenance(provider, generator, row: row, device: device, hash: hash,
                                                              guidance: guidance, job: job)),
                               outcome)
                log.notice("summary \(id, privacy: .public): declined; the next row")
            case .ready(let outcome, let generator):
                let by = provenance(provider, generator, row: row, device: device, hash: hash, guidance: guidance,
                                    job: job)
                clearBackoffs(of: id)
                let summary = outcome.summary(by: by)
                savedReady = save(summary, outcome: outcome, job: job, expected: job.expected, hash: hash,
                                  source: source)
                if savedReady {
                    await afterFirstSummary(summary, job: job, generator: generator, token: token,
                                            firstReady: firstReady, redo: redo)
                }
                return
            }
        }
        guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled else { return }
        if failed {
            // The backoffs are recorded; the next pass picks the next row that can run.
            pump()
            return
        }
        guard let lastDecline else { return }
        // Every row of the plan declined: the last decline is written (D15).
        clearBackoffs(of: id)
        save(lastDecline.summary, outcome: lastDecline.outcome, job: job, expected: job.expected, hash: hash,
             source: source)
    }

    /// What one row of a plan did.
    enum Attempt {
        case ready(ChunkedSummariser.Outcome, any TextGenerating)
        case declined(ChunkedSummariser.Outcome, any TextGenerating)
        case failed(LanguageError)
        case busy
        /// Cancelled (a capture, the background time, a pre-emption, the switch, the row removed): nothing recorded.
        case stopped
    }

    /// Runs one row: its generator, the language pre-check, then a new chunked summariser with the job's guidance.
    func run(_ job: Job, row: RowRef, provider: any LanguageProviding, input: SummaryInput, language: String?,
             guidance: String?, token: Int) async -> Attempt {
        let id = job.id
        let byHand = job.how == .asked
        let generator: any TextGenerating
        do {
            generator = try provider.generator()
        } catch {
            let e = LanguageError(error)
            return e == .busy ? .busy : .failed(e)
        }
        progress[id] = .preparing
        log.notice("summary \(id, privacy: .public): \(String(describing: job.kind), privacy: .public) (\(job.how.rawValue, privacy: .public)) on \(provider.kind.rawValue, privacy: .public)")
        let method: RecordingSummary.Method = generator.info.supportsGuidedGeneration ? .structured : .plainText
        do {
            try await gate(token: token, byHand: byHand)
            // By hand an unpinned language is left to the model (its own `unsupportedLanguage` on the first call
            // declines), so a wrong guess never blocks Summarise Again.
            if let language, !provider.supports(languageCode: language) {
                return .declined(.declined(.language, method: method), generator)
            }
            let summariser = ChunkedSummariser(generator: generator, guidance: guidance, gate: { [weak self] in
                guard let self else { throw CancellationError() }
                try await self.gate(token: token, byHand: byHand)
            }, wait: retryWait)
            let outcome = try await summariser.run(input, seed: SummaryPrompts.seed(fromInputsHash: input.hash),
                                                   progress: { [weak self] p in
                Task { @MainActor in self?.setProgress(p, id: id, token: token) }
            })
            guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled else { return .stopped }
            if case .declined = outcome { return .declined(outcome, generator) }
            return .ready(outcome, generator)
        } catch {
            let e = LanguageError(error)
            if let reason = cancelReason(token) {
                log.notice("summary \(id, privacy: .public): stopped (\(reason.rawValue, privacy: .public))")
                return .stopped
            }
            if e == .cancelled || Task.isCancelled {
                log.notice("summary \(id, privacy: .public): stopped")
                return .stopped
            }
            switch e {
            case .busy: return .busy
            // A decline that escaped the summariser (D15).
            case .refusal: return .declined(.declined(.refused, method: method), generator)
            case .guardrail: return .declined(.declined(.guardrail, method: method), generator)
            case .unsupportedLanguage: return .declined(.declined(.language, method: method), generator)
            default: return .failed(e)
            }
        }
    }

    /// `by` for a result: the device, its channel, the provider kind and the model id of the row that made it, and
    /// the guidance it was made with (`SummaryPrompts.promptID`, nil for the default).
    func provenance(_ provider: any LanguageProviding, _ generator: any TextGenerating, row: RowRef, device: UUID,
                    hash: String, guidance: String?, job: Job) -> RecordingSummary.Provenance {
        RecordingSummary.Provenance(device: device, channel: store.localChannel, provider: provider.kind.rawValue,
                                    model: Self.byModel(row: row, generator: generator), inputs: hash,
                                    promptVersion: SummaryPrompts.promptVersion,
                                    prompt: SummaryPrompts.promptID(guidance), madeAt: clock.now, how: job.how)
    }

    /// The model a row writes in `by.model`. A model server's row writes the model of its key (a bare Ollama name with
    /// `:latest`), the same string its report gives as its identity (`LanguageProviders.ownRows`), whatever name the
    /// server answers with, so "retry once by another model" (D15) compares one string on every device. Apple's row
    /// writes the provider's model id.
    nonisolated static func byModel(row: RowRef, generator: any TextGenerating) -> String {
        switch row.key {
        case .local(_, let model), .hosted(_, let model): return model
        case .apple, .unknown: return generator.info.modelID
        }
    }

    /// Writes the result (`summaries-engine.md` "Saving" and "Failures"): a ready result by compare-and-set; a
    /// declined one never over a current ready summary (by hand: the failure line, the ready one kept), never in a
    /// retry by another model (only `summaryDeclinedHere` records the try), else by compare-and-set too. A refused
    /// write changes nothing and is no failure: the inputs changed (the backlog picks the recording again) or a summary
    /// arrived. A store error backs the job off, naming no row (D14). Returns whether a summary was written.
    @discardableResult
    func save(_ summary: RecordingSummary, outcome: ChunkedSummariser.Outcome, job: Job, expected: Data?,
              hash: String, source: SummaryInputs.Source? = nil) -> Bool {
        let id = job.id
        // A recording deleted while the model ran: the job is dropped, nothing is written and nothing failed.
        guard (try? store.recording(id)) != nil else {
            log.notice("summary \(id, privacy: .public): the recording is gone; dropped")
            return false
        }
        do {
            try beforeWrite?()
            if case .declined(let reason, _) = outcome {
                if job.kind == .retryDeclined, job.how == .auto {
                    // Recorded with the instructions it declined under: other instructions may be retried once more.
                    try store.markDeclinedHere(recordingID: id,
                                               inputsHash: SummaryPlanner.declineKey(hash, promptID: summary.by.prompt))
                    log.notice("summary \(id, privacy: .public): declined again (\(reason.rawValue, privacy: .public)); not written")
                    return false
                }
                // Current as the planner reads it: a summary from an older rendering is stale once a change was seen,
                // so a declined remake of it is written (else the same remake would run at every pass).
                let r = try store.recording(id)
                if case .ready(let s) = r.storedSummary,
                   !SummaryPlanner.isStale(s, currentHash: hash, changeSeen: hashes.change(id) != nil) {
                    if job.how == .asked { askedDeclined[id] = SummaryAskedDecline(reason: reason, over: s.by) }
                    log.notice("summary \(id, privacy: .public): declined (\(reason.rawValue, privacy: .public)); the ready summary stays")
                    return false
                }
            }
            let written = try store.writeSummary(summary, recordingID: id, expected: expected, inputsHash: hash,
                                                 inputsSource: source)
            // A new summary is not the one a by-hand decline or a missed model was about.
            if written {
                askedDeclined[id] = nil
                pinMissed[id] = nil
                // Not when a newer request waits: its chosen model stays for its own Try again.
                if askedStamp[id] == job.stamp { lastPinned[id] = nil }
            }
            log.notice("summary \(id, privacy: .public): \(summary.status.rawValue, privacy: .public) \(written ? "written" : "not written: changed meanwhile", privacy: .public)")
            return written
        } catch {
            log.error("summary \(id, privacy: .public): saving failed")
            noteJobFailure(id, .other(code: (error as NSError).code))
            return false
        }
    }

    func setProgress(_ p: ChunkedSummariser.Progress, id: UUID, token: Int) {
        guard current?.token == token else { return }
        progress[id] = p
    }

    // MARK: The gate

    /// Runs before every model call. A capture cancels the job; automatic work waits while the device is busy, in
    /// Low Power Mode or at `.serious` heat; work by hand waits only at `.critical` heat.
    func gate(token: Int, byHand: Bool) async throws {
        while true {
            try Task.checkCancellation()
            guard let c = current, c.token == token, c.reason == nil else { throw CancellationError() }
            if captureOwner() != nil {
                cancelCurrent(.capture)
                throw CancellationError()
            }
            holdChecks += 1
            guard let hold = gateHold(byHand: byHand) else { break }
            if heldNow != hold {
                heldNow = hold
                revision += 1
            }
            await waitForChange()
        }
        if heldNow != nil {
            heldNow = nil
            revision += 1
        }
    }

    func gateHold(byHand: Bool) -> SummaryHold? {
        if byHand { return conditions.thermal >= .critical ? .hot : nil }
        if isBusy() || chatsResponding > 0 { return .busy }
        if conditions.lowPower { return .lowPower }
        if conditions.thermal >= .serious { return .hot }
        return nil
    }

    /// Returns at the next `pump()` (any trigger) or when the task is cancelled.
    func waitForChange() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                if Task.isCancelled { c.resume() } else { waiters.append(c) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resumeWaiters() }
        }
    }

    func resumeWaiters() {
        let all = waiters
        waiters = []
        for c in all { c.resume() }
    }

    func cancelCurrent(_ reason: CancelReason) {
        guard var c = current, c.reason == nil else { return }
        c.reason = reason
        current = c
        c.task.cancel()
        resumeWaiters()
        revision += 1
    }

    func cancelReason(_ token: Int) -> CancelReason? {
        guard let c = current, c.token == token else { return nil }
        return c.reason
    }

    // MARK: Background (iPhone)

    /// A job in flight when the iPhone app leaves the front holds a short background task; when it expires the job is
    /// cancelled and runs again later. The Mac always counts as in front.
    func holdBackgroundTime() {
        guard platform != .mac, let c = current, let background, backgroundToken == nil else { return }
        let token = c.token
        Task { [weak self] in
            let granted = await background.beginShortTask(name: "Summary", onExpire: {
                Task { @MainActor in self?.backgroundExpired(token) }
            })
            guard let self else { return }
            if self.current?.token == token, self.backgroundToken == nil {
                self.backgroundToken = granted
            } else if let granted {
                await background.end(granted, success: true)
            }
        }
    }

    func backgroundExpired(_ token: Int) {
        guard let c = current, c.token == token else { return }
        backgroundToken = nil
        log.notice("summary \(c.job.id, privacy: .public): the background time ended")
        cancelCurrent(.background)
    }

    // MARK: The wake

    /// Keeps one wake task for the earliest dated wait (a remake's time, a handoff's end, a backoff): it pumps then.
    /// Re-armed on every pass, so it fires only while a dated wait exists, with sync off or paused too.
    func armWake(_ date: Date?) {
        guard date != wakeAt else { return }
        wakeTask?.cancel()
        wakeAt = date
        guard let date else {
            wakeTask = nil
            return
        }
        let seconds = max(0, date.timeIntervalSince(clock.now)) + 0.05
        let sleep = self.sleep
        wakeTask = Task { [weak self] in
            do { try await sleep(.milliseconds(Int64((seconds * 1000).rounded(.up)))) } catch { return }
            guard let self, !Task.isCancelled, self.wakeAt == date else { return }
            self.wakeAt = nil
            self.wakeTask = nil
            self.pump()
        }
    }

    // MARK: Language

    /// The dominant language of the inputs (ISO 639-1, on-device, nothing downloaded), or nil when unsure (no
    /// language at `SummaryPolicy.languageConfidence` or more): then the job attempts the summary.
    static func dominantLanguage(_ input: SummaryInput) async -> String? {
        let text = String(input.lines.map(\.text).joined(separator: "\n").prefix(20_000))
        return await Task.detached {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(text)
            let hypotheses = recognizer.languageHypotheses(withMaximum: 2)
            return confidentLanguage(Dictionary(uniqueKeysWithValues: hypotheses.map { ($0.key.rawValue, $0.value) }))
        }.value
    }

    /// The most likely language when its probability is at least `SummaryPolicy.languageConfidence`, as ISO 639-1
    /// (the region or script cut off); nil when unsure or undetermined.
    nonisolated static func confidentLanguage(_ hypotheses: [String: Double]) -> String? {
        guard let (code, p) = hypotheses.max(by: { $0.value < $1.value }),
              p >= SummaryPolicy.languageConfidence, code != NLLanguage.undetermined.rawValue else { return nil }
        return String(code.prefix(while: { $0 != "-" }))
    }
}
