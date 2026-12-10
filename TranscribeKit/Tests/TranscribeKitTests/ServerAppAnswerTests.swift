import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Opening a model server's app when a job needs it (`model-providers.md` D23), with `FakeServerAppOpener` (which opens
/// nothing): a Mac whose list has qwen on Ollama at the top, its server not running and Ollama.app installed, and
/// Apple's model below. The question is asked once per app, only from `nextJob`, only while Transcribe is the active
/// app and nothing is recorded; the answer is kept per Mac; with "Open When Needed" the app is opened at most once
/// every 10 minutes, the source looks at once, and the row is held for 2 minutes.
@Suite("Summary jobs: opening a model server's app", .serialized)
@MainActor
struct ServerAppAnswerTests {
    nonisolated static let qwen = ModelKey.local(.ollama, "qwen3:14b")

    @MainActor
    struct Fixture {
        let s: SummaryApp
        let local: FakeLocalModelSource
        let opener: FakeServerAppOpener
        var jobs: SummaryJobs { s.jobs }
        var qwenRow: RowRef { s.row(ServerAppAnswerTests.qwen) }
        var now: Date { s.clock.date }
        func cleanUp() { s.cleanUp() }

        /// Summarised by Apple's model (qwen's server is not running).
        func madeByApple(_ id: UUID) throws -> Bool {
            guard case .ready(let made) = try s.stored(id) else { return false }
            return made.by.provider == s.provider.kind.rawValue
        }
    }

    static func fixture(answer: String? = nil) async throws -> Fixture {
        let local = FakeLocalModelSource(rows: [LocalRow(key: qwen, status: .notRunning, displayName: "qwen3:14b")])
        let opener = FakeServerAppOpener(installed: [.ollama])
        let s = try SummaryApp(localModelSource: local, opener: opener)
        if let answer { s.app.settings.serverApps = ["ollama": answer] }
        await s.launch()
        let f = Fixture(s: s, local: local, opener: opener)
        #expect(s.ranking.moveToTop(f.qwenRow) == .saved)
        #expect(s.ranking.openable(with: opener) == [f.qwenRow])
        return f
    }

