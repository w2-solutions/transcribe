import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Summary jobs on a Mac that chose a model server on this Mac (`model-providers.md`): with the local server's
/// provider ready, an automatic job runs on it, and the summary says so.
@Suite("Summary jobs on a local server", .serialized)
@MainActor
struct LocalServerSummaryJobsTests {
    @Test func anAutomaticJobRunsOnTheLocalServerAndRecordsIt() async throws {
        let local = FakeLanguageProvider(kind: .localServer, generator: ScriptedTextGenerator(contextSize: 8192))
        let onDevice = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        let s = try SummaryApp(provider: onDevice, arguments: [LaunchConfig.argShowModelProviders],
                               localServerFactory: { _, _ in local })
        defer { s.cleanUp() }
        let providers = try #require(s.app.providers)
        #expect(providers.showsChoice)
        s.app.settings.localModelURL = "http://127.0.0.1:11434"
        s.app.settings.localModelName = "qwen3:14b"
        s.app.settings.languageProvider = .localServer
        await s.launch()
        #expect(await wp3WaitFor(.seconds(10)) { providers.chosenKind == .localServer && providers.current === local })
        s.jobs.refreshCapability(force: true)
        #expect(s.jobs.localCapability == .ready, "\(s.diagnostics())")
        let id = try s.record()
        await s.jobs.drain()
        guard case .ready(let summary) = try s.stored(id) else {
            Issue.record("no ready summary: \(s.diagnostics())")
            return
        }
        #expect(summary.by.provider == LanguageProviderKind.localServer.rawValue)
        #expect(summary.by.model == local.textGenerator.info.modelID)
        #expect(summary.by.how == .auto)
        #expect(await local.textGenerator.requests.count > 0)
        #expect(await onDevice.textGenerator.requests.isEmpty, "the on-device model was not used")
    }

    /// While the server is not running, automatic jobs wait; once it is ready they run.
    @Test func jobsWaitWhileTheServerIsNotRunning() async throws {
        let local = FakeLanguageProvider(kind: .localServer, availability: .unavailable(.serverNotRunning),
                                         generator: ScriptedTextGenerator(contextSize: 8192))
        let s = try SummaryApp(arguments: [LaunchConfig.argShowModelProviders],
                               localServerFactory: { _, _ in local })
        defer { s.cleanUp() }
        s.app.settings.languageProvider = .localServer
        await s.launch()
        s.jobs.refreshCapability(force: true)
        #expect(s.jobs.localCapability == .unsupported)
        let id = try s.record()
        await s.jobs.drain()
        #expect(try s.recording(id).summaryData == nil)
        #expect(await local.textGenerator.requests.isEmpty)
        // The recording says why: the server, not that this Mac cannot make summaries.
        #expect(s.jobs.status(of: try s.recording(id)) == .notHere(.serverNotRunning), "\(s.diagnostics())")
        local.setAvailability(.unavailable(.modelNotDownloaded))
        #expect(await wp3WaitFor(.seconds(10)) {
            (try? s.jobs.status(of: s.recording(id))) == .notHere(.modelNotDownloaded)
        })
        local.setAvailability(.available)
        #expect(await wp3WaitFor(.seconds(10)) { s.jobs.localCapability == .ready }, "\(s.diagnostics())")
        await s.jobs.drain()
        #expect(await wp3WaitFor(.seconds(10)) { (try? s.recording(id).summaryData) != nil }, "\(s.diagnostics())")
        guard case .ready(let summary) = try s.stored(id) else { Issue.record("no ready summary"); return }
        #expect(summary.by.provider == "localServer")
        guard case .ready = s.jobs.status(of: try s.recording(id)) else {
            Issue.record("not a made summary: \(s.jobs.status(of: try s.recording(id)))")
            return
        }
    }

    /// Only the local server's own reasons fill `serverDown`: Apple's model chosen, or the local server not set up,
    /// reads as before.
    @Test func onlyAServerThatIsDownFillsTheReason() async throws {
        let local = FakeLanguageProvider(kind: .localServer, availability: .unavailable(.notSetUp),
                                         generator: ScriptedTextGenerator(contextSize: 8192))
        let onDevice = FakeLanguageProvider(availability: .unavailable(.deviceNotEligible),
                                            generator: ScriptedTextGenerator(contextSize: 8192))
        let s = try SummaryApp(provider: onDevice, arguments: [LaunchConfig.argShowModelProviders],
                               localServerFactory: { _, _ in local })
        defer { s.cleanUp() }
        s.app.settings.languageProvider = .localServer
        await s.launch()
        let id = try s.record()
        await s.jobs.drain()
        let notSetUp = s.jobs.status(of: try s.recording(id))
        #expect(notSetUp != .notHere(.serverNotRunning) && notSetUp != .notHere(.modelNotDownloaded), "\(notSetUp)")
        // Apple's model chosen: the local server being down is not this device's reason.
        local.setAvailability(.unavailable(.serverNotRunning))
        s.app.settings.languageProvider = .apple
        #expect(await wp3WaitFor(.seconds(10)) { s.jobs.chosenKind == .fake || s.jobs.chosenKind == .apple })
        let apple = s.jobs.status(of: try s.recording(id))
        #expect(apple != .notHere(.serverNotRunning), "\(apple)")
    }
}
