import Foundation
import NaturalLanguage
import os
import TranscribeCore

/// The job loop (`summaries-engine.md` "Decisions: the jobs"): job choice, the gates, the run, the write and the wake.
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
    }

    /// Why a job was cancelled. None counts as a failure. A capture, the background time ending and a pre-emption by
    /// hand leave the recording in the backlog (it runs again later); the switch, a provider change and a deleted
    /// recording drop it (the planner no longer picks it).
    enum CancelReason: String { case capture, background, preempted, dropped }

    struct Running {
        let token: Int
        let job: Job
        let task: Task<Void, Never>
        var reason: CancelReason?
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

    /// The next job: requests by hand first (whenever the provider is available), then, only while automatic work may
    /// run, the planner's jobs in order: opened transcripts, own recordings newest first, other devices' newest first,
    /// then remakes (and retries by another model), at most `remakesPerPass` in any `remakePassGap` (the budget is
    /// kept across passes). Arms the wake task for the earliest dated wait.
    func nextJob() async -> Job? {
        refreshCapability()
        // Nothing starts while a capture holds the microphone, nor on the iPhone out of the front (a job cancelled for
        // either stays in line, so it must not be picked again at once).
        guard captureOwner() == nil, platform == .mac || isInFront() else {
            armWake(nil)
            return nil
        }
        while let id = asked.first {
            if let r = try? store.recording(id), r.stage == .ready, !r.noSpeech,
               providers.current.availability().isAvailable {
                switch r.storedSummary {
                case .newer, .unreadable: break
                case .none: return Job(id: id, kind: .first, how: .asked, expected: r.summaryData)
                case .ready, .declined: return Job(id: id, kind: .remake, how: .asked, expected: r.summaryData)
                }
            }
            asked.removeFirst()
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
            armWake(nil)
            return nil
        }
        // The hashes are filled off the main actor even when this device makes nothing (its switch off, a stub, a
        // device without the model), so a view's `status(of:)` rarely has to compute one on the main actor. Not while
        // automatic work is held (a recording, processing, Low Power Mode, heat).
        let recordings = (try? store.readyRecordings()) ?? []
        await hashes.ensure(recordings)
        guard !Task.isCancelled else { return nil }
        guard localCapability == .ready else {
            armWake(nil)
            return nil
        }
        let now = clock.now
        let channels = (try? store.readySummarizerChannels(syncOn: settings.syncEnabled)) ?? []
        var openedRuns: [Job] = [], own: [Job] = [], others: [Job] = [], remakes: [Job] = []
        var earliest: Date?
        func note(_ date: Date?) {
            guard let date else { return }
            earliest = earliest.map { min($0, date) } ?? date
        }
        for r in recordings where !hashes.isDirty(r.id) {
            guard let entry = hashes.entry(r.id) else { continue }
            var decision = SummaryPlanner.decide(facts(r, entry: entry, channels: channels, now: now, gates: false))
            if case .run = decision {
                decision = SummaryPlanner.decide(facts(r, entry: entry, channels: channels, now: now, gates: true))
            }
            switch decision {
            case .nothing: continue
            case .wait(_, let wait): note(wait.until)
            case .run where attempted.contains(r.id): continue
            case .run(let kind):
                let job = Job(id: r.id, kind: kind, how: .auto, expected: r.summaryData)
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
        if let start = remakeWindowStart, now >= start.addingTimeInterval(SummaryPolicy.remakePassGap) {
            remakeWindowStart = nil
            remakesInWindow = 0
        }
        if remakesInWindow >= SummaryPolicy.remakesPerPass, !remakes.isEmpty, let start = remakeWindowStart {
            remakes = []
            note(start.addingTimeInterval(SummaryPolicy.remakePassGap))
        }
        armWake(earliest)
        return (openedRuns + own + others + remakes).first
    }

    /// Runs a job in a task of its own, so it can be cancelled (a capture, the background time, a pre-emption, the
    /// switch, a provider change) while the loop goes on.
    func perform(_ job: Job) async {
        if job.how == .auto {
            attempted.insert(job.id)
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
        if current?.token == token { current = nil }
        if job.how == .asked, reason != .capture, reason != .background {
            asked.removeAll { $0 == job.id }
            if let shared = job.shared { askedShared.removeAll { $0 == shared.copyKey } }
        }
        progress[job.id] = nil
        heldNow = nil
        if let granted = backgroundToken, let background {
            backgroundToken = nil
            Task { await background.end(granted, success: true) }
        }
        revision += 1
    }

    /// One job: the inputs, the provider, the language pre-check, the chunked summariser with the gate before every
    /// call, then the write.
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
            noteFailure(id, .unavailable(.notSetUp))
            return
        }
        let kind = providers.chosenKind
        let provider = providers.current
        let byHand = job.how == .asked
        let generator: any TextGenerating
        do {
            generator = try provider.generator()
        } catch {
            noteFailure(id, LanguageError(error))
            return
        }
        progress[id] = .preparing
        log.notice("summary \(id, privacy: .public): \(String(describing: job.kind), privacy: .public) (\(job.how.rawValue, privacy: .public))")
        let outcome: ChunkedSummariser.Outcome
        do {
            try await gate(token: token, byHand: byHand)
            // The pinned language, else a confident guess; by hand an unpinned language is left to the model (its own
            // `unsupportedLanguage` on the first call declines), so a wrong guess never blocks Summarise Again.
            var code = input.language
            if code == nil, !byHand { code = await Self.dominantLanguage(input) }
            if let code, !provider.supports(languageCode: code) {
                outcome = .declined(.language, method: generator.info.supportsGuidedGeneration ? .structured : .plainText)
            } else {
                let summariser = ChunkedSummariser(generator: generator, gate: { [weak self] in
                    guard let self else { throw CancellationError() }
                    try await self.gate(token: token, byHand: byHand)
                }, wait: retryWait)
                outcome = try await summariser.run(input, seed: SummaryPrompts.seed(fromInputsHash: hash),
                                                   progress: { [weak self] p in
                    Task { @MainActor in self?.setProgress(p, id: id, token: token) }
                })
            }
        } catch {
            let e = LanguageError(error)
            if let reason = cancelReason(token) {
                log.notice("summary \(id, privacy: .public): stopped (\(reason.rawValue, privacy: .public))")
            } else if e == .cancelled || Task.isCancelled {
                log.notice("summary \(id, privacy: .public): stopped")
            } else {
                log.error("summary \(id, privacy: .public): failed \(e.logName, privacy: .public)")
                noteFailure(id, e)
            }
            return
        }
        guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled else { return }
        let by = RecordingSummary.Provenance(device: device, channel: store.localChannel, provider: kind.rawValue,
                                             model: generator.info.modelID, inputs: hash,
                                             promptVersion: SummaryPrompts.promptVersion, madeAt: clock.now,
                                             how: job.how)
        failures[id] = nil
        retryAt[id] = nil
        lastFailure[id] = nil
        save(outcome.summary(by: by), outcome: outcome, job: job, expected: job.expected, hash: hash, source: source)
    }

    /// Writes the result (`summaries-engine.md` "Saving" and "Failures"): a ready result by compare-and-set; a
    /// declined one never over a current ready summary (by hand: the failure line, the ready one kept), never in a
    /// retry by another model (only `summaryDeclinedHere` records the try), else by compare-and-set too. A refused
    /// write changes nothing: the inputs changed (the backlog picks the recording again) or a summary arrived.
    func save(_ summary: RecordingSummary, outcome: ChunkedSummariser.Outcome, job: Job, expected: Data?,
              hash: String, source: SummaryInputs.Source? = nil) {
        let id = job.id
        // A recording deleted while the model ran: the job is dropped, nothing is written and nothing failed.
        guard (try? store.recording(id)) != nil else {
            log.notice("summary \(id, privacy: .public): the recording is gone; dropped")
            return
        }
        do {
            if case .declined(let reason, _) = outcome {
                if job.kind == .retryDeclined, job.how == .auto {
                    try store.markDeclinedHere(recordingID: id, inputsHash: hash)
                    log.notice("summary \(id, privacy: .public): declined again (\(reason.rawValue, privacy: .public)); not written")
                    return
                }
                // Current as the planner reads it: a summary from an older rendering is stale once a change was seen,
                // so a declined remake of it is written (else the same remake would run at every pass).
                let r = try store.recording(id)
                if case .ready(let s) = r.storedSummary,
                   !SummaryPlanner.isStale(s, currentHash: hash, changeSeen: hashes.change(id) != nil) {
                    if job.how == .asked { askedDeclined[id] = SummaryAskedDecline(reason: reason, over: s.by) }
                    log.notice("summary \(id, privacy: .public): declined (\(reason.rawValue, privacy: .public)); the ready summary stays")
                    return
                }
            }
            let written = try store.writeSummary(summary, recordingID: id, expected: expected, inputsHash: hash,
                                                 inputsSource: source)
            // A new summary is not the one a by-hand decline was about.
            if written { askedDeclined[id] = nil }
            log.notice("summary \(id, privacy: .public): \(summary.status.rawValue, privacy: .public) \(written ? "written" : "not written: changed meanwhile", privacy: .public)")
        } catch {
            log.error("summary \(id, privacy: .public): saving failed")
            noteFailure(id, .other(code: (error as NSError).code))
        }
    }

    func noteFailure(_ id: UUID, _ error: LanguageError) {
        let n = (failures[id] ?? 0) + 1
        failures[id] = n
        retryAt[id] = SummaryPolicy.retryAt(failures: n, error: error, now: clock.now)
        lastFailure[id] = SummaryPolicy.failure(for: error)
        revision += 1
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
