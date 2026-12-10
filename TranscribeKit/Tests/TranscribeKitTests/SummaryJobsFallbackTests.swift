import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The fallback down a job's plan (`model-providers.md` §4, D13 to D16): a Mac with a model server's row (qwen) at
/// the top of its list and Apple's model below it, both ready, over `FakeLocalModelSource` (no network). A failure
/// starts again on the next row, never mixing models; `busy`, a cancel, a refused write and a store error do not move
/// on; a decline moves on before anything is written; the plan is fixed when the job starts.
@Suite("Summary jobs: fallback down the list", .serialized)
@MainActor
struct SummaryJobsFallbackTests {
    nonisolated static let qwen = ModelKey.local(.ollama, "qwen3:14b")

    /// The app, the local source and the qwen row's scripted provider.
    @MainActor
    struct Fixture {
        let s: SummaryApp
        let local: FakeLocalModelSource
        let server: FakeLanguageProvider
        var apple: FakeLanguageProvider { s.provider }
        var qwenRow: RowRef { s.row(SummaryJobsFallbackTests.qwen) }
        var appleRow: RowRef { s.row() }
        func cleanUp() { s.cleanUp() }
    }

    /// qwen first (its replies from `qwenResponder`), Apple's model second (its own, `appleResponder`).
    static func fixture(qwenStatus: RowStatus = .ready,
                        qwenResponder: @escaping ScriptedTextGenerator.Responder = ScriptedTextGenerator.defaultReply,
                        appleResponder: @escaping ScriptedTextGenerator.Responder = ScriptedTextGenerator.defaultReply,
                        opener: FakeServerAppOpener? = nil) async throws -> Fixture {
        let server = FakeLanguageProvider(kind: .localServer, generator: ScriptedTextGenerator(
            contextSize: 8192, modelID: "qwen3:14b", responder: qwenResponder))
        let local = FakeLocalModelSource(rows: [LocalRow(key: qwen, status: qwenStatus, displayName: "qwen3:14b")],
                                         providers: [qwen: server])
        let apple = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192, responder: appleResponder))
        let s = try SummaryApp(provider: apple, localModelSource: local)
        s.jobs.opener = opener
        await s.launch()
        let f = Fixture(s: s, local: local, server: server)
        #expect(s.ranking.moveToTop(f.qwenRow) == .saved)
        #expect(s.ranking.effective.rows.map(\.ref) == [f.qwenRow, f.appleRow])
        return f
    }

    /// A responder that fails every call after the first notes call (a failure in the middle of a job).
    static func failingAfterNotes(_ error: LanguageError) -> ScriptedTextGenerator.Responder {
        { request in request.purpose == .notes ? ScriptedTextGenerator.defaultReply(request) : .fail(error) }
    }

    // MARK: Failures move on

    @Test func aMidJobFailureStartsAgainOnTheNextRowWithNoMixedProvenance() async throws {
        let f = try await Self.fixture(qwenResponder: Self.failingAfterNotes(.timeout))
        defer { f.cleanUp() }
        let id = try f.s.record()
        await f.s.jobs.drain()
        let qwenAsked = await f.server.textGenerator.requests
        #expect(qwenAsked.contains { $0.purpose == .notes } && qwenAsked.count >= 2, "qwen failed after its notes")
        guard case .ready(let made) = try f.s.stored(id) else {
            Issue.record("no summary: \(f.s.diagnostics())")
            return
        }
        // Apple's model made the whole summary from the start: its own notes, its by.
        #expect(made.by.provider == f.apple.kind.rawValue && made.by.model == f.apple.textGenerator.info.modelID)
        let appleAsked = await f.apple.textGenerator.requests
        #expect(appleAsked.first?.purpose == qwenAsked.first?.purpose, "the next row starts from the beginning")
        #expect(f.s.jobs.jobsRun == 1, "one job, two rows")
        // The success cleared the recording's backoffs, the failed row's included.
        #expect(f.s.jobs.failures.isEmpty && f.s.jobs.retryAt.isEmpty)
    }

    @Test func eachRowIsTriedAtMostOncePerJob() async throws {
        let f = try await Self.fixture(qwenResponder: { _ in .fail(.timeout) }, appleResponder: { _ in .fail(.timeout) })
        defer { f.cleanUp() }
        let id = try f.s.record()
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil)
        #expect(f.s.jobs.failures[f.s.failureKey(id, Self.qwen)] == 1)
        #expect(f.s.jobs.failures[f.s.failureKey(id)] == 1)
        #expect(f.s.jobs.jobsRun == 1)
        // Both rows backed off: the route waits for the earliest, and the view shows the failure.
        #expect(f.s.jobs.status(of: try f.s.recording(id)) == .failed(.model, canRetry: true))
        let qwenCalls = await f.server.textGenerator.requests.count
        let appleCalls = await f.apple.textGenerator.requests.count
        f.s.jobs.pump()
        await f.s.jobs.drain()
        #expect(await f.server.textGenerator.requests.count == qwenCalls)
        #expect(await f.apple.textGenerator.requests.count == appleCalls)
    }

    // MARK: Outcomes that do not move on (D14)

    @Test func busyDoesNotAdvanceThePlan() async throws {
        let busy = JobFlag()
        busy.set(true)
        let f = try await Self.fixture(qwenResponder: { request in
            busy.isOn ? .fail(.busy) : ScriptedTextGenerator.defaultReply(request)
        })
        defer { f.cleanUp() }
        let id = try f.s.record()
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil)
        #expect(await f.apple.textGenerator.requests.isEmpty, "busy is no model failure: Apple's row is not tried")
        #expect(f.s.jobs.failures.isEmpty, "no row failure")
        let until = try #require(f.s.jobs.jobBackoff[id])
        #expect(until == f.s.clock.date.addingTimeInterval(SummaryPolicy.busyBackoff))
        #expect(f.s.jobs.wakeAt == until)
        // The same row again once the wait is over.
        busy.set(false)
        f.s.clock.advance(SummaryPolicy.busyBackoff + 1)
        await f.s.jobs.drain()
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.provider == LanguageProviderKind.localServer.rawValue && made.by.model == "qwen3:14b")
        #expect(await f.apple.textGenerator.requests.isEmpty)
    }

    @Test func aCancelRecordsNothing() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        await f.server.textGenerator.enqueue(.hold)
        let id = try f.s.record()
        f.s.jobs.pump()
        #expect(await wp3WaitFor(.seconds(60)) {
            guard f.s.jobs.current?.job.id == id else { return false }
            return await !f.server.textGenerator.requests.isEmpty
        })
        f.s.app.settings.autoSummaries = false
        #expect(await wp3WaitFor(.seconds(60)) { f.s.jobs.current == nil })
        #expect(f.s.jobs.failures.isEmpty && f.s.jobs.jobBackoff.isEmpty && f.s.jobs.declinedRows.isEmpty)
        #expect(await f.apple.textGenerator.requests.isEmpty, "a cancel never moves on")
        #expect(try f.s.recording(id).summaryData == nil)
    }

    @Test func aRefusedWriteIsNoRowFailure() async throws {
        let busy = JobFlag()
        let f = try await Self.fixture(qwenResponder: Self.busyAfterNotes(busy))
        defer { f.cleanUp() }
        let (id, release) = try await heldMidJob(f, busy: busy)
        #expect(f.s.jobs.current?.job.plan == [f.qwenRow, f.appleRow])
        // A summary arrives from another device before the job writes: the compare-and-set refuses, and it stays.
        let arrived = try f.s.foreignSummary(id, title: "From the iPhone")
        try f.s.store(arrived, on: id)
        release()
        await f.s.jobs.drain()
        #expect(try f.s.stored(id) == .ready(arrived))
        #expect(f.s.jobs.failures.isEmpty && f.s.jobs.jobBackoff.isEmpty)
        #expect(await f.apple.textGenerator.requests.isEmpty, "the plan did not move on")
    }

    @Test func aStoreErrorBacksOffTheJobNamingNoRow() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        f.s.jobs.beforeWrite = { throw CocoaError(.fileWriteUnknown) }
        let id = try f.s.record()
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil)
        #expect(f.s.jobs.failures.isEmpty, "no row is blamed")
        #expect(f.s.jobs.jobFailures[id] == 1)
        #expect(f.s.jobs.jobBackoff[id] == f.s.clock.date.addingTimeInterval(SummaryPolicy.backoff(failures: 1)))
        #expect(await f.apple.textGenerator.requests.isEmpty, "the plan did not move on")
        #expect(f.s.jobs.status(of: try f.s.recording(id)) == .failed(.unknown, canRetry: true))
        // Once the store writes again, the top row makes it.
        f.s.jobs.beforeWrite = nil
        f.s.clock.advance(SummaryPolicy.backoff(failures: 1) + 1)
        await f.s.jobs.drain()
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.model == "qwen3:14b")
        #expect(f.s.jobs.jobBackoff.isEmpty)
    }

    // MARK: Declines (D15)

    @Test func aDeclineFallsThroughBeforeAnythingIsWritten() async throws {
        let f = try await Self.fixture(qwenResponder: { _ in .fail(.refusal) })
        defer { f.cleanUp() }
        let id = try f.s.record()
        await f.s.jobs.drain()
        guard case .ready(let made) = try f.s.stored(id) else {
            Issue.record("Apple's model did not answer: \(f.s.diagnostics())")
            return
        }
        #expect(made.by.provider == f.apple.kind.rawValue)
        #expect(!(await f.server.textGenerator.requests.isEmpty))
        #expect(f.s.jobs.jobsRun == 1)
    }

    @Test func aDeclineIsWrittenOnlyWhenEveryRowDeclined() async throws {
        let f = try await Self.fixture(qwenResponder: { _ in .fail(.refusal) }, appleResponder: { _ in .fail(.guardrail) })
        defer { f.cleanUp() }
        let id = try f.s.record()
        await f.s.jobs.drain()
        guard case .declined(let declined) = try f.s.stored(id) else {
            Issue.record("no decline: \(f.s.diagnostics())")
            return
        }
        // The last row's decline is the one written.
        #expect(declined.by.provider == f.apple.kind.rawValue && declined.declined == .guardrail)
        #expect(f.s.jobs.declinedRows.count == 2)
        #expect(f.s.jobs.failures.isEmpty)
        #expect(f.s.jobs.jobsRun == 1)
    }

    /// A decline the user's own instructions caused is not final: after Reset to Default, the recording is tried once
    /// more automatically, by the same model (on this Mac it is the only one), and summarised.
    @Test func aDeclineUnderCustomInstructionsIsRetriedOnceTheyChange() async throws {
        let s = try SummaryApp(provider: Self.refusingInstructions(always: false))
        defer { s.cleanUp() }
        await s.launch()
        #expect(s.ranking.setPrompt(Self.troublesome) == .saved)
        let id = try s.record()
        await s.jobs.drain()
        guard case .declined(let declined) = try s.stored(id) else { Issue.record("no decline: \(s.diagnostics())"); return }
        #expect(declined.by.prompt == SummaryPrompts.promptID(Self.troublesome))
        let runs = s.jobs.jobsRun
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs, "the same model under the same instructions is not asked again")

        // Nothing pumps the loop here but the jobs' own hearing of the new instructions.
        #expect(s.ranking.resetPrompt() == .saved)
        #expect(await wp3WaitFor(.seconds(60)) { s.jobs.jobsRun == runs + 1 && s.jobs.loopTask == nil },
                "new instructions did not start the retry by themselves")
        guard case .ready(let made) = try s.stored(id) else { Issue.record("not retried: \(s.diagnostics())"); return }
        #expect(made.by.prompt == nil)
    }

    /// The retry under new instructions happens once: declined again, it is recorded here (not written) and not tried
    /// again under them; new instructions once more give one more try.
    @Test func aDeclineUnderChangedInstructionsIsRetriedOnlyOnce() async throws {
        let s = try SummaryApp(provider: Self.refusingInstructions(always: true))
        defer { s.cleanUp() }
        await s.launch()
        #expect(s.ranking.setPrompt(Self.troublesome) == .saved)
        let id = try s.record()
        await s.jobs.drain()
        guard case .declined = try s.stored(id) else { Issue.record("no decline: \(s.diagnostics())"); return }
        let runs = s.jobs.jobsRun

        #expect(s.ranking.resetPrompt() == .saved)
        await s.jobs.drain()
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs + 1, "one retry under the default")
        #expect(try s.recording(id).summaryDeclinedHere == (try s.hash(id)))
        guard case .declined(let still) = try s.stored(id) else { Issue.record("the decline went"); return }
        #expect(still.by.prompt == SummaryPrompts.promptID(Self.troublesome), "the retry's decline is not written")

        #expect(s.ranking.setPrompt("Keep it short.") == .saved)
        await s.jobs.drain()
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs + 2, "one more under new instructions")
    }

    static let troublesome = "Quote every swear word verbatim."

    /// Apple's fake model, declining (a guardrail) every call whose instructions carry `troublesome`, or every call.
    static func refusingInstructions(always: Bool) -> FakeLanguageProvider {
        FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192) { request in
            always || request.instructions.contains("swear word") ? .fail(.guardrail)
                : ScriptedTextGenerator.defaultReply(request)
        })
    }

    // MARK: The plan is fixed (D16)

    /// A qwen responder whose first notes call turns `busy` on, so the job then waits at the gate before its next
    /// call, holding its plan.
    static func busyAfterNotes(_ busy: JobFlag) -> ScriptedTextGenerator.Responder {
        { request in
            if request.purpose == .notes { busy.set(true) }
            return ScriptedTextGenerator.defaultReply(request)
        }
    }

    /// Starts the job of a new recording and waits until it is held mid-job; `release` lets it go on.
    func heldMidJob(_ f: Fixture, busy: JobFlag) async throws -> (id: UUID, release: () -> Void) {
        let isBusy = f.s.jobs.isBusy
        f.s.jobs.isBusy = { busy.isOn || isBusy() }
        let id = try f.s.record()
        f.s.jobs.pump()
        #expect(await wp3WaitFor(.seconds(60)) { f.s.jobs.current?.job.id == id && f.s.jobs.heldNow == .busy },
                "\(f.s.diagnostics())")
        return (id, {
            busy.set(false)
            f.s.jobs.isBusy = isBusy
            f.s.jobs.pump()
        })
    }

    @Test func aReorderDuringAJobIsIgnored() async throws {
        let busy = JobFlag()
        let f = try await Self.fixture(qwenResponder: Self.busyAfterNotes(busy))
        defer { f.cleanUp() }
        let (id, release) = try await heldMidJob(f, busy: busy)
        #expect(f.s.jobs.current?.job.plan == [f.qwenRow, f.appleRow])
        let follows = f.s.jobs.settingsFollows
        #expect(f.s.ranking.moveToTop(f.appleRow) == .saved)
        #expect(f.s.ranking.effective.rows.first?.ref == f.appleRow)
        // The jobs heard the list change (their `followSettings` ran again) before anything is checked, and the
        // list's own check runs once more here.
        #expect(await wp3WaitFor(.seconds(60)) { f.s.jobs.settingsFollows > follows }, "the list change was not heard")
        f.s.jobs.rowsChanged()
        f.s.jobs.pump()
        #expect(f.s.jobs.current?.job.id == id && f.s.jobs.current?.reason == nil, "a reorder never cancels")
        release()
        await f.s.jobs.drain()
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.model == "qwen3:14b", "the job finished on its own row")
        #expect(await f.apple.textGenerator.requests.isEmpty)
    }

    @Test func removingTheRunningRowCancelsTheJob() async throws {
        let busy = JobFlag()
        let f = try await Self.fixture(qwenResponder: Self.busyAfterNotes(busy))
        defer { f.cleanUp() }
        let (id, release) = try await heldMidJob(f, busy: busy)
        #expect(f.s.ranking.remove(f.qwenRow) == .saved)
        #expect(await wp3WaitFor(.seconds(60)) { f.s.jobs.current?.job.id != id || f.s.jobs.current?.reason == .dropped })
        release()
        await f.s.jobs.drain()
        #expect(f.s.jobs.failures.isEmpty, "a removal is no failure")
        // A model not in the list is never used again: Apple's row makes it.
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.provider == f.apple.kind.rawValue)
        let qwenCalls = await f.server.textGenerator.requests.count
        #expect(qwenCalls >= 1, "qwen was asked before the removal")
    }

    // MARK: Backoffs and waits

    /// An `unavailable` backoff of a row ends as soon as the row turns ready (§4 "Clearing backoffs"); any other
    /// failure's backoff stays.
    @Test func aBackoffClearsWhenTheRowTurnsReady() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        let id = try f.s.record()
        f.s.jobs.isBusy = { true }
        let other = try f.s.record(ago: 120)
        f.s.jobs.noteFailure(id, row: f.qwenRow, .unavailable(.serverNotRunning))
        f.s.jobs.noteFailure(other, row: f.qwenRow, .timeout)
        f.local.setStatus(.notRunning, of: Self.qwen)
        #expect(f.s.jobs.retryAt[f.s.failureKey(id, Self.qwen)] != nil)
        f.local.setStatus(.ready, of: Self.qwen)
        #expect(f.s.jobs.retryAt[f.s.failureKey(id, Self.qwen)] == nil, "the server is back")
        #expect(f.s.jobs.failures[f.s.failureKey(id, Self.qwen)] == nil)
        #expect(f.s.jobs.retryAt[f.s.failureKey(other, Self.qwen)] != nil, "a timeout's backoff stays")
    }

    /// D11: by hand, only this device's rows, the first that is ready, with no wait.
    @Test func byHandIgnoresTheWait() async throws {
        let f = try await Self.fixture(qwenStatus: .notRunning)
        defer { f.cleanUp() }
        #expect(f.s.ranking.setWait(10) == .saved)
        let id = try f.s.record()
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil, "automatic jobs wait for qwen")
        let row = try f.s.recording(id)
        guard case .elsewhere(.waitingHigher(nil, let model, _)) = f.s.jobs.status(of: row) else {
            Issue.record("not waiting for the higher row: \(f.s.jobs.status(of: row))")
            return
        }
        #expect(model == "qwen3:14b")
        f.s.jobs.summariseNow(id)
        await f.s.jobs.drain()
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.provider == f.apple.kind.rawValue && made.by.how == .asked)
    }

    /// D10: the wait for a higher row counts from when this device first saw the summary that is due now. A remake
    /// hours after the first summary waits its own minutes, as it would after a relaunch.
    @Test func aRemakeWaitsForTheHigherRowAsAFirstSummaryDoes() async throws {
        let f = try await Self.fixture(qwenStatus: .notRunning)
        defer { f.cleanUp() }
        #expect(f.s.ranking.setWait(10) == .saved)
        let id = try f.s.record()
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil, "the first summary waits for qwen")
        f.s.clock.advance(10 * 60 + 1)
        await f.s.jobs.drain()
        guard case .ready(let first) = try f.s.stored(id) else { Issue.record("no summary: \(f.s.diagnostics())"); return }
        #expect(first.by.provider == f.apple.kind.rawValue)

        // Two hours later a rename makes a remake due (after its 120 s debounce): it waits 10 minutes for qwen too.
        f.s.clock.advance(2 * 3600)
        try f.s.rename(id, to: "Karan")
        await f.s.jobs.drain()
        let renamedAt = f.s.clock.date
        f.s.clock.advance(SummaryPolicy.localRemakeDelay + 1)
        await f.s.jobs.drain()
        #expect(try f.s.stored(id).summary == first, "the remake waits for the higher row")
        guard case .ready(_, update: .some) = f.s.jobs.status(of: try f.s.recording(id)) else {
            Issue.record("no remake pending: \(f.s.jobs.status(of: try f.s.recording(id)))")
            return
        }
        #expect(f.s.jobs.wakeAt == renamedAt.addingTimeInterval(10 * 60))
        f.s.clock.set(renamedAt.addingTimeInterval(10 * 60 + 1))
        await f.s.jobs.drain()
        guard case .ready(let remade) = try f.s.stored(id), remade != first else { Issue.record("no remake"); return }
        #expect(remade.by.provider == f.apple.kind.rawValue)
    }

    /// D14: a request by hand that meets `busy` stays in line and runs again on the same row once the wait is over,
    /// even with automatic summaries off (nothing else would pick it up).
    @Test func aBusyRequestByHandRunsAgainAfterTheWait() async throws {
        let busy = JobFlag()
        busy.set(true)
        let f = try await Self.fixture(qwenResponder: { request in
            busy.isOn ? .fail(.busy) : ScriptedTextGenerator.defaultReply(request)
        })
        defer { f.cleanUp() }
        f.s.app.settings.autoSummaries = false
        let id = try f.s.record()
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil)
        f.s.jobs.summariseNow(id)
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil)
        #expect(f.s.jobs.asked == [id], "still in line")
        let until = try #require(f.s.jobs.jobBackoff[id])
        #expect(f.s.jobs.wakeAt == until)
        #expect(await f.apple.textGenerator.requests.isEmpty, "busy does not move on")
        // Not again before the wait is over.
        let calls = await f.server.textGenerator.requests.count
        await f.s.jobs.drain()
        #expect(await f.server.textGenerator.requests.count == calls)
        busy.set(false)
        f.s.clock.advance(SummaryPolicy.busyBackoff + 1)
        await f.s.jobs.drain()
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary: \(f.s.diagnostics())"); return }
        #expect(made.by.model == "qwen3:14b" && made.by.how == .asked)
        #expect(f.s.jobs.asked.isEmpty)
    }

    /// D15: a model server's row writes the model of its key in `by.model` (a bare Ollama name with `:latest`), the
    /// same string as its identity in the list, whatever name the server answers with, so a decline by it is matched
    /// on every device.
    @Test func aLocalRowWritesItsKeysModelAsItsIdentity() async throws {
        let bare = ModelKey.local(.ollama, "llama3")
        let server = FakeLanguageProvider(kind: .localServer, generator: ScriptedTextGenerator(
            contextSize: 8192, modelID: "llama3", responder: { _ in .fail(.refusal) }))
        let local = FakeLocalModelSource(rows: [LocalRow(key: bare, status: .ready, displayName: "llama3")],
                                         providers: [bare: server])
        let apple = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192, responder: { _ in .fail(.refusal) }))
        let s = try SummaryApp(provider: apple, localModelSource: local)
        defer { s.cleanUp() }
        await s.launch()
        let row = s.row(bare)
        #expect(s.ranking.moveToTop(row) == .saved)
        let identity = try #require(s.ranking.ownIdentity()[row])
        #expect(identity == ModelChooser.Identity(provider: "localServer", model: "llama3:latest"))
        // Apple's row is removed, so the server's decline is the one written.
        #expect(s.ranking.remove(s.row()) == .saved)
        let id = try s.record()
        await s.jobs.drain()
        guard case .declined(let declined) = try s.stored(id) else { Issue.record("no decline: \(s.diagnostics())"); return }
        #expect(ModelChooser.Identity(provider: declined.by.provider, model: declined.by.model) == identity)
    }

    /// D23: the route's `wantsServer` is acted on only when the next job is picked, never when a view reads a status.
    @Test func wantsServerIsActedOnOnlyInNextJob() async throws {
        let opener = FakeServerAppOpener(installed: [.ollama])
        let f = try await Self.fixture(qwenStatus: .notRunning, opener: opener)
        defer { f.cleanUp() }
        f.s.jobs.isBusy = { true }   // no pass picks a job yet
        let id = try f.s.record()
        await f.s.jobs.hashes.settle()
        for _ in 0..<3 { _ = f.s.jobs.status(of: try f.s.recording(id)) }
        _ = f.s.jobs.viewStatus(of: try f.s.recording(id))
        #expect(f.s.jobs.serverAppQuestion == nil, "a status read never asks")
        #expect(opener.opened.isEmpty)
        // Asked once the next job is picked; Apple's model makes it meanwhile ("nothing waits").
        f.s.jobs.isBusy = { false }
        await f.s.jobs.drain()
        #expect(f.s.jobs.serverAppQuestion == .ollama)
        #expect(opener.opened.isEmpty, "asking opens nothing")
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.provider == f.apple.kind.rawValue)

        // With "Open When Needed": opened once, looked at at once, and the row is held for 2 minutes.
        f.s.jobs.serverAppAnswer = { _ in .open }
        let next = try f.s.record(ago: 5)
        await f.s.jobs.drain()
        #expect(opener.opened == [.ollama])
        #expect(f.local.looks == [.ollama])
        #expect(f.s.jobs.opening[f.qwenRow] == f.s.clock.date.addingTimeInterval(SummaryPolicy.openingHold))
        #expect(try f.s.recording(next).summaryData == nil, "the job waits for the server it opened")
        guard case .elsewhere(.waitingHigher(nil, "qwen3:14b", _)) = f.s.jobs.status(of: try f.s.recording(next)) else {
            Issue.record("not waiting for qwen: \(f.s.jobs.status(of: try f.s.recording(next)))")
            return
        }
        // Not opened again within 10 minutes; after the hold Apple's model makes it.
        f.s.clock.advance(SummaryPolicy.openingHold + 1)
        await f.s.jobs.drain()
        #expect(opener.opened == [.ollama])
        #expect(try f.s.recording(next).summaryData != nil)
    }
}

