import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// "Summarise again with" (Liam, 2026-12-11; `summaries-engine.md`): a request by hand pinned to one of this device's
/// rows runs on that row only, with a plan of that one row, and never falls back to another model; a pinned row that
/// is not ready when the job is picked runs nothing and says so; a request without a pin is unchanged (D11: this
/// device's ready rows in list order). The Mac of `SummaryJobsFallbackTests`: qwen (a model server's row) at the top,
/// Apple's model below it, automatic summaries off so only the requests by hand run.
@Suite("Summary jobs: Summarise again with", .serialized)
@MainActor
struct SummaryJobsPinTests {
    static let qwen = SummaryJobsFallbackTests.qwen

    static func fixture(qwenStatus: RowStatus = .ready,
                        qwenResponder: @escaping ScriptedTextGenerator.Responder = ScriptedTextGenerator.defaultReply,
                        appleResponder: @escaping ScriptedTextGenerator.Responder = ScriptedTextGenerator.defaultReply)
        async throws -> SummaryJobsFallbackTests.Fixture {
        let f = try await SummaryJobsFallbackTests.fixture(qwenStatus: qwenStatus, qwenResponder: qwenResponder,
                                                           appleResponder: appleResponder)
        f.s.app.settings.autoSummaries = false
        return f
    }

    static func isApple(_ by: RecordingSummary.Provenance, _ f: SummaryJobsFallbackTests.Fixture) -> Bool {
        by.provider == f.apple.kind.rawValue && by.model == f.apple.textGenerator.info.modelID
    }

    // MARK: Pinned

