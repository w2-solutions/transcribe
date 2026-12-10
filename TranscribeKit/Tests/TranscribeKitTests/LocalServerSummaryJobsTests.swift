import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Summary jobs on a Mac with a model server's row in its list (`model-providers.md`), over `FakeLocalModelSource` (no
/// network): the first row of this Mac that is ready makes the summary, and the summary says which; a row whose server
/// is not running is passed over at once, and with no other row the recording says why.
@Suite("Summary jobs on a local server", .serialized)
@MainActor
struct LocalServerSummaryJobsTests {
    static let qwen = ModelKey.local(.ollama, "qwen3:14b")

    static func source(_ status: RowStatus) -> FakeLocalModelSource {
        FakeLocalModelSource(rows: [LocalRow(key: qwen, status: status, displayName: "qwen3:14b", contextSize: 8192)])
    }

    /// Puts this Mac's qwen row at the top of the list (new rows land at the bottom, D5).
    static func qwenFirst(_ s: SummaryApp) throws {
        let ranking = try #require(s.app.ranking)
        let row = RowRef(device: ranking.selfID, key: qwen)
        #expect(ranking.moveToTop(row) == .saved)
        #expect(ranking.effective.rows.first?.ref == row)
    }

    @Test func anAutomaticJobRunsOnTheLocalServerAndRecordsIt() async throws {
        let onDevice = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        let local = Self.source(.ready)
        let s = try SummaryApp(provider: onDevice, localModelSource: local)
        defer { s.cleanUp() }
        await s.launch()
        try Self.qwenFirst(s)
        #expect(s.jobs.localCapability == .ready, "\(s.diagnostics())")
        let id = try s.record()
        await s.jobs.drain()
        guard case .ready(let summary) = try s.stored(id) else {
            Issue.record("no ready summary: \(s.diagnostics())")
            return
        }
        let server = try #require(local.fakeProvider(for: Self.qwen))
        #expect(summary.by.provider == LanguageProviderKind.localServer.rawValue)
        #expect(summary.by.model == "qwen3:14b")
        #expect(summary.by.how == .auto)
        #expect(await server.textGenerator.requests.count > 0)
        #expect(await onDevice.textGenerator.requests.isEmpty, "the on-device model was not used")
    }

    /// Apple's model is the top row: the model server below it is never asked.
    @Test func theTopReadyRowMakesIt() async throws {
        let onDevice = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        let local = Self.source(.ready)
        let s = try SummaryApp(provider: onDevice, localModelSource: local)
        defer { s.cleanUp() }
        await s.launch()
        #expect(s.app.ranking?.effective.rows.map(\.ref.key) == [.apple, Self.qwen], "new rows land below Apple's")
        let id = try s.record()
        await s.jobs.drain()
        guard case .ready(let summary) = try s.stored(id) else {
            Issue.record("no ready summary: \(s.diagnostics())")
            return
        }
        #expect(summary.by.provider == onDevice.kind.rawValue)
        #expect(await local.fakeProvider(for: Self.qwen)?.textGenerator.requests.isEmpty == true)
    }

    /// With no other row, automatic jobs wait while the server is not running, and the recording says why; once it is
    /// ready they run on it.
    @Test func jobsWaitWhileTheServerIsNotRunning() async throws {
        // A Mac that can't run Apple's model has no Apple row.
        let onDevice = FakeLanguageProvider(availability: .unavailable(.deviceNotEligible),
                                            generator: ScriptedTextGenerator(contextSize: 8192))
        let local = Self.source(.notRunning)
        let s = try SummaryApp(provider: onDevice, localModelSource: local)
        defer { s.cleanUp() }
        await s.launch()
        #expect(s.app.ranking?.effective.rows.map(\.ref.key) == [Self.qwen])
        #expect(s.jobs.localCapability == .unsupported)
        let id = try s.record()
        await s.jobs.drain()
        #expect(try s.recording(id).summaryData == nil)
        let server = try #require(local.fakeProvider(for: Self.qwen))
        #expect(await server.textGenerator.requests.isEmpty)
        // The recording says why: the server, not that this Mac cannot make summaries.
        #expect(s.jobs.status(of: try s.recording(id)) == .notHere(.serverNotRunning), "\(s.diagnostics())")
        local.setStatus(.notDownloaded, of: Self.qwen)
        #expect(await wp3WaitFor(.seconds(10)) {
            (try? s.jobs.status(of: s.recording(id))) == .notHere(.modelNotDownloaded)
        })
        local.setStatus(.ready, of: Self.qwen)
        #expect(await wp3WaitFor(.seconds(10)) { s.jobs.localCapability == .ready }, "\(s.diagnostics())")
        await s.jobs.drain()
        #expect(await wp3WaitFor(.seconds(10)) { (try? s.recording(id).summaryData) != nil }, "\(s.diagnostics())")
        guard case .ready(let summary) = try s.stored(id) else { Issue.record("no ready summary"); return }
        #expect(summary.by.provider == "localServer")
        #expect(summary.by.model == "qwen3:14b")
        guard case .ready = s.jobs.status(of: try s.recording(id)) else {
            Issue.record("not a made summary: \(s.jobs.status(of: try s.recording(id)))")
            return
        }
    }

    /// A top row whose server is not running is passed over at once: Apple's model below it makes the summary (with no
    /// custom wait), and the server's state is not the recording's reason.
    @Test func aServerThatIsDownIsPassedOver() async throws {
        let onDevice = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        let local = Self.source(.ready)
        let s = try SummaryApp(provider: onDevice, localModelSource: local)
        defer { s.cleanUp() }
        await s.launch()
        try Self.qwenFirst(s)
        local.setStatus(.notRunning, of: Self.qwen)
        let id = try s.record()
        await s.jobs.drain()
        guard case .ready(let summary) = try s.stored(id) else {
            Issue.record("no ready summary: \(s.diagnostics())")
            return
        }
        #expect(summary.by.provider == onDevice.kind.rawValue)
        #expect(await local.fakeProvider(for: Self.qwen)?.textGenerator.requests.isEmpty == true)
    }

    /// Only a model server that is down at the top of this Mac's rows fills the reason: with Apple's model on top and
    /// not ready, or a server that is not set up, the recording reads as before.
    @Test func onlyAServerThatIsDownFillsTheReason() async throws {
        let onDevice = FakeLanguageProvider(availability: .unavailable(.appleIntelligenceOff),
                                            generator: ScriptedTextGenerator(contextSize: 8192))
        let local = Self.source(.notRunning)
        let s = try SummaryApp(provider: onDevice, localModelSource: local)
        defer { s.cleanUp() }
        await s.launch()
        let id = try s.record()
        await s.jobs.drain()
        // Apple's row is on top: Apple Intelligence being off is the reason, not the server.
        #expect(s.app.ranking?.effective.rows.first?.ref.key == .apple)
        #expect(s.jobs.status(of: try s.recording(id)) == .notHere(.appleIntelligenceOff), "\(s.diagnostics())")
        try Self.qwenFirst(s)
        #expect(s.jobs.status(of: try s.recording(id)) == .notHere(.serverNotRunning))
        // A server row in another state (not set up) is no server reason.
        local.setStatus(.unavailable, of: Self.qwen)
        let other = s.jobs.status(of: try s.recording(id))
        #expect(other != .notHere(.serverNotRunning) && other != .notHere(.modelNotDownloaded), "\(other)")
    }
}
