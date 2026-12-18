import Foundation
import os
import TranscribeCore

/// Why the recipient's own summary of a shared copy cannot be made now (`SummaryJobs.makeOwnSummary`).
public enum OwnSummaryRefusal: Equatable, Sendable {
    /// No such copy in the visible pair (gone, or another account's).
    case noCopy
    /// The copy has no transcript (summary level), or one this build cannot read.
    case noTranscript
    /// Neither Apple's model nor a Claude model is in this device's list: another person's transcript is only ever
    /// given to the on-device model or, since 2026-12-18 (Liam), to one of the user's Claude models; never a model
    /// server.
    case notOnDevice
    /// The on-device model is not available here now.
    case unavailable(LanguageUnavailableReason)
    /// A removed summary of the same (owner, recording) is still to be deleted in iCloud (`sharing.md` rule 1).
    case deletePending
    /// The sender's summary is here (ready, newer or unreadable) and there is no own summary yet: the recipient makes
    /// their own only when the sender made none or theirs declined (Liam, 2026-12-03).
    case senderHasSummary
}

/// The recipient's own summary of a shared copy (`sharing.md` "Own summary", `sharing-ui.md`): made by hand only, with
/// the on-device provider only, written as a `ReceivedSummary` in `Library.store`, which syncs to the recipient's other
/// devices with sync on. It runs in this loop as a job asked for by hand, so it follows the by-hand rules as built: one
/// job at a time, a capture claiming the microphone cancels it (it runs again once the capture ends), `.critical` heat holds
/// it, and, as Summarise on the user's own recordings, neither the automatic switch, Low Power Mode, `.serious` heat nor
/// a chat answering holds it.
extension SummaryJobs {
    /// Asks for the recipient's own summary of the copy (Summarise, Summarise Again on a shared transcript). Returns
    /// why it cannot be made now, or nil when it was queued.
    @discardableResult
    public func makeOwnSummary(copyKey: String) -> OwnSummaryRefusal? {
        guard let source = sharedSource?(copyKey) else { return .noCopy }
        if let refusal = ownSummaryRefusal(source) { return refusal }
        if !askedShared.contains(copyKey) { askedShared.append(copyKey) }
        let id = source.receivedSummaryID
        askedDeclined[id] = nil
        clearBackoffs(of: id)
        if let c = current, c.job.how == .auto { cancelCurrent(.preempted) }
        revision += 1
        pump()
        return nil
    }

    /// Whether the recipient's own summary of the copy can be asked for now (the core's rules; the view adds
    /// eligibility and "nothing being made").
    public func ownSummaryRefusal(copyKey: String) -> OwnSummaryRefusal? {
        guard let source = sharedSource?(copyKey) else { return .noCopy }
        return ownSummaryRefusal(source)
    }

    /// The recipient's own summary of the copy is queued or being made.
    public func isMakingOwnSummary(copyKey: String) -> Bool {
        _ = revision
        return askedShared.contains(copyKey) || current?.job.shared?.copyKey == copyKey
    }

    /// The row and provider a shared copy's own summary uses: the first of this device's rows, in the list's order,
    /// that is Apple's model or one of Claude's and is ready now (`claude-summaries.md` "Shared copies"). nil: none.
    func sharedRow() -> (row: RowRef, provider: any LanguageProviding)? {
        for row in ranking.effective.rows where row.isThisDevice && row.status == .ready {
            guard row.ref.key == .apple || ClaudeModels.isClaude(row.ref.key),
                  let provider = providers.provider(for: row.ref.key) else { continue }
            // The provider's own answer, Apple's too: a row's status can lag behind it (the model not ready yet).
            if provider.availability() != .available { continue }
            return (row.ref, provider)
        }
        return nil
    }

    /// A ready Apple or Claude row of this device's list can make a shared copy's own summary now.
    public var sharedModelReady: Bool { sharedRow() != nil }

    func ownSummaryRefusal(_ source: SharedSummarySource) -> OwnSummaryRefusal? {
        if sharedRow() == nil {
            let availability = providers.onDevice.availability()
            let claudeListed = ranking.effective.rows.contains { $0.isThisDevice && ClaudeModels.isClaude($0.ref.key) }
            // A device that cannot run Apple's model has no Apple row: it says why, as before the list.
            if case .unavailable(.deviceNotEligible) = availability, !claudeListed {
                return .unavailable(.deviceNotEligible)
            }
            // Only while this device's Apple row or a Claude row is in the list (`model-providers.md` §4 "Shared
            // copies").
            guard ranking.hasOwnAppleRow || claudeListed else { return .notOnDevice }
            if ranking.hasOwnAppleRow, case .unavailable(let reason) = availability { return .unavailable(reason) }
            if !ranking.hasOwnAppleRow { return .unavailable(.notSetUp) }
        }
        guard source.level?.includesTranscript == true, source.transcriptData != nil else { return .noTranscript }
        if store.receivedSummaryDeletePending(ownerKey: source.ownerKey, recordingID: source.recordingID) {
            return .deletePending
        }
        let own = try? store.receivedSummary(ownerKey: source.ownerKey, recordingID: source.recordingID)
        if own == nil {
            switch source.sender {
            case .none, .declined: break
            case .ready, .newer, .unreadable: return .senderHasSummary
            }
        }
        return nil
    }