    /// The chosen row makes it, though a row above it is ready: its plan is that one row.
    @Test func aPinnedRequestRunsOnTheChosenRowOnly() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        let id = try f.s.record()
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil, "automatic summaries are off")
        f.s.jobs.summariseNow(id, with: f.appleRow)
        #expect(f.s.jobs.pinned[id] == f.appleRow)
        await f.s.jobs.drain()
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary: \(f.s.diagnostics())"); return }
        #expect(Self.isApple(made.by, f) && made.by.how == .asked)
        #expect(await f.server.textGenerator.requests.isEmpty, "qwen, above it, is never asked")
        #expect(f.s.jobs.asked.isEmpty && f.s.jobs.pinned.isEmpty && f.s.jobs.pinMissed.isEmpty)
    }

    /// A pinned row that fails ends the job: no other model is used, and the failure shows as for any row.
    @Test func aPinnedRowThatFailsNeverFallsToAnotherModel() async throws {
        let f = try await Self.fixture(qwenResponder: SummaryJobsFallbackTests.failingAfterNotes(.timeout))
        defer { f.cleanUp() }
        let id = try f.s.record()
        f.s.jobs.summariseNow(id, with: f.qwenRow)
        await f.s.jobs.drain()
        #expect(await !f.server.textGenerator.requests.isEmpty, "qwen ran")
        #expect(await f.apple.textGenerator.requests.isEmpty, "Apple's model, though ready, is never used")
        #expect(try f.s.recording(id).summaryData == nil)
        #expect(f.s.jobs.failures[f.s.failureKey(id, Self.qwen)] == 1)
        #expect(f.s.jobs.failures[f.s.failureKey(id)] == nil, "no try on Apple's row")
        #expect(f.s.jobs.jobsRun == 1)
    }

    /// The chosen row is not ready when the job is picked: nothing runs on any other model, the request leaves the
    /// line, and the section names the model with Try again for that row.
    @Test func aPinnedRowThatIsNotReadyRunsNothingAndSaysSo() async throws {
        let f = try await Self.fixture(qwenStatus: .notRunning)
        defer { f.cleanUp() }
        let id = try f.s.record()
        f.s.jobs.summariseNow(id, with: f.qwenRow)
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil)
        #expect(await f.apple.textGenerator.requests.isEmpty, "never Apple's model in its place")
        #expect(await f.server.textGenerator.requests.isEmpty)
        #expect(f.s.jobs.jobsRun == 0)
        #expect(f.s.jobs.asked.isEmpty && f.s.jobs.pinned.isEmpty)
        let miss = try #require(f.s.jobs.pinMissed[id])
        #expect(miss == SummaryPinMiss(row: f.qwenRow, model: "qwen3:14b", over: nil))
        let status = try #require(f.s.jobs.viewStatus(of: try f.s.recording(id)))
        let model = try #require(SummarySectionModel.make(status: status, copy: DeviceCopy(platform: .mac),
                                                          selfDeviceID: f.s.jobs.deviceID, now: f.s.clock.date,
                                                          pinMiss: miss))
        #expect(model.status?.text == "qwen3:14b isn't ready. Pick another model or try again.")
        #expect(model.retryRow == f.qwenRow)

        // Try again once the server answers: the same row.
        f.local.setStatus(.ready, of: Self.qwen)
        f.s.jobs.summariseNow(id, with: model.retryRow)
        #expect(f.s.jobs.pinMissed[id] == nil, "a new request clears the line")
        await f.s.jobs.drain()
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary: \(f.s.diagnostics())"); return }
        #expect(made.by.model == "qwen3:14b" && made.by.provider == LanguageProviderKind.localServer.rawValue)
    }

    /// Over a ready summary, a chosen model that is not ready keeps the summary and names the model under it; a
    /// summary written afterwards clears the line.
    @Test func aPinnedRowNotReadyKeepsTheSummaryItWasAskedOver() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        let id = try f.s.record()
        f.s.jobs.summariseNow(id)
        await f.s.jobs.drain()
        guard case .ready(let first) = try f.s.stored(id) else { Issue.record("no summary: \(f.s.diagnostics())"); return }
        #expect(first.by.model == "qwen3:14b")

        f.local.setStatus(.notRunning, of: Self.qwen)
        f.s.jobs.summariseNow(id, with: f.qwenRow)
        await f.s.jobs.drain()
        #expect(try f.s.stored(id) == .ready(first), "the summary stays")
        #expect(f.s.jobs.pinMissed[id]?.over == first.by)

        // Summarise again with Apple's model: written, and the line goes.
        f.s.jobs.summariseNow(id, with: f.appleRow)
        await f.s.jobs.drain()
        guard case .ready(let second) = try f.s.stored(id) else { Issue.record("no remake"); return }
        #expect(Self.isApple(second.by, f))
        #expect(f.s.jobs.pinMissed[id] == nil)
    }

    /// A row of another device, or a removed one, is never run here: it reads as not ready.
    @Test func onlyThisDevicesRowsCanBePinned() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        let id = try f.s.record()
        let elsewhere = RowRef(device: UUID(), key: .apple)
        f.s.jobs.summariseNow(id, with: elsewhere)
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil)
        #expect(f.s.jobs.pinMissed[id]?.row == elsewhere)
        #expect(await f.apple.textGenerator.requests.isEmpty)
        #expect(await f.server.textGenerator.requests.isEmpty)
    }

    // MARK: Review fixes (2026-12-11)

    /// Try again after a pinned run that failed asks for the same model again (`lastPinned`), never the list's top.
    @Test func tryAgainAfterAPinnedFailureAsksForTheSameModel() async throws {
        let f = try await Self.fixture(appleResponder: { _ in .fail(.timeout) })
        defer { f.cleanUp() }
        let id = try f.s.record()
        f.s.jobs.summariseNow(id, with: f.appleRow)
        await f.s.jobs.drain()
        #expect(try f.s.recording(id).summaryData == nil)
        #expect(f.s.jobs.lastPinned[id] == f.appleRow, "kept after the job ended")
        let model = try #require(SummarySectionModel.make(status: .failed(.model, canRetry: true),
                                                          copy: DeviceCopy(platform: .mac), selfDeviceID: f.s.jobs.deviceID,
                                                          now: f.s.clock.date, lastPin: f.s.jobs.lastPinned[id]))
        #expect(model.retryRow == f.appleRow)
        let appleCalls = await f.apple.textGenerator.requests.count
        f.s.jobs.summariseNow(id, with: model.retryRow)
        await f.s.jobs.drain()
        #expect(await f.apple.textGenerator.requests.count > appleCalls, "Apple's model again")
        #expect(await f.server.textGenerator.requests.isEmpty, "qwen, the list's top, never")
    }

    /// An automatic job that starts for the recording replaces a missed model's line and forgets the chosen model, so
    /// its own failure shows (and Try again uses the list).
    @Test func anAutomaticJobReplacesAMissedModelsLine() async throws {
        let f = try await Self.fixture(qwenStatus: .notRunning, appleResponder: { _ in .fail(.timeout) })
        defer { f.cleanUp() }
        let id = try f.s.record()
        f.s.jobs.summariseNow(id, with: f.qwenRow)
        await f.s.jobs.drain()
        #expect(f.s.jobs.pinMissed[id] != nil && f.s.jobs.lastPinned[id] == f.qwenRow)
        f.s.app.settings.autoSummaries = true
        await f.s.jobs.drain()
        #expect(f.s.jobs.failures[f.s.failureKey(id)] == 1, "the automatic job ran on Apple's row and failed")
        #expect(f.s.jobs.pinMissed[id] == nil)
        #expect(f.s.jobs.lastPinned[id] == nil)
    }

    /// Holds the next request by hand at its first gate (`.critical` heat) until `release`.
    func heldByHand(_ f: SummaryJobsFallbackTests.Fixture, _ id: UUID, with row: RowRef)
        async -> () -> Void {
        f.s.conditions.thermal = .critical
        f.s.jobs.summariseNow(id, with: row)
        #expect(await wp3WaitFor(.seconds(600)) { f.s.jobs.current?.job.id == id && f.s.jobs.heldNow == .hot },
                "\(f.s.diagnostics())")
        return {
            f.s.conditions.thermal = .nominal
            f.s.conditions.changed()
        }
    }

    /// A request made while a request by hand for the same recording runs stays in line, with its own model, and runs
    /// after it.
    @Test func aRequestMadeWhileOneRunsStaysQueuedWithItsModel() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        let id = try f.s.record()
        let release = await heldByHand(f, id, with: f.qwenRow)
        f.s.jobs.summariseNow(id, with: f.appleRow)
        release()
        #expect(await wp3WaitFor(.seconds(120)) {
            guard case .ready(let s)? = try? f.s.stored(id) else { return false }
            return Self.isApple(s.by, f)
        }, "\(f.s.diagnostics())")
        await f.s.jobs.drain()
        #expect(await !f.server.textGenerator.requests.isEmpty, "the first request ran on qwen")
        #expect(f.s.jobs.jobsRun == 2)
        #expect(f.s.jobs.asked.isEmpty && f.s.jobs.pinned.isEmpty)
    }

    /// The chosen row removed from the list while its job runs: the job is dropped, no other model is used, and the
    /// section names the model.
    @Test func aPinnedRowRemovedMidJobSaysSo() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        let id = try f.s.record()
        let release = await heldByHand(f, id, with: f.qwenRow)
        #expect(f.s.ranking.remove(f.qwenRow) == .saved)
        #expect(await wp3WaitFor(.seconds(60)) { f.s.jobs.current == nil }, "\(f.s.diagnostics())")
        release()
        await f.s.jobs.drain()
        #expect(f.s.jobs.pinMissed[id] == SummaryPinMiss(row: f.qwenRow, model: "qwen3:14b", over: nil))
        #expect(await f.apple.textGenerator.requests.isEmpty)
        #expect(try f.s.recording(id).summaryData == nil)
    }

    // MARK: Unpinned (D11, unchanged)

    /// Without a pin, the first ready row of this device makes it, and a failure moves on down the plan.
    @Test func anUnpinnedRequestByHandIsUnchanged() async throws {
        let f = try await Self.fixture(qwenResponder: SummaryJobsFallbackTests.failingAfterNotes(.timeout))
        defer { f.cleanUp() }
        let id = try f.s.record()
        f.s.jobs.summariseNow(id)
        #expect(f.s.jobs.pinned[id] == nil)
        await f.s.jobs.drain()
        #expect(await !f.server.textGenerator.requests.isEmpty, "qwen, the top row, ran first")
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary: \(f.s.diagnostics())"); return }
        #expect(Self.isApple(made.by, f) && made.by.how == .asked, "then the next row, as before")
        #expect(f.s.jobs.pinMissed.isEmpty)
    }

    /// A later request replaces an earlier one's pin (or lack of one) before it runs.
    @Test func aLaterRequestReplacesThePin() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        let id = try f.s.record()
        f.s.jobs.summariseNow(id, with: f.appleRow)
        f.s.jobs.summariseNow(id)
        #expect(f.s.jobs.asked == [id] && f.s.jobs.pinned[id] == nil)
        await f.s.jobs.drain()
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.model == "qwen3:14b", "the list's order: qwen first")
    }

    // MARK: What the views offer

    @Test func theMenuOffersThisMacsReadyModelsAndChecksTheOneThatMadeIt() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        let id = try f.s.record()
        f.s.jobs.summariseNow(id)
        await f.s.jobs.drain()
        let status = f.s.jobs.viewStatus(of: try f.s.recording(id))
        let menu = f.s.jobs.modelMenu(status: status)
        #expect(menu.items.map(\.row) == [f.qwenRow, f.appleRow])
        #expect(menu.items.map(\.title) == ["qwen3:14b", "Apple's model"])
        #expect(menu.items.map(\.isCurrent) == [true, false])
        #expect(menu.moreMenu == .submenu)

        // The server stops: only Apple's model is offered, as one plain item in ⋯.
        f.local.setStatus(.notRunning, of: Self.qwen)
        f.s.ranking.refresh()
        #expect(f.s.jobs.readyOwnRows().map(\.ref) == [f.appleRow])
        let one = f.s.jobs.modelMenu(status: f.s.jobs.viewStatus(of: try f.s.recording(id)))
        #expect(one.items.map(\.row) == [f.appleRow] && one.moreMenu == .single && one.showsMenu)
    }
}
