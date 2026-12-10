import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The summary jobs on one device (`summaries-engine.md` "Decisions: the jobs"), over a fake-engine `AppEnvironment`
/// (`SummaryApp`) and, where iCloud matters, over `FakeDevice`s on a `FakeCloud`.
@Suite("Summary jobs", .serialized)
@MainActor
struct SummaryJobsTests {
    // MARK: Retry by another model

    @Test func aDeclinedSummaryIsRetriedOnceByAnotherModel() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false   // nothing runs while the test sets up
        let id = try s.record()
        let declined = try s.foreignSummary(id, declined: true)
        try s.store(declined, on: id)
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        // This device's model (the fake) is not the one that declined: one automatic retry, written over the declined.
        guard case .ready(let made) = try s.stored(id) else { Issue.record("no ready summary"); return }
        #expect(made.by.provider == LanguageProviderKind.fake.rawValue)
        #expect(made.by.inputs == (try s.hash(id)))
        #expect(made.by.how == .auto)
        #expect(try s.recording(id).autoTitle == "Conversation summary")
        // Declined by this very model: never retried.
        s.app.settings.autoSummaries = false
        let other = try s.record(ago: 30)
        try s.store(try s.foreignSummary(other, provider: "fake", model: s.generator.info.modelID, declined: true), on: other)
        let bytes = try s.recording(other).summaryData
        let requests = await s.generator.requests.count
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(await s.generator.requests.count == requests)
        #expect(try s.recording(other).summaryData == bytes)
    }

    @Test func aSecondDeclineIsNotWrittenAndNotTriedAgain() async throws {
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { _ in .fail(.refusal) })))
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let id = try s.record()
        try s.store(try s.foreignSummary(id, declined: true), on: id)
        let bytes = try s.recording(id).summaryData
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(await s.generator.requests.count > 0, "the retry ran")
        #expect(try s.recording(id).summaryData == bytes, "a declined retry is never written")
        #expect(try s.recording(id).summaryDeclinedHere == (try s.hash(id)))
        let requests = await s.generator.requests.count
        s.jobs.pump()
        await s.jobs.drain()
        #expect(await s.generator.requests.count == requests, "each device tries each inputs hash once")
        #expect(s.jobs.failures.isEmpty)
    }

    @Test func summariseAgainDeclinedKeepsTheReadySummary() async throws {
        let refuse = JobFlag()
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                refuse.isOn ? .fail(.refusal) : ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        let id = try s.record()
        await s.jobs.drain()
        let ready = try s.recording(id).summaryData
        guard case .ready = RecordingSummary.read(ready) else { Issue.record("no ready summary"); return }
        refuse.set(true)
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        #expect(try s.recording(id).summaryData == ready, "a declined Summarise Again never replaces a current ready one")
        #expect(s.jobs.askedDeclined[id]?.reason == .refused)
        #expect(try s.recording(id).autoTitle == "Conversation summary")
    }

    /// A by-hand decline is about the summary it was declined over: a remake written here, or a summary that arrives
    /// through sync, is not declined, and the section reads `ready` under it.
    @Test func aDeclineByHandIsOnlyAboutTheSummaryItWasDeclinedOver() async throws {
        let refuse = JobFlag()
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                refuse.isOn ? .fail(.refusal) : ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        let id = try s.record()
        await s.jobs.drain()
        func section() throws -> SummarySectionModel? {
            SummarySectionModel.make(status: s.jobs.status(of: try s.recording(id)), copy: DeviceCopy(platform: .mac),
                                     selfDeviceID: nil, now: s.clock.date, askedDeclined: s.jobs.askedDeclined[id],
                                     locale: Locale(identifier: "en_US"))
        }
        let first = try #require(try s.stored(id).summary)
        refuse.set(true)
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        #expect(s.jobs.askedDeclined[id] == SummaryAskedDecline(reason: .refused, over: first.by))
        #expect(try section()?.slug == "declined")

        // A summary from another device arrives (as sync applies it): it was never declined.
        let arrived = try s.foreignSummary(id)
        try s.store(arrived, on: id)
        await s.jobs.hashes.settle()
        await s.jobs.drain()
        #expect(try s.stored(id).summary == arrived)
        let shown = try #require(try section())
        #expect(shown.summary == arrived && shown.slug == "ready" && shown.status == nil)

        // Declined again by hand over that one, then a rename's automatic remake writes a new summary here.
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        #expect(s.jobs.askedDeclined[id] == SummaryAskedDecline(reason: .refused, over: arrived.by))
        #expect(try section()?.slug == "declined")
        refuse.set(false)
        try s.rename(id, to: "Karan")
        await s.jobs.hashes.settle()
        await s.jobs.drain()
        s.clock.advance(121)
        await s.jobs.drain()
        guard case .ready(let remade) = try s.stored(id), remade.by != arrived.by else {
            Issue.record("no remake"); return
        }
        #expect(s.jobs.askedDeclined[id] == nil, "a summary written here clears the decline")
        #expect(try section()?.slug == "ready")
    }

    // MARK: When jobs run

    @Test func summarisesAfterProcessingFinishes() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        let settled = JobFlag()
        let previous = s.app.monitor.onSettled
        s.app.monitor.onSettled = { id in
            settled.set(true)
            previous?(id)
        }
        let id = try await s.app.recorder.start()
        _ = try await s.app.recorder.stop()
        #expect(await wp3WaitFor(.seconds(600)) { (try? s.recording(id).summaryData) != nil })
        #expect(settled.isOn, "processing finished first")
        #expect(try s.recording(id).stage == .ready)
        guard case .ready(let made) = try s.stored(id) else { Issue.record("no ready summary"); return }
        #expect(made.by.inputs == (try s.hash(id)))
        #expect(made.by.device == s.store.deviceRecordID)
        #expect(made.by.channel == s.store.localChannel)
    }

    @Test func waitsWhileRecordingAndCancelsOnCaptureWithoutFailure() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        await s.enqueueHold()
        let id = try s.record()
        s.jobs.pump()
        #expect(await s.holding(id))
        let meeting = try await s.app.recorder.start()
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.current == nil }, "the capture claim cancels the job at once")
        #expect(s.jobs.failures.isEmpty && s.jobs.retryAt.isEmpty, "a cancel is no failure")
        #expect(try s.recording(id).summaryData == nil)
        let runs = s.jobs.jobsRun
        s.jobs.pump()
        try await Task.sleep(for: .milliseconds(200))
        #expect(s.jobs.jobsRun == runs, "nothing starts while recording")
        #expect(s.jobs.status(of: try s.recording(id)) == .held(.busy))
        _ = try await s.app.recorder.stop()
        #expect(await wp3WaitFor(.seconds(600)) { (try? s.recording(id).summaryData) != nil }, "\(s.diagnostics())")
        #expect(await wp3WaitFor(.seconds(600)) { (try? s.recording(meeting).summaryData) != nil }, "\(s.diagnostics())")
    }

    @Test func yieldsToProcessingBetweenCalls() async throws {
        let busy = JobFlag()
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                if request.purpose == .notes { busy.set(true) }   // processing starts while the notes are made
                return ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        let isBusy = s.jobs.isBusy
        s.jobs.isBusy = { busy.isOn || isBusy() }
        let id = try s.record()
        s.jobs.pump()
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.heldNow == .busy }, "the next call waits")
        #expect(await s.generator.requests.count == 1)
        guard case .making = s.jobs.status(of: try s.recording(id)) else { Issue.record("not making"); return }
        try await Task.sleep(for: .milliseconds(100))
        #expect(await s.generator.requests.count == 1, "no call while busy")
        busy.set(false)
        s.jobs.pump()
        #expect(await wp3WaitFor(.seconds(600)) { (try? s.recording(id).summaryData) != nil })
        #expect(s.jobs.failures.isEmpty)
        #expect(s.jobs.jobsRun == 1, "the job carried on; it was never restarted")
    }

    /// Automatic jobs hold while a chat answers (`chatStarted`) and go on when the last answer ends, with no other
    /// trigger (M15 review).
    @Test(.timeLimit(.minutes(10))) func aChatAnsweringHoldsAutomaticJobsUntilTheLastEnds() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.jobs.chatStarted()
        s.jobs.chatStarted()
        let id = try s.record()
        // The loop looked at the holds after `checks` and has stopped (or, wrongly, started a job).
        func lookedAgain(_ checks: Int) -> Bool {
            s.jobs.holdChecks > checks && (s.jobs.loopTask == nil || s.jobs.current != nil)
        }
        var checks = s.jobs.holdChecks
        s.jobs.pump()
        // No `drain()`: a job that started anyway would wait inside it until the test's limit.
        #expect(await wp3WaitFor(.seconds(60)) { (try? s.jobs.status(of: s.recording(id))) == .held(.busy) },
                "\(s.diagnostics())")
        // The loop looked at the holds after the recording was there (M15 review: not a wait that may be too short).
        #expect(await wp3WaitFor(.seconds(600)) { lookedAgain(checks) }, "\(s.diagnostics())")
        #expect(s.jobs.current == nil, "no job starts while a chat answers")
        #expect(await s.generator.requests.isEmpty, "no call while a chat answers")
        // One of two chats ends: still held, once the loop has looked again.
        checks = s.jobs.holdChecks
        s.jobs.chatEnded()
        #expect(await wp3WaitFor(.seconds(600)) { lookedAgain(checks) }, "\(s.diagnostics())")
        #expect(s.jobs.current == nil)
        #expect(s.jobs.status(of: try s.recording(id)) == .held(.busy))
        #expect(await s.generator.requests.isEmpty, "the other chat still answers")
        // The last one ends: the job runs with no pump, drain or other trigger.
        s.jobs.chatEnded()
        #expect(await wp3WaitFor(.seconds(600)) { (try? s.recording(id).summaryData) != nil }, "\(s.diagnostics())")
        #expect(s.jobs.failures.isEmpty)
    }

    /// A chat that starts while a job is between calls holds the job's next call until the chat ends (M15 review).
    @Test(.timeLimit(.minutes(10))) func aChatStartingBetweenCallsHoldsTheNextCall() async throws {
        let busy = JobFlag()
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                if request.purpose == .notes { busy.set(true) }   // something else holds the job after its notes
                return ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        let isBusy = s.jobs.isBusy
        s.jobs.isBusy = { busy.isOn || isBusy() }
        let id = try s.record()
        s.jobs.pump()
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.heldNow == .busy }, "the next call waits")
        // A chat starts while the job waits; the other hold ends. The gate looks again (M15 review: proof, not a
        // short wait) and is still held.
        let checks = s.jobs.holdChecks
        s.jobs.chatStarted()
        busy.set(false)
        s.jobs.pump()
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.holdChecks > checks }, "\(s.diagnostics())")
        #expect(await s.generator.requests.count == 1, "no call while a chat answers")
        #expect(s.jobs.heldNow == .busy)
        s.jobs.chatEnded()
        #expect(await wp3WaitFor(.seconds(600)) { (try? s.recording(id).summaryData) != nil }, "\(s.diagnostics())")
        #expect(s.jobs.failures.isEmpty)
        #expect(s.jobs.jobsRun == 1, "the job carried on; it was never restarted")
    }

    /// A chat preparing (prewarm, token counts) counts as a chat (F1, the M16 review's carry-over): no automatic job
    /// starts while its model work is in flight, and the job runs when the prepare ends, with no other trigger.
    @Test(.timeLimit(.minutes(10))) func aChatPreparingHoldsAutomaticJobsUntilItEnds() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        let gate = s.provider.chatCountGate
        gate.close()
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: s.provider, jobs: s.jobs)
        let preparing = Task { await chat.prepare() }
        #expect(await wp3WaitFor(.seconds(600)) { gate.waiting == 1 }, "the prepare measures the session")
        #expect(s.jobs.chatsResponding == 1)
        let id = try s.record()
        func lookedAgain(_ checks: Int) -> Bool {
            s.jobs.holdChecks > checks && (s.jobs.loopTask == nil || s.jobs.current != nil)
        }
        let checks = s.jobs.holdChecks
        s.jobs.pump()
        #expect(await wp3WaitFor(.seconds(60)) { (try? s.jobs.status(of: s.recording(id))) == .held(.busy) },
                "\(s.diagnostics())")
        #expect(await wp3WaitFor(.seconds(600)) { lookedAgain(checks) }, "\(s.diagnostics())")
        #expect(s.jobs.current == nil, "no job starts while a chat prepares")
        #expect(await s.generator.requests.isEmpty, "no call while a chat prepares")
        // The prepare ends: the job runs with no pump, drain or other trigger.
        gate.open()
        await preparing.value
        #expect(s.jobs.chatsResponding == 0)
        #expect(chat.engine.session != nil)
        #expect(await wp3WaitFor(.seconds(600)) { (try? s.recording(id).summaryData) != nil }, "\(s.diagnostics())")
        #expect(s.jobs.failures.isEmpty)
    }

    @Test func neverTakesTheExclusiveEngine() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        await s.enqueueHold()
        let id = try s.record()
        s.jobs.pump()
        #expect(await s.holding(id))
        // A dictation takes the exclusive engine at once while a summary is being made.
        let hold = await s.app.coordinator.acquireExclusiveEngine()
        #expect(await s.app.coordinator.exclusiveAcquisitions == 1)
        await s.app.coordinator.releaseExclusiveEngine(hold)
        s.jobs.cancelCurrent(.preempted)
        await s.jobs.drain()
        #expect(try s.recording(id).summaryData != nil)
        #expect(await s.app.coordinator.exclusiveAcquisitions == 1, "the jobs never took it")
    }

    @Test func jobsRunInTheDesignedOrder() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        // A stale summary whose remake is due.
        let remade = try s.record(ago: 600)
        await s.jobs.drain()
        try s.rename(remade, to: "Karan")
        await s.jobs.drain()
        s.clock.advance(121)
        // Nothing starts while a capture holds the microphone, so the whole backlog is in place before the first pick.
        let owner = s.jobs.captureOwner
        s.jobs.captureOwner = { .meeting }
        let other = try s.record(other: true, ago: 5)   // the newest, but another device's
        let ownNewest = try s.record(ago: 10)
        let ownOlder = try s.record(ago: 20)
        let opened = try s.record(ago: 30)
        let asked = try s.record(ago: 40)
        s.jobs.transcriptOpened(opened)
        s.jobs.summariseNow(asked)
        await s.jobs.drain()
        #expect(s.jobs.startedJobs == [remade])
        s.jobs.captureOwner = owner
        await s.jobs.drain()
        #expect(Array(s.jobs.startedJobs.dropFirst()) == [asked, opened, ownNewest, ownOlder, other, remade],
                "\(s.jobs.startedJobs.map { $0.uuidString.prefix(4) })")
    }

    @Test func oneJobAtATime() async throws {
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, callDelay: .milliseconds(20))))
        defer { s.cleanUp() }
        await s.launch()
        let ids = try (0..<3).map { try s.record(ago: Double(60 + $0)) }
        s.jobs.pump()
        s.jobs.transcriptOpened(ids[2])
        s.jobs.summariseNow(ids[1])
        await s.jobs.drain()
        for id in ids { #expect(try s.recording(id).summaryData != nil) }
        #expect(s.jobs.maxConcurrentJobs == 1)
        #expect(await s.generator.maxInFlight == 1)
    }

    @Test func lowPowerAndHeatHoldAutomaticButNotByHand() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.conditions.lowPower = true
        let a = try s.record()
        await s.jobs.drain()
        #expect(try s.recording(a).summaryData == nil)
        #expect(s.jobs.status(of: try s.recording(a)) == .held(.lowPower))
        s.jobs.summariseNow(a)
        await s.jobs.drain()
        guard case .ready(let asked) = try s.stored(a) else { Issue.record("by hand ignores Low Power Mode"); return }
        #expect(asked.by.how == .asked)

        s.conditions.lowPower = false
        s.conditions.thermal = .serious
        let b = try s.record(ago: 30)
        await s.jobs.drain()
        #expect(try s.recording(b).summaryData == nil)
        #expect(s.jobs.status(of: try s.recording(b)) == .held(.hot))
        s.jobs.summariseNow(b)
        await s.jobs.drain()
        #expect(try s.recording(b).summaryData != nil, "by hand ignores .serious heat")

        // By hand waits only at .critical.
        s.conditions.thermal = .critical
        let c = try s.record(ago: 20)
        s.jobs.summariseNow(c)
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.heldNow == .hot })
        #expect(try s.recording(c).summaryData == nil)
        // The heat notification wakes it (no pump by hand).
        s.conditions.thermal = .nominal
        s.conditions.changed()
        #expect(await wp3WaitFor(.seconds(60)) { (try? s.recording(c).summaryData) != nil }, "\(s.diagnostics())")
    }

    @Test func lowPowerEndingResumesAutomaticJobsByItself() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.conditions.lowPower = true
        let id = try s.record()
        await s.jobs.drain()
        #expect(try s.recording(id).summaryData == nil)
        #expect(s.jobs.wakeAt == nil, "nothing dated wakes it")
        // Only the Low Power Mode notification: no pump, no drain.
        s.conditions.lowPower = false
        s.conditions.changed()
        #expect(await wp3WaitFor(.seconds(60)) { (try? s.recording(id).summaryData) != nil }, "\(s.diagnostics())")
    }

    @Test func theSpeechModelsBecomingReadyStartsTheBacklog() async throws {
        let latch = OpenLatch()
        let s = try SummaryApp(beforePrepareStage: { _ in await latch.wait() })
        defer { s.cleanUp() }
        await s.app.onLaunch()
        #expect(await wp3WaitFor(.seconds(60)) { s.app.models.status == .preparing })
        let id = try s.record()
        await s.jobs.drain()
        #expect(try s.recording(id).summaryData == nil, "the models' setup counts as busy")
        #expect(s.jobs.status(of: try s.recording(id)) == .held(.busy))
        // Only `onReady`: no pump, no drain.
        latch.open()
        #expect(await wp3WaitFor(.seconds(60)) { (try? s.recording(id).summaryData) != nil }, "\(s.diagnostics())")
    }

    @Test func iPhoneStartsOnlyInFrontAndBackgroundExpiryRequeues() async throws {
        let s = try SummaryApp(platform: .iPhone, phased: true)
        defer { s.cleanUp() }
        await s.launch()
        s.app.followActivity(.background)
        let id = try s.record()
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == 0, "automatic jobs start only in front")
        #expect(s.jobs.status(of: try s.recording(id)) == .held(.inFrontOnly))

        await s.enqueueHold()
        await s.app.onPhase(.active)
        #expect(await s.holding(id))
        await s.app.onPhase(.background)
        #expect(await wp3WaitFor(.seconds(600)) { s.bridge.names.contains("Summary") }, "the job in flight holds a short background task")
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.backgroundToken != nil })
        s.bridge.expire()
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.current == nil }, "expiry cancels it")
        #expect(s.jobs.failures.isEmpty)
        #expect(try s.recording(id).summaryData == nil)

        await s.app.onPhase(.active)
        #expect(await wp3WaitFor(.seconds(600)) { (try? s.recording(id).summaryData) != nil }, "it runs again in front")
    }

    @Test func backoffIsInMemoryAndForgottenAtRelaunch() async throws {
        let failing = JobFlag()
        failing.set(true)
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                failing.isOn ? .fail(FakeLanguageProvider.failure) : ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        let id = try s.record()
        await s.jobs.drain()
        #expect(s.jobs.failures[s.failureKey(id)] == 1)
        #expect(s.jobs.retryAt[s.failureKey(id)] == s.clock.date.addingTimeInterval(60))
        #expect(s.jobs.status(of: try s.recording(id)) == .failed(.unknown, canRetry: true))
        #expect(s.jobs.wakeAt == s.clock.date.addingTimeInterval(60))
        #expect(abs(milliseconds(try #require(s.sleeper.requests.last)) - 60_050) <= 2, "\(s.sleeper.requests)")
        #expect(try s.recording(id).summaryData == nil, "a transient failure writes nothing")
        let runs = s.jobs.jobsRun
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs, "it waits out the backoff")
        s.clock.advance(61)
        await s.jobs.drain()
        #expect(s.jobs.failures[s.failureKey(id)] == 2)
        #expect(s.jobs.retryAt[s.failureKey(id)] == s.clock.date.addingTimeInterval(600))

        // A relaunch: new jobs over the same store remember nothing.
        failing.set(false)
        s.jobs.hashes.stopObserving()
        let relaunched = SummaryJobs(store: s.store, settings: s.app.settings, ranking: s.jobs.ranking, sync: nil,
                                     clock: s.clock.appClock, conditions: s.conditions, platform: .mac)
        relaunched.hashes.delay = .zero
        relaunched.launched()
        await relaunched.drain()
        #expect(relaunched.failures.isEmpty)
        #expect(try s.recording(id).summaryData != nil)
    }

    @Test func refusalIsWrittenDeclined() async throws {
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { _ in .fail(.refusal) })))
        defer { s.cleanUp() }
        await s.launch()
        let id = try s.record()
        await s.jobs.drain()
        guard case .declined(let d) = try s.stored(id) else { Issue.record("not declined"); return }
        #expect(d.declined == .refused)
        #expect(d.by.inputs == (try s.hash(id)))
        #expect(try s.recording(id).autoTitle == nil)
        #expect(s.jobs.failures.isEmpty, "a refusal is permanent, not a failure")
        #expect(s.jobs.status(of: try s.recording(id)) == .declined(d, canRetry: true))
        let requests = await s.generator.requests.count
        await s.jobs.drain()
        #expect(await s.generator.requests.count == requests, "the same model does not try again")
    }

    /// The section's Try Again (`summariseNow`) on a summary this device declined runs the model again, although the
    /// automatic jobs never try that inputs hash twice; when the model answers, the summary is written (M14 review:
    /// the UI test cannot see a retry that is declined again, since the screen stays the same).
    @Test func tryAgainOnADeclineMadeHereRunsTheModelAgain() async throws {
        let refuse = JobFlag()
        refuse.set(true)
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                refuse.isOn ? .fail(.refusal) : ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        let id = try s.record()
        await s.jobs.drain()
        guard case .declined(let d) = try s.stored(id) else { Issue.record("not declined"); return }
        #expect(s.jobs.status(of: try s.recording(id)) == .declined(d, canRetry: true))
        // Declined again by hand: the model did run.
        var requests = await s.generator.requests.count
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        #expect(await s.generator.requests.count > requests, "Try Again ran the model")
        // It answers this time: the summary and its title are written.
        refuse.set(false)
        requests = await s.generator.requests.count
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        #expect(await s.generator.requests.count > requests)
        guard case .ready(let made) = try s.stored(id) else { Issue.record("no ready summary"); return }
        #expect(made.by.how == .asked)
        #expect(try s.recording(id).autoTitle == "Conversation summary")
    }

    @Test func discardsWhenInputsChangedDuringTheJob() async throws {
        let busy = JobFlag()
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                if request.purpose == .notes { busy.set(true) }
                return ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        let isBusy = s.jobs.isBusy
        s.jobs.isBusy = { busy.isOn || isBusy() }
        let id = try s.record()
        let before = try s.hash(id)
        s.jobs.pump()
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.heldNow == .busy })
        try s.rename(id, to: "Karan")
        let after = try s.hash(id)
        #expect(before != after)
        busy.set(false)
        s.jobs.isBusy = isBusy
        s.jobs.pump()
        await s.jobs.drain()
        // The first result named the old inputs: refused. The recording was picked again with the new inputs.
        guard case .ready(let made) = try s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.inputs == after)
        #expect(s.jobs.jobsRun == 2)
    }

    @Test func discardsWhenAServerSummaryArrivedDuringTheJob() async throws {
        let busy = JobFlag()
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                if request.purpose == .notes { busy.set(true) }
                return ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        let isBusy = s.jobs.isBusy
        s.jobs.isBusy = { busy.isOn || isBusy() }
        let id = try s.record()
        s.jobs.pump()
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.heldNow == .busy })
        let arrived = try s.foreignSummary(id, title: "From the Mac")
        try s.store(arrived, on: id)
        busy.set(false)
        s.jobs.isBusy = isBusy
        s.jobs.pump()
        await s.jobs.drain()
        #expect(try s.stored(id) == .ready(arrived), "the summary that reached iCloud first stays")
        #expect(try s.recording(id).autoTitle == "From the Mac")
        #expect(s.jobs.jobsRun == 1, "and nothing runs again")
    }

    // MARK: Remakes

    @Test func renameRemakesAfterTheDebounce() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        let id = try s.record()
        await s.jobs.drain()
        let first = try #require(try s.stored(id).summary)
        // A rename typed in two steps: one remake, 120 s after the last.
        try s.rename(id, to: "Ka")
        await s.jobs.drain()
        s.clock.advance(60)
        try s.rename(id, to: "Karan")
        await s.jobs.drain()
        let changedAt = s.clock.date
        #expect(s.jobs.hashes.change(id) == .init(origin: .local, at: changedAt))
        #expect(s.jobs.wakeAt == changedAt.addingTimeInterval(120))
        #expect(s.jobs.status(of: try s.recording(id)) == .ready(first, update: .willUpdate))
        s.clock.advance(119)
        await s.jobs.drain()
        #expect(try s.stored(id).summary == first, "the old summary shows meanwhile")
        s.clock.advance(2)
        await s.jobs.drain()
        guard case .ready(let remade) = try s.stored(id) else { Issue.record("no remake"); return }
        #expect(remade.by.inputs == (try s.hash(id)))
        #expect(s.jobs.jobsRun == 2, "one first summary, one remake")
        #expect(s.jobs.status(of: try s.recording(id)) == .ready(remade, update: nil))
    }

    @Test func aRemoteRenameWaitsTenMinutes() async throws {
        let cloud = FakeCloud()
        let clock = TestClock()
        let phone = try FakeDevice("phone", cloud: cloud, channel: CaptureChannel.iphone, clock: clock)
        let mac = try FakeDevice("mac", cloud: cloud, channel: CaptureChannel.mac, clock: clock, platform: .mac)
        defer { phone.cleanup(); mac.cleanup() }
        // The phone has an available row (its report says ready), so it usually remakes after its own rename first; it
        // stays out of the front here, so its jobs never start (final review: without another device with an
        // available row, a remote change waits only 120 s, `SyncSummaryJobsTests`).
        phone.inFront = false
        _ = phone.startSummaries()
        let id = try phone.record([SyncVoices.karan(1), SyncVoices.liam(2)])
        await phone.sync.enable()
        await mac.sync.enable()
        await settle([phone, mac])
        let jobs = summaryJobs(on: mac)
        // The Mac's row is at the top of the list, so the Mac makes it at once; the phone's row below it stays
        // available (fresh, ready, its switch on).
        #expect(jobs.ranking.moveToTop(RowRef(device: jobs.ranking.selfID, key: .apple)) == .saved)
        await jobs.drain()
        #expect(mac.recording(id)?.summaryData != nil)
        await settle([phone, mac])
        #expect(jobs.routeContext(now: clock.date).otherReadyDevice)
        let first = mac.recording(id)?.summaryData

        _ = try phone.store.nameSpeaker(recordingID: id, key: "S2", as: .newPerson(name: "Liam"), remember: false)
        await settle([phone, mac])
        await jobs.drain()
        let changedAt = clock.date
        #expect(jobs.hashes.change(id) == .init(origin: .remote, at: changedAt))
        #expect(jobs.wakeAt == changedAt.addingTimeInterval(600))
        clock.advance(599)
        await jobs.drain()
        #expect(mac.recording(id)?.summaryData == first)
        clock.advance(2)
        await jobs.drain()
        guard case .ready(let remade)? = mac.recording(id)?.storedSummary else { Issue.record("no remake"); return }
        #expect(remade.by.inputs == SummaryInputs.make(try #require(mac.recording(id))).hash)
    }

    @Test func aSummaryArrivingTriggersNoRemake() async throws {
        let cloud = FakeCloud()
        let clock = TestClock()
        let phone = try FakeDevice("phone", cloud: cloud, channel: CaptureChannel.iphone, clock: clock)
        let macA = try FakeDevice("macA", cloud: cloud, channel: CaptureChannel.mac, clock: clock, platform: .mac)
        let macB = try FakeDevice("macB", cloud: cloud, channel: CaptureChannel.mac, clock: clock, platform: .mac)
        defer { phone.cleanup(); macA.cleanup(); macB.cleanup() }
        let id = try phone.record([SyncVoices.karan(1), SyncVoices.liam(2)])
        for d in [phone, macA, macB] { await d.sync.enable() }
        await settle([phone, macA, macB])
        // B knows the recording's hash, with its switch off for now.
        macB.settings.autoSummaries = false
        let providerB = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        let jobsB = summaryJobs(on: macB, provider: providerB)
        _ = jobsB.status(of: try #require(macB.recording(id)))
        #expect(jobsB.hashes.entry(id) != nil)
        let jobsA = summaryJobs(on: macA)
        await jobsA.drain()
        await settle([phone, macA, macB])
        #expect(macB.recording(id)?.summaryData == macA.recording(id)?.summaryData)
        await jobsB.hashes.settle()
        #expect(jobsB.hashes.change(id) == nil, "a summary arriving is no input change")
        macB.settings.autoSummaries = true
        await jobsB.drain()
        #expect(await providerB.textGenerator.requests.isEmpty)
        #expect(jobsB.jobsRun == 0)
        #expect(jobsB.wakeAt == nil)
    }

    @Test func aNewInsertFromThePhoneIsSummarisedAtOnce() async throws {
        let cloud = FakeCloud()
        let clock = TestClock()
        let phone = try FakeDevice("phone", cloud: cloud, channel: CaptureChannel.iphone, clock: clock)
        let mac = try FakeDevice("mac", cloud: cloud, channel: CaptureChannel.mac, clock: clock, platform: .mac)
        defer { phone.cleanup(); mac.cleanup() }
        await phone.sync.enable()
        await mac.sync.enable()
        let jobs = summaryJobs(on: mac)
        await jobs.drain()
        let id = try phone.record([SyncVoices.karan(1), SyncVoices.liam(2)])
        await phone.sync.syncNow()
        await mac.sync.syncNow()   // the round's end pumps the jobs
        #expect(await wp3WaitFor(.seconds(600)) { mac.recording(id)?.summaryData != nil })
        #expect(clock.date == Seeds.Dates.d, "no wait: the phone makes no summaries")
        guard case .ready(let made)? = mac.recording(id)?.storedSummary else { Issue.record("no summary"); return }
        #expect(made.by.channel == CaptureChannel.mac)
    }

    /// A recording whose speaker has an unresolved link waits (`.held(.namesChanging)`) until the link resolves.
    @Test func unsettledRecordingsWait() async throws {
        let cloud = FakeCloud()
        let mac = try FakeDevice("mac", cloud: cloud, channel: CaptureChannel.mac, platform: .mac)
        defer { mac.cleanup() }
        await mac.sync.enable()
        let jobs = summaryJobs(on: mac)
        await jobs.drain()
        jobs.isBusy = { true }   // nothing runs until the link is set
        let id = try mac.record([SyncVoices.karan(1), SyncVoices.liam(2)])
        await mac.sync.flushAndEnqueue()
        let speaker = try #require(mac.recording(id)?.speakers.first?.id)
        let row = try #require(mac.stateRow(SyncRecordID(type: .speaker, entityID: speaker)))
        row.unresolvedLinks = ["profileID": UUID().uuidString]
        jobs.isBusy = { false }
        await jobs.drain()
        #expect(!(mac.sync.isSettled(recordingID: id)))
        #expect(mac.recording(id)?.summaryData == nil, "a speaker's link has not resolved")
        #expect(jobs.status(of: try #require(mac.recording(id))) == .held(.namesChanging))
        row.unresolvedLinks = [:]
        await mac.sync.syncNow()
        #expect(await wp3WaitFor(.seconds(600)) { mac.recording(id)?.summaryData != nil })
    }

    /// Final review: with sync on and no network, a recording made here is summarised at once (iCloud has never
    /// seen it, so nothing can arrive and no other device can have summarised it), and once the network is back the
    /// create carries the summary to the other devices.
    @Test func anOfflineRecordingIsSummarisedAtOnceAndItsCreateCarriesTheSummary() async throws {
        let cloud = FakeCloud()
        let mac = try FakeDevice("mac", cloud: cloud, channel: CaptureChannel.mac, platform: .mac)
        let other = try FakeDevice("other", cloud: cloud, channel: CaptureChannel.iphone)
        defer { mac.cleanup(); other.cleanup() }
        await mac.sync.enable()
        await other.sync.enable()
        let jobs = summaryJobs(on: mac)
        await jobs.drain()
        await cloud.setNetworkDown(true)
        let id = try mac.record([SyncVoices.karan(1), SyncVoices.liam(2)])
        await mac.sync.flushAndEnqueue()
        await mac.sync.syncNow()   // every send and fetch fails
        #expect(!mac.sync.status.isPaused, "no network is not a pause")
        let row = try #require(mac.stateRow(SyncRecordID(type: .recording, entityID: id)))
        #expect(row.systemFields == nil && row.pending != .none, "the recording has not reached iCloud")
        await jobs.drain()
        #expect(await wp3WaitFor(.seconds(600)) { mac.recording(id)?.summaryData != nil })
        let summary = try #require(mac.recording(id)?.summaryData)
        guard case .ready = try #require(mac.recording(id)).storedSummary else { Issue.record("no summary"); return }
        #expect(jobs.status(of: try #require(mac.recording(id))) != .held(.namesChanging))
        await cloud.setNetworkDown(false)
        await mac.sync.syncNow()
        await other.sync.syncNow()
        #expect(other.recording(id)?.summaryData == summary)
        #expect(mac.recording(id)?.summaryData == summary)
    }

    @Test func theWakeTaskEndsAWaitWithSyncOff() async throws {
        let s = try SummaryApp(syncTransport: FakeTransport(cloud: FakeCloud()))
        defer { s.cleanUp() }
        await s.launch()
        #expect(!s.app.settings.syncEnabled)
        let id = try s.record()
        await s.jobs.drain()
        let first = try s.recording(id).summaryData
        try s.rename(id, to: "Karan")
        await s.jobs.drain()
        #expect(s.jobs.wakeAt == s.clock.date.addingTimeInterval(120))
        #expect(s.sleeper.pending == 1)
        #expect(abs(milliseconds(try #require(s.sleeper.requests.last)) - 120_050) <= 2, "\(s.sleeper.requests)")
        s.clock.advance(121)
        s.sleeper.fire()   // nothing else pumps: the wake task does
        #expect(await wp3WaitFor(.seconds(600)) { (try? s.recording(id).summaryData) != first })
        guard case .ready(let remade) = try s.stored(id) else { Issue.record("no remake"); return }
        #expect(remade.by.inputs == (try s.hash(id)))
    }

    @Test func summariseAgainPreemptsAutomatic() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        await s.enqueueHold()
        let automatic = try s.record()
        s.jobs.pump()
        #expect(await s.holding(automatic))
        // Make a current summary on another recording, then ask for it again by hand.
        let asked = try s.record(ago: 30)
        let current = try s.foreignSummary(asked)
        try s.store(current, on: asked)
        s.jobs.summariseNow(asked)
        await s.jobs.drain()
        guard case .ready(let remade) = try s.stored(asked) else { Issue.record("no summary"); return }
        #expect(remade.by.how == .asked, "it runs even when the summary is current")
        #expect(remade != current)
        guard case .ready(let auto) = try s.stored(automatic) else { Issue.record("the automatic job came back"); return }
        #expect(auto.by.how == .auto)
        #expect(s.jobs.failures.isEmpty, "a pre-emption is no failure")
    }

    @Test func hashesAreFilledOffTheMainActorWhenThisDeviceMakesNothing() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let id = try s.record()
        await s.jobs.drain()
        s.jobs.hashes.forget(id)   // as at launch: nothing hashed yet
        let hashed = Mutex<[UUID]>([])
        s.jobs.hashes.beforeHashing = { ids in hashed.withLock { $0 += ids } }
        s.jobs.pump()
        await s.jobs.drain()
        #expect(s.jobs.localCapability == .off)
        #expect(s.jobs.hashes.entry(id)?.hash == (try s.hash(id)), "a pass fills it, so status(of:) need not")
        #expect(hashed.withLock { $0 } == [id], "hashed off the main actor")
        #expect(s.jobs.jobsRun == 0)
        // Not while automatic work is held.
        s.jobs.hashes.forget(id)
        let isBusy = s.jobs.isBusy
        s.jobs.isBusy = { true }
        await s.jobs.drain()
        #expect(s.jobs.hashes.entry(id) == nil)
        s.jobs.isBusy = isBusy
        s.jobs.hashes.beforeHashing = nil
    }

    /// A view's status never hashes on the main actor (M13, the M10 review's carry-over): with no cached hash it is
    /// computed off the main actor and `revision` bumps when it lands; meanwhile a stored summary shows as it is and a
    /// recording without one shows no section.
    @Test func viewStatusNeverHashesOnTheMainActor() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let id = try s.record()
        await s.jobs.drain()
        let hashed = Mutex<[UUID]>([])
        s.jobs.hashes.beforeHashing = { ids in hashed.withLock { $0 += ids } }
        defer { s.jobs.hashes.beforeHashing = nil }

        // No summary and no hash yet (as at launch): no section until the hash lands.
        s.jobs.hashes.forget(id)
        let before = s.jobs.revision
        #expect(s.jobs.viewStatus(of: try s.recording(id)) == nil)
        #expect(s.jobs.hashes.entry(id) == nil, "nothing hashed on the main actor")
        _ = s.jobs.viewStatus(of: try s.recording(id))   // a second render starts no second hashing
        await s.jobs.settleViewHashing()
        #expect(hashed.withLock { $0 } == [id], "hashed once, off the main actor")
        #expect(s.jobs.hashes.entry(id)?.hash == (try s.hash(id)))
        #expect(s.jobs.revision > before, "the view hears that the hash landed")
        #expect(s.jobs.viewStatus(of: try s.recording(id)) == s.jobs.status(of: try s.recording(id)))

        // A stored summary shows at once while its hash is computed.
        try s.store(try s.foreignSummary(id), on: id)
        await s.jobs.hashes.settle()
        s.jobs.hashes.forget(id)
        hashed.withLock { $0 = [] }
        let stored = try #require(try s.stored(id).summary)
        #expect(s.jobs.viewStatus(of: try s.recording(id)) == .ready(stored, update: nil))
        #expect(s.jobs.hashes.entry(id) == nil, "nothing hashed on the main actor")
        await s.jobs.settleViewHashing()
        #expect(hashed.withLock { $0 } == [id])
        #expect(s.jobs.hashes.entry(id) != nil)

        // A recording waiting to be hashed again (a save touched it) is left to that recompute.
        s.jobs.hashes.delay = .seconds(3600)
        s.jobs.hashes.forget(id)
        try s.rename(id, to: "Karan")
        #expect(await wp3WaitFor(.seconds(5)) { s.jobs.hashes.isDirty(id) })
        hashed.withLock { $0 = [] }
        let revisionWhileDirty = s.jobs.revision
        #expect(s.jobs.viewStatus(of: try s.recording(id)) == .ready(stored, update: nil))
        // No task for the view: one would end at once (`ensure` skips a dirty recording) and bump `revision`, and so
        // re-render the view, again and again until the recompute.
        #expect(s.jobs.viewHashing.isEmpty, "no hashing for the view while a recompute is due")
        await s.jobs.settleViewHashing()
        #expect(hashed.withLock { $0 }.isEmpty)
        #expect(s.jobs.revision == revisionWhileDirty)
        s.jobs.hashes.delay = .zero
        await s.jobs.hashes.settle()
        #expect(s.jobs.hashes.entry(id) != nil)
        #expect(s.jobs.revision > revisionWhileDirty, "the view hears that the recompute landed")

        // The same without a stored summary: no section and no task while dirty, then the section once it lands.
        let bare = try s.record(ago: 30)   // automatic summaries are off: it gets none
        await s.jobs.drain()
        await s.jobs.hashes.settle()
        #expect(!(try s.stored(bare).isPresent))
        s.jobs.hashes.delay = .seconds(3600)
        s.jobs.hashes.forget(bare)
        try s.rename(bare, to: "Karan")
        #expect(await wp3WaitFor(.seconds(5)) { s.jobs.hashes.isDirty(bare) })
        let bareWhileDirty = s.jobs.revision
        #expect(s.jobs.viewStatus(of: try s.recording(bare)) == nil, "no section until the hash lands")
        #expect(s.jobs.viewHashing.isEmpty)
        #expect(s.jobs.revision == bareWhileDirty)
        s.jobs.hashes.delay = .zero
        await s.jobs.hashes.settle()
        #expect(s.jobs.revision > bareWhileDirty, "the view hears that the recompute landed")
        let landed = try #require(s.jobs.viewStatus(of: try s.recording(bare)))
        #expect(landed == s.jobs.status(of: try s.recording(bare)))
    }

    @Test func runsWithSyncOff() async throws {
        let without = try SummaryApp()
        defer { without.cleanUp() }
        await without.launch()
        #expect(without.app.sync == nil)
        let a = try without.record()
        await without.jobs.drain()
        #expect(try without.recording(a).summaryData != nil)

        let off = try SummaryApp(syncTransport: FakeTransport(cloud: FakeCloud()))
        defer { off.cleanUp() }
        await off.launch()
        #expect(off.app.sync != nil && !off.app.settings.syncEnabled)
        let b = try off.record()
        await off.jobs.drain()
        #expect(try off.recording(b).summaryData != nil)
    }

    /// D16: removing the running row from the list drops the job (no failure); a model not in the list is never used.
    @Test func removingTheRowDropsTheJob() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        await s.enqueueHold()
        let id = try s.record()
        s.jobs.pump()
        #expect(await s.holding(id))
        #expect(s.ranking.remove(s.row()) == .saved)
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.current == nil }, "removing the row drops the job")
        #expect(s.jobs.failures.isEmpty)
        #expect(s.jobs.localCapability == .unsupported)
        await s.jobs.drain()
        #expect(try s.recording(id).summaryData == nil, "no row, nothing made")
        #expect(s.jobs.status(of: try s.recording(id)) == .elsewhere(.needsSync))
        // The switch turned off drops an automatic job too.
        await s.enqueueHold()
        #expect(s.ranking.add(s.row()) == .saved)
        #expect(await s.holding(id))
        s.app.settings.autoSummaries = false
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.current == nil })
        #expect(s.jobs.localCapability == .off)
        #expect(s.jobs.failures.isEmpty)
    }

    @Test func atMostFiveRemakesPerPass() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        let ids = try (0..<7).map { try s.record(ago: Double(60 + $0)) }
        await s.jobs.drain()
        for id in ids { #expect(try s.recording(id).summaryData != nil) }
        for id in ids { try s.rename(id, to: "Karan") }
        await s.jobs.drain()   // the changes are seen; the remakes wait 120 s
        let runs = s.jobs.jobsRun
        #expect(runs == 7)
        s.clock.advance(121)
        // Each remake's own write is hashed again and pumps (the hash delay stays zero), so passes follow one another;
        // the budget holds across them.
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs + 5, "ran \(s.jobs.jobsRun - runs)")
        for _ in 0..<3 {
            s.jobs.pump()
            await s.jobs.drain()
        }
        #expect(s.jobs.jobsRun == runs + 5, "more triggers before the gap run nothing more")
        let stale = try ids.filter { id in
            guard let summary = try s.stored(id).summary else { return true }
            return summary.by.inputs != (try s.hash(id))
        }
        #expect(stale.count == 2, "stale \(stale.count) wake \(String(describing: s.jobs.wakeAt))")
        #expect(s.jobs.wakeAt == s.clock.date.addingTimeInterval(SummaryPolicy.remakePassGap))
        #expect(abs(milliseconds(try #require(s.sleeper.requests.last)) - 60_050) <= 2, "\(s.sleeper.requests)")
        // A new recording while the budget is used up: its first summary runs at once; the remakes still wait.
        let fresh = try s.record(ago: 5)
        await s.jobs.drain()
        #expect(try s.stored(fresh).summary != nil, "a first summary never waits for the remake budget")
        #expect(s.jobs.jobsRun == runs + 6, "only the first summary ran")
        #expect(s.jobs.startedJobs.last == fresh)
        #expect(try ids.filter { id in try s.stored(id).summary?.by.inputs != (try s.hash(id)) }.count == 2)
        #expect(s.jobs.wakeAt == s.clock.date.addingTimeInterval(SummaryPolicy.remakePassGap))
        s.clock.advance(59)
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs + 6)
        s.clock.advance(2)
        s.sleeper.fire()   // the wake task pumps
        #expect(await wp3WaitFor(.seconds(60)) { s.jobs.jobsRun == runs + 8 }, "\(s.diagnostics())")
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs + 8)
    }

    // MARK: Review fixes

    @Test func aDeclinedRemakeOfAnOlderRenderingIsWrittenAndNotRepeated() async throws {
        let refuse = JobFlag()
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                refuse.isOn ? .fail(.refusal) : ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let id = try s.record()
        let old = try s.foreignSummary(id, inputs: "h1:older", inputsVersion: SummaryInput.version - 1)
        try s.store(old, on: id)
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == 0, "an older rendering is not stale until an input change is seen")
        try s.rename(id, to: "Karan")
        await s.jobs.drain()
        s.clock.advance(121)
        refuse.set(true)
        await s.jobs.drain()
        guard case .declined(let d) = try s.stored(id) else { Issue.record("the declined remake was not written"); return }
        #expect(d.by.inputs == (try s.hash(id)))
        #expect(d.by.inputsVersion == SummaryInput.version)
        let requests = await s.generator.requests.count
        let runs = s.jobs.jobsRun
        s.clock.advance(600)
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs, "the remake does not repeat")
        #expect(await s.generator.requests.count == requests)
    }

    @Test func aSummaryArrivingBeforeTheJobsFirstLineIsKept() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        let isBusy = s.jobs.isBusy
        s.jobs.isBusy = { true }   // holds automatic jobs while the recording is set up
        let id = try s.record()
        await s.jobs.drain()
        s.jobs.isBusy = isBusy
        // The planner picks the first summary while there is none...
        let job = try #require(await s.jobs.nextJob())
        #expect(job.id == id && job.kind == .first && job.expected == nil)
        // ...and another device's summary is applied before the job's task runs.
        let arrived = try s.foreignSummary(id, title: "From the iPhone")
        try s.store(arrived, on: id)
        await s.jobs.perform(job)
        #expect(try s.stored(id) == .ready(arrived), "the summary that reached iCloud first stays")
        #expect(s.jobs.failures.isEmpty)
    }

    @Test func aRemoteRenameBeforeTheFirstPassWaitsTenMinutes() async throws {
        let cloud = FakeCloud()
        let clock = TestClock()
        let phone = try FakeDevice("phone", cloud: cloud, channel: CaptureChannel.iphone, clock: clock)
        let mac = try FakeDevice("mac", cloud: cloud, channel: CaptureChannel.mac, clock: clock, platform: .mac)
        defer { phone.cleanup(); mac.cleanup() }
        // The phone has an available row (out of the front, so its jobs never start): the 10 minutes apply (final
        // review).
        phone.inFront = false
        _ = phone.startSummaries()
        let id = try phone.record([SyncVoices.karan(1), SyncVoices.liam(2)])
        await phone.sync.enable()
        await mac.sync.enable()
        await settle([phone, mac])
        let first = summaryJobs(on: mac)
        // The Mac's row on top: the Mac makes it at once, the phone's row stays available below it.
        #expect(first.ranking.moveToTop(RowRef(device: first.ranking.selfID, key: .apple)) == .saved)
        await first.drain()
        #expect(mac.recording(id)?.summaryData != nil)
        await settle([phone, mac])
        first.hashes.stopObserving()
        // A relaunch where no pass gets past its first guard (automatic work is held): nothing is hashed yet.
        let jobs = summaryJobs(on: mac)
        let isBusy = jobs.isBusy
        jobs.isBusy = { true }
        await jobs.drain()
        #expect(jobs.hashes.entry(id) == nil)
        _ = try phone.store.nameSpeaker(recordingID: id, key: "S2", as: .newPerson(name: "Liam"), remember: false)
        await settle([phone, mac])
        await jobs.hashes.settle()
        let changedAt = clock.date
        #expect(jobs.hashes.change(id) == .init(origin: .remote, at: changedAt), "the summary's own hash stands in")
        jobs.isBusy = isBusy
        await jobs.drain()
        #expect(jobs.jobsRun == 0)
        #expect(jobs.wakeAt == changedAt.addingTimeInterval(600))
    }

    @Test func theLanguageGuessDeclinesOnlyWhenConfident() {
        #expect(SummaryJobs.confidentLanguage([:]) == nil)
        #expect(SummaryJobs.confidentLanguage(["en": 0.6, "da": 0.3]) == nil)
        #expect(SummaryJobs.confidentLanguage(["da": 0.95, "en": 0.04]) == "da")
        #expect(SummaryJobs.confidentLanguage(["zh-Hans": 0.9]) == "zh")
        #expect(SummaryJobs.confidentLanguage(["und": 0.99]) == nil)
        // The threshold itself counts as confident.
        #expect(SummaryPolicy.languageConfidence == 0.8)
        #expect(SummaryJobs.confidentLanguage(["da": 0.8, "en": 0.2]) == "da")
        #expect(SummaryJobs.confidentLanguage(["da": 0.79, "en": 0.21]) == nil)
    }

    @Test func summariseAgainLeavesAnUnpinnedLanguageToTheModel() async throws {
        let provider = FakeLanguageProvider(supportedLanguages: ["da"],
                                            generator: ScriptedTextGenerator(contextSize: 8192))
        let s = try SummaryApp(provider: provider)
        defer { s.cleanUp() }
        await s.launch()
        let id = try s.record()
        #expect(try s.recording(id).languageRaw == nil)
        await s.jobs.drain()
        // The English conversation is guessed confidently, and this model does not take English: declined at once.
        guard case .declined(let d) = try s.stored(id) else { Issue.record("not declined"); return }
        #expect(d.declined == .language)
        #expect(await s.generator.requests.isEmpty)
        // By hand the guess is not used: the model decides (the fake takes it).
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        guard case .ready(let made) = try s.stored(id) else { Issue.record("by hand was blocked by the guess"); return }
        #expect(made.by.how == .asked)
    }

    @Test func byHandTheModelsOwnLanguageDeclineIsWrittenDeclined() async throws {
        let unsupported = JobFlag()
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                unsupported.isOn ? .fail(.unsupportedLanguage) : ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false   // only work by hand runs
        unsupported.set(true)
        let id = try s.record()
        #expect(try s.recording(id).languageRaw == nil)
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        // No summary yet: the model's own decline on its first call is written, as asked, and is no failure.
        guard case .declined(let d) = try s.stored(id) else { Issue.record("not declined"); return }
        #expect(d.declined == .language)
        #expect(d.by.how == .asked)
        #expect(await s.generator.requests.count == 1, "declined at the first call, nothing else run")
        #expect(s.jobs.failures.isEmpty && s.jobs.retryAt.isEmpty, "a language decline is permanent, not backed off")
        // Over a current ready summary the decline is not written: the ready one stays and the view is told.
        unsupported.set(false)
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        let ready = try s.recording(id).summaryData
        guard case .ready = RecordingSummary.read(ready) else { Issue.record("no ready summary"); return }
        unsupported.set(true)
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        #expect(try s.recording(id).summaryData == ready)
        #expect(s.jobs.askedDeclined[id]?.reason == .language)
        #expect(s.jobs.failures.isEmpty && s.jobs.retryAt.isEmpty)
    }

    @Test func byHandAPinnedUnsupportedLanguageDeclinesBeforeAnyCall() async throws {
        let provider = FakeLanguageProvider(supportedLanguages: ["da"],
                                            generator: ScriptedTextGenerator(contextSize: 8192))
        let s = try SummaryApp(provider: provider)
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false   // only work by hand runs
        let id = try s.record()
        let r = try s.recording(id)
        r.languageRaw = "en"   // pinned by the user
        try s.context.save()
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        guard case .declined(let d) = try s.stored(id) else { Issue.record("not declined"); return }
        #expect(d.declined == .language)
        #expect(d.by.how == .asked)
        #expect(await s.generator.requests.isEmpty, "a pinned language the model does not take is never sent to it")
        #expect(s.jobs.failures.isEmpty)
    }

    @Test func anOlderRenderingNeverStandsInForTheOldHash() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        let isBusy = s.jobs.isBusy
        s.jobs.isBusy = { true }   // no pass gets past its first guard, so no pass hashes anything
        let older = try s.record()
        try s.store(try s.foreignSummary(older, inputs: "h1:older", inputsVersion: SummaryInput.version - 1), on: older)
        let current = try s.record(ago: 30)
        try s.store(try s.foreignSummary(current), on: current)
        await s.jobs.hashes.settle()
        // As after a relaunch: nothing hashed yet, so a save falls back to the stored summary's `by.inputs`.
        for id in [older, current] {
            s.jobs.hashes.forget(id)
            #expect(s.jobs.hashes.entry(id) == nil)
        }
        // Saves that touch the recordings but change no input (the user's titles).
        let olderRecording = try s.recording(older), currentRecording = try s.recording(current)
        olderRecording.title = "Budget"
        currentRecording.title = "Roadmap"
        try s.context.save()
        await s.jobs.hashes.settle()
        #expect(s.jobs.hashes.entry(older) != nil && s.jobs.hashes.entry(current) != nil)
        #expect(s.jobs.hashes.change(older) == nil,
                "an older rendering's inputs hash always differs: it must never stand in for the old hash")
        #expect(s.jobs.hashes.change(current) == nil, "this build's rendering stands in, and it is unchanged")
        s.jobs.isBusy = isBusy
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == 0, "neither summary is stale: no remake")
        #expect(s.jobs.wakeAt == nil)
    }

    @Test func aLaterSavesHashIsNeverOverwrittenByAnEarlierBatch() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        let id = try s.record()
        await s.jobs.drain()
        let calls = SharedCount()
        let latch = OpenLatch()
        s.jobs.hashes.beforeHashing = { _ in
            calls.add()
            if calls.value_ == 1 { await latch.wait() }   // the first batch is slow (a large one)
        }
        let isBusy = s.jobs.isBusy
        s.jobs.isBusy = { true }   // no job runs meanwhile
        try s.rename(id, to: "Ka")
        #expect(await wp3WaitFor(.seconds(60)) { calls.value_ == 1 }, "the first batch is hashing")
        try s.rename(id, to: "Karan")   // saved again while the first batch hashes the older values
        _ = await wp3WaitFor(.milliseconds(300)) { calls.value_ >= 2 }
        #expect(calls.value_ == 1, "the second batch waits for the first")
        #expect(s.jobs.hashes.isDirty(id), "the recording stays dirty until a batch that read its new values ends")
        latch.open()
        await s.jobs.hashes.settle()
        #expect(calls.value_ == 2)
        #expect(!s.jobs.hashes.isDirty(id))
        #expect(s.jobs.hashes.entry(id)?.hash == (try s.hash(id)), "the newest values' hash is kept")
        #expect(s.jobs.hashes.change(id)?.origin == .local)
        s.jobs.hashes.beforeHashing = nil
        s.jobs.isBusy = isBusy
    }

    @Test func theCapabilityReachesTheDeviceRecordAtLaunch() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        let writes = SaveCounter(context: s.context, entity: "LibraryDevice")
        defer { writes.stop() }
        await s.launch()
        let deviceID = try #require(s.store.deviceRecordID)
        func row() -> LibraryDevice? { try? s.store.deviceRow(deviceID) }
        #expect(row()?.summarizerRaw == SummarizerState.ready.rawValue)
        #expect(row()?.summaryModel == s.generator.info.modelID)
        #expect(writes.saves == 1, "the launch write carries the capability")
        // And the report of this device's rows (`model-providers.md` §4 "The reporter").
        let report = try #require(ModelRowCodec.decodeReport(row()?.modelsData))
        #expect(report.auto && report.rows.map(\.k) == ["apple"] && report.rows.first?.s == RowStatus.ready.rawValue)
        // A change of the report is written at most once a minute (`ModelReporter.reportGap`).
        s.clock.advance(ModelReporter.reportGap)
        s.app.settings.autoSummaries = false
        #expect(await wp3WaitFor(.seconds(60)) { row()?.summarizerRaw == SummarizerState.off.rawValue })
        s.clock.advance(ModelReporter.reportGap)
        s.app.settings.autoSummaries = true
        #expect(await wp3WaitFor(.seconds(60)) { row()?.summarizerRaw == SummarizerState.ready.rawValue })
        s.clock.advance(ModelReporter.reportGap)
        // A device that can't run Apple's model has no ready row: unsupported, with no model.
        s.provider.setAvailability(.unavailable(.deviceNotEligible))
        #expect(await wp3WaitFor(.seconds(60)) {
            row()?.summarizerRaw == SummarizerState.unsupported.rawValue && row()?.summaryModel == nil
        })
    }

    @Test func aRecordingDeletedDuringItsJobIsDroppedWithoutFailure() async throws {
        let busy = JobFlag()
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                if request.purpose == .notes { busy.set(true) }
                return ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        let isBusy = s.jobs.isBusy
        s.jobs.isBusy = { busy.isOn || isBusy() }
        let id = try s.record()
        s.jobs.pump()
        #expect(await wp3WaitFor(.seconds(60)) { s.jobs.heldNow == .busy })
        try s.store.delete(id: id)
        busy.set(false)
        s.jobs.isBusy = isBusy
        s.jobs.pump()
        await s.jobs.drain()
        #expect((try? s.store.recording(id)) == nil)
        #expect(s.jobs.failures.isEmpty && s.jobs.retryAt.isEmpty, "a deleted recording is no failure")
        #expect(s.jobs.jobsRun == 1)
    }

    @Test func noDeviceIDYetBacksOffAsATransientFailure() async throws {
        let s = try SummaryApp(installID: "")
        defer { s.cleanUp() }
        await s.launch()
        #expect(s.store.deviceRecordID == nil)
        let id = try s.record()
        await s.jobs.drain()
        // No row is to blame (D14): the job backs off, naming none.
        #expect(s.jobs.failures.isEmpty)
        #expect(s.jobs.jobFailures[id] == 1)
        #expect(s.jobs.jobBackoff[id] == s.clock.date.addingTimeInterval(60))
        #expect(try s.recording(id).summaryData == nil, "nothing written")
        #expect(await s.generator.requests.isEmpty)
    }

    @Test func iPhoneByHandWaitsForTheFront() async throws {
        let s = try SummaryApp(platform: .iPhone, phased: true)
        defer { s.cleanUp() }
        await s.launch()
        s.app.followActivity(.background)
        let id = try s.record()
        s.jobs.summariseNow(id)
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == 0, "by hand included, nothing starts out of the front")
        #expect(s.jobs.asked == [id], "the request stays in line")
        await s.app.onPhase(.active)
        #expect(await wp3WaitFor(.seconds(60)) { (try? s.recording(id).summaryData) != nil }, "\(s.diagnostics())")
        guard case .ready(let made) = try s.stored(id) else { Issue.record("no summary"); return }
        #expect(made.by.how == .asked)
    }
}