    /// One own summary: the copy's inputs built off the main actor, the on-device provider, the by-hand gate before
    /// every model call, then a compare-and-set write of the `ReceivedSummary`.
    func executeShared(_ job: Job, source queued: SharedSummarySource, token: Int) async {
        let id = job.id
        // Read again at the start: the copy, the choice or the sender's summary may have changed while it waited.
        guard let source = sharedSource?(queued.copyKey), source.receivedSummaryID == id,
              ownSummaryRefusal(source) == nil else {
            log.notice("summary \(id, privacy: .public) (shared): refused at the start")
            return
        }
        let input = await Task.detached {
            ShareCopyContent.summaryInput(transcriptData: source.transcriptData, language: source.language,
                                          speakers: source.speakers)
        }.value
        guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled else { return }
        guard SummaryEligibility.check(noSpeech: false, input: input) == .eligible else {
            log.notice("summary \(id, privacy: .public) (shared): too short; not made")
            return
        }
        guard let device = store.deviceRecordID else {
            noteJobFailure(id, .unavailable(.notSetUp))
            return
        }
        // Apple's model or a Claude model of this device's list, never a model server (the refusal above already
        // turned a list without either away).
        let pick = sharedRow() ?? (row: RowRef(device: device, key: .apple), provider: providers.onDevice)
        let row = RowRef(device: device, key: pick.row.key)
        let provider = pick.provider
        let generator: any TextGenerating
        do {
            generator = try provider.generator()
        } catch {
            noteFailure(id, row: row, LanguageError(error))
            return
        }
        progress[id] = .preparing
        // D25: the recipient's own summary instructions, as they are now. Logged only as custom or not.
        let guidance = SummaryPrompts.customGuidance(ranking.promptText)
        log.notice("summary \(id, privacy: .public) (shared): \(String(describing: job.kind), privacy: .public) (asked), prompt v\(SummaryPrompts.promptVersion, privacy: .public) \(guidance == nil ? "default" : "custom", privacy: .public)")
        let hash = input.hash
        let outcome: ChunkedSummariser.Outcome
        do {
            try await gate(token: token, byHand: true)
            if let code = input.language, !provider.supports(languageCode: code) {
                outcome = .declined(.language, method: generator.info.supportsGuidedGeneration ? .structured : .plainText)
            } else {
                let summariser = ChunkedSummariser(generator: generator, guidance: guidance, gate: { [weak self] in
                    guard let self else { throw CancellationError() }
                    try await self.gate(token: token, byHand: true)
                }, wait: retryWait)
                outcome = try await summariser.run(input, seed: SummaryPrompts.seed(fromInputsHash: hash),
                                                   progress: { [weak self] p in
                    Task { @MainActor in self?.setProgress(p, id: id, token: token) }
                })
            }
        } catch {
            let e = LanguageError(error)
            if cancelReason(token) != nil || e == .cancelled || Task.isCancelled {
                log.notice("summary \(id, privacy: .public) (shared): stopped")
            } else {
                log.error("summary \(id, privacy: .public) (shared): failed \(e.logName, privacy: .public)")
                noteFailure(id, row: row, e)
            }
            return
        }
        guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled else { return }
        let by = RecordingSummary.Provenance(device: device, channel: store.localChannel, provider: provider.kind.rawValue,
                                             model: Self.byModel(row: row, generator: generator), inputs: hash,
                                             promptVersion: SummaryPrompts.promptVersion,
                                             prompt: SummaryPrompts.promptID(guidance), madeAt: clock.now, how: .asked)
        saveShared(outcome.summary(by: by), outcome: outcome, job: job, source: source)
    }

    /// A declined result never replaces the recipient's own ready summary (the failure line shows under it); anything
    /// else is written by compare-and-set, refused while a delete of the same id is due (`sharing.md` rule 1).
    func saveShared(_ summary: RecordingSummary, outcome: ChunkedSummariser.Outcome, job: Job,
                    source: SharedSummarySource) {
        let id = job.id
        // Read the copy again, with no await before the write: a share withdrawn while the model ran left no
        // `ReceivedSummary` to delete, and a summary written now would name a recording no copy holds, for good
        // (`sharing.md` rule 3: removing a share deletes the summary made from it).
        guard let now = sharedSource?(source.copyKey), now.receivedSummaryID == id,
              now.level?.includesTranscript == true else {
            log.notice("summary \(id, privacy: .public) (shared): the copy went while it was made; not written")
            revision += 1
            return
        }
        do {
            if case .declined(let reason, _) = outcome,
               let own = try store.receivedSummary(ownerKey: source.ownerKey, recordingID: source.recordingID),
               case .ready(let s) = RecordingSummary.read(own.summaryData) {
                askedDeclined[id] = SummaryAskedDecline(reason: reason, over: s.by)
                log.notice("summary \(id, privacy: .public) (shared): declined; the ready summary stays")
                return
            }
            let written = try store.writeReceivedSummary(summary, ownerKey: source.ownerKey,
                                                         recordingID: source.recordingID, expected: job.expected)
            if written { askedDeclined[id] = nil }
            log.notice("summary \(id, privacy: .public) (shared): \(summary.status.rawValue, privacy: .public) \(written ? "written" : "not written: changed meanwhile", privacy: .public)")
        } catch {
            log.error("summary \(id, privacy: .public) (shared): saving failed")
            noteJobFailure(id, .other(code: (error as NSError).code))
        }
        revision += 1
    }
}