    @Test func askedOncePerAppAndTheAnswerIsKept() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        let first = try f.s.record()
        await f.jobs.drain()
        #expect(f.jobs.serverAppQuestion == .ollama)
        #expect(f.opener.opened.isEmpty && f.local.looks.isEmpty, "asking opens nothing")
        #expect(try f.madeByApple(first), "nothing waits for the answer")
        // Answered "Don't Open": kept for Ollama on this Mac, and never asked again.
        f.jobs.answerServerAppQuestion(.never)
        #expect(f.jobs.serverAppQuestion == nil)
        #expect(f.s.app.settings.serverApps == ["ollama": "never"])
        #expect(f.s.app.settings.serverAppAnswer(.ollama) == .never)
        let second = try f.s.record(ago: 5)
        await f.jobs.drain()
        #expect(f.jobs.serverAppQuestion == nil && f.opener.opened.isEmpty)
        #expect(try f.madeByApple(second))
    }

    /// A question not answered yet is not asked again in this run, whatever passes come.
    @Test func aWaitingQuestionIsNotAskedAgain() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        try f.s.record()
        await f.jobs.drain()
        #expect(f.jobs.serverAppQuestion == .ollama && f.jobs.askedServerApps == [.ollama])
        let revision = f.jobs.revision
        try f.s.record(ago: 5)
        await f.jobs.drain()
        #expect(f.jobs.serverAppQuestion == .ollama)
        // Answering a question that is not there does nothing.
        f.jobs.answerServerAppQuestion(.open)
        f.jobs.answerServerAppQuestion(.never)
        #expect(f.s.app.settings.serverApps == ["ollama": "open"])
        #expect(f.jobs.revision > revision)
    }

    @Test func neverDoesNothing() async throws {
        let f = try await Self.fixture(answer: "never")
        defer { f.cleanUp() }
        let id = try f.s.record()
        await f.jobs.drain()
        #expect(f.jobs.serverAppQuestion == nil)
        #expect(f.opener.opened.isEmpty && f.local.looks.isEmpty && f.jobs.opening.isEmpty)
        #expect(try f.madeByApple(id))
    }

    @Test func openHoldsTheRowLooksAtOnceAndOpensAtMostOnceInTenMinutes() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        try f.s.record()
        await f.jobs.drain()
        // "Open When Needed": the next job that needs it opens Ollama.
        f.jobs.answerServerAppQuestion(.open)
        #expect(f.s.app.settings.serverAppAnswer(.ollama) == .open)
        let id = try f.s.record(ago: 5)
        await f.jobs.drain()
        #expect(f.opener.opened == [.ollama])
        #expect(f.local.looks == [.ollama], "the source looks at once")
        #expect(f.jobs.opening[f.qwenRow] == f.now.addingTimeInterval(SummaryPolicy.openingHold))
        #expect(SummaryPolicy.openingHold == 120)
        #expect(try f.recordingHasNoSummary(id), "the job waits for the server it opened")
        // The server comes up within the hold: qwen makes it.
        f.local.setStatus(.ready, of: Self.qwen)
        await f.jobs.drain()
        guard case .ready(let made) = try f.s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.provider == "localServer" && made.by.model == "qwen3:14b")
        // It stops again. Within 10 minutes of the last open, the app is not opened again: after the hold, Apple's
        // model makes the next one.
        f.local.setStatus(.notRunning, of: Self.qwen)
        f.s.clock.advance(5 * 60)
        let soon = try f.s.record(ago: 5)
        await f.jobs.drain()
        #expect(f.opener.opened == [.ollama])
        f.s.clock.advance(SummaryPolicy.openingHold + 1)
        await f.jobs.drain()
        #expect(try f.madeByApple(soon))
        // Ten minutes after the last open, it is opened again.
        f.s.clock.advance(10 * 60)
        try f.s.record(ago: 5)
        await f.jobs.drain()
        #expect(f.opener.opened == [.ollama, .ollama])
        #expect(f.local.looks == [.ollama, .ollama])
    }

    /// The question waits while Transcribe is not the active app, and while a recording or a dictation holds the
    /// microphone; it is asked at the first pass after.
    @Test func askedOnlyWhileActiveAndNotRecording() async throws {
        let f = try await Self.fixture()
        defer { f.cleanUp() }
        f.s.app.syncForeground(false)
        #expect(!f.jobs.appIsActive)
        let id = try f.s.record()
        await f.jobs.drain()
        #expect(f.jobs.serverAppQuestion == nil && f.jobs.askedServerApps.isEmpty)
        #expect(try f.madeByApple(id), "nothing waits for the question")
        // A capture holds the microphone: never asked, even when active.
        f.s.app.syncForeground(true)
        f.jobs.captureOwner = { .meeting }
        #expect(!f.jobs.actOnWantsServer(f.qwenRow))
        #expect(f.jobs.serverAppQuestion == nil)
        f.jobs.captureOwner = { nil }
        #expect(!f.jobs.actOnWantsServer(f.qwenRow))
        #expect(f.jobs.serverAppQuestion == .ollama)
    }

    /// A row whose server is still being looked at (`preparing`: at launch before the first look ends, or when its
    /// models could not be told) is not a server that isn't running: it is never openable, nothing is asked or opened
    /// for it, and an automatic job waits for it (`SummaryPolicy.lookHold`) rather than letting Apple's model make a
    /// summary that would then be kept (D17). When the look finds it ready, it makes the summary; a row that stays
    /// `preparing` is passed over once the hold is over.
    @Test func aRowBeingLookedAtIsWaitedForAndNeverOpened() async throws {
        let local = FakeLocalModelSource(rows: [LocalRow(key: Self.qwen, status: .preparing, displayName: "qwen3:14b")])
        let opener = FakeServerAppOpener(installed: [.ollama])
        let s = try SummaryApp(localModelSource: local, opener: opener)
        defer { s.cleanUp() }
        s.app.settings.serverApps = ["ollama": "open"]
        await s.launch()
        let qwenRow = s.row(Self.qwen)
        #expect(s.ranking.moveToTop(qwenRow) == .saved)
        #expect(s.ranking.openable(with: opener).isEmpty)
        let id = try s.record()
        await s.jobs.drain()
        #expect(try s.recording(id).summaryData == nil, "the job waits for the look")
        #expect(opener.opened.isEmpty && local.looks.isEmpty && s.jobs.serverAppQuestion == nil)
        // The look ends: qwen is ready, and makes it.
        local.setStatus(.ready, of: Self.qwen)
        await s.jobs.drain()
        guard case .ready(let made) = try s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.provider == "localServer" && made.by.model == "qwen3:14b")

        // Its models can't be told again: held for at most `lookHold`, then Apple's model makes the next one.
        local.setStatus(.preparing, of: Self.qwen)
        let next = try s.record(ago: 5)
        await s.jobs.drain()
        #expect(try s.recording(next).summaryData == nil)
        #expect(SummaryPolicy.lookHold == 30)
        s.clock.advance(SummaryPolicy.lookHold + 1)
        await s.jobs.drain()
        guard case .ready(let apple) = try s.stored(next) else { Issue.record("no summary"); return }
        #expect(apple.by.provider == s.provider.kind.rawValue)
        #expect(opener.opened.isEmpty && s.jobs.serverAppQuestion == nil)
    }

    /// A server kind with no app Transcribe opens is never asked about, and the copy names the two apps.
    @Test func theQuestionNamesTheApp() {
        #expect(SummaryCopy.serverAppName(.ollama) == "Ollama")
        #expect(SummaryCopy.serverAppName(.lmstudio) == "LM Studio")
        for kind in [ServerKind.llamacpp, .mlx, .other] { #expect(SummaryCopy.serverAppName(kind) == nil) }
        #expect(SummaryCopy.openAppTitle("Ollama") == "Open Ollama when Transcribe needs it?")
        #expect(SummaryCopy.openAppMessage("LM Studio")
            == "Transcribe can open LM Studio when a summary needs one of its models. It never quits LM Studio.")
    }
}

extension ServerAppAnswerTests.Fixture {
    func recordingHasNoSummary(_ id: UUID) throws -> Bool { try s.recording(id).summaryData == nil }
}
