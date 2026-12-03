import Foundation
import SwiftData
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
        #expect(s.jobs.askedDeclined[id] == .refused)
        #expect(try s.recording(id).autoTitle == "Conversation summary")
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
        s.conditions.thermal = .nominal
        s.jobs.pump()
        await s.jobs.drain()
        #expect(try s.recording(c).summaryData != nil)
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
        #expect(s.jobs.failures[id] == 1)
        #expect(s.jobs.retryAt[id] == s.clock.date.addingTimeInterval(60))
        #expect(s.jobs.status(of: try s.recording(id)) == .failed(.unknown, canRetry: true))
        #expect(s.jobs.wakeAt == s.clock.date.addingTimeInterval(60))
        #expect(try s.recording(id).summaryData == nil, "a transient failure writes nothing")
        let runs = s.jobs.jobsRun
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs, "it waits out the backoff")
        s.clock.advance(61)
        await s.jobs.drain()
        #expect(s.jobs.failures[id] == 2)
        #expect(s.jobs.retryAt[id] == s.clock.date.addingTimeInterval(600))

        // A relaunch: new jobs over the same store remember nothing.
        failing.set(false)
        s.jobs.hashes.stopObserving()
        let relaunched = SummaryJobs(store: s.store, settings: s.app.settings, providers: s.jobs.providers, sync: nil,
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
        let id = try phone.record([SyncVoices.karan(1), SyncVoices.liam(2)])
        await phone.sync.enable()
        await mac.sync.enable()
        await settle([phone, mac])
        let jobs = summaryJobs(on: mac)
        await jobs.drain()
        #expect(mac.recording(id)?.summaryData != nil)
        await settle([phone, mac])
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

    @Test func unsettledRecordingsWait() async throws {
        let cloud = FakeCloud()
        let mac = try FakeDevice("mac", cloud: cloud, channel: CaptureChannel.mac, platform: .mac)
        defer { mac.cleanup() }
        await mac.sync.enable()
        let jobs = summaryJobs(on: mac)
        let id = try mac.record([SyncVoices.karan(1), SyncVoices.liam(2)])
        await jobs.drain()
        #expect(!(mac.sync.isSettled(recordingID: id)))
        #expect(mac.recording(id)?.summaryData == nil, "the recording has not reached iCloud")
        #expect(jobs.status(of: try #require(mac.recording(id))) == .held(.namesChanging))
        await mac.sync.syncNow()
        #expect(await wp3WaitFor(.seconds(600)) { mac.recording(id)?.summaryData != nil })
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

    @Test func providerChangeDropsTheJob() async throws {
        let s = try SummaryApp(arguments: [LaunchConfig.argShowModelProviders])
        defer { s.cleanUp() }
        await s.launch()
        #expect(s.app.providers?.showsChoice == true)
        await s.enqueueHold()
        let id = try s.record()
        s.jobs.pump()
        #expect(await s.holding(id))
        s.app.settings.languageProvider = .localServer
        #expect(await wp3WaitFor(.seconds(600)) { s.jobs.current == nil }, "a provider change drops the job")
        #expect(s.jobs.failures.isEmpty)
        #expect(s.jobs.localCapability == .unsupported)
        await s.jobs.drain()
        #expect(try s.recording(id).summaryData == nil, "a stub makes nothing")
        #expect(s.jobs.status(of: try s.recording(id)) == .elsewhere(.needsSync))
        // The switch turned off drops an automatic job too.
        await s.enqueueHold()
        s.app.settings.languageProvider = .apple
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
        // Saves no longer pump at once, so this drain is one pass.
        s.jobs.hashes.delay = .seconds(3_600)
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs + 5, "ran \(s.jobs.jobsRun - runs)")
        let stale = try ids.filter { id in
            guard let summary = try s.stored(id).summary else { return true }
            return summary.by.inputs != (try s.hash(id))
        }
        #expect(stale.count == 2, "stale \(stale.count) wake \(String(describing: s.jobs.wakeAt))")
        #expect(s.jobs.wakeAt == s.clock.date.addingTimeInterval(SummaryPolicy.remakePassGap))
        await s.jobs.hashes.settle()
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == runs + 7)
    }
}