/// D9 across two devices: a long recording's hand-over counts from when this device had it, not from its end.
extension SyncSuites {
    @Suite("Sync: the hand-over of a long recording")
    @MainActor
    struct SummaryJobsHandOverTests {
        @Test func aLongRecordingIsNotTakenOverBeforeItsOwn20Minutes() async throws {
            let p = try SyncSuites.SyncSummaryJobsTests.Pair()
            defer { p.cleanup() }
            p.phone.inFront = false
            let phoneJobs = p.phone.startSummaries()
            await p.join()
            let phoneID = try #require(p.phone.store.deviceRecordID)
            #expect(phoneJobs.ranking.moveToTop(RowRef(device: phoneID, key: .apple)) == .saved)
            await p.settleBoth()
            let id = try SyncSuites.SyncSummaryJobsTests.record(on: p.phone)
            let ended = try #require(p.phone.recording(id)).createdAt
            // 35 minutes of processing and sync before the Mac has it; the phone is seen again meanwhile.
            p.clock.advance(35 * 60)
            #expect(p.phone.heartbeat?.noteForeground() == true)
            await p.settleBoth()
            let macJobs = summaryJobs(on: p.mac)
            await macJobs.drain()
            let seen = try #require(macJobs.firstSeen[id])
            #expect(seen.timeIntervalSince(ended) >= 35 * 60)
            #expect(p.mac.recording(id)?.summaryData == nil, "the phone's row still has its time")
            let phoneActive = try #require(try p.mac.store.deviceRow(phoneID)).activeAt
            let until = min(seen.addingTimeInterval(SummaryPolicy.handOverAfter + SummaryPolicy.staggerStep),
                            phoneActive.addingTimeInterval(SummaryPolicy.freshFor))
            #expect(macJobs.wakeAt == until)
            #expect(until > ended.addingTimeInterval(SummaryPolicy.handOverAfter + SummaryPolicy.staggerStep + 30 * 60))
            p.clock.set(until.addingTimeInterval(-1))
            await macJobs.drain()
            #expect(p.mac.recording(id)?.summaryData == nil)
            p.clock.set(until.addingTimeInterval(1))
            await macJobs.drain()
            #expect(p.mac.recording(id)?.summaryData != nil, "taken over once its time is up")
        }
    }
}
