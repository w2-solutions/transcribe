import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The always-on test doubles: the scripted capture (`swift test`), the fake capture (UI tests and fake-engine runs),
/// the buffer seed and `FakeSpeechEngine.startAlwaysOn`. Every one writes real segment files.
@Suite("FakeAlwaysOnCapture")
final class FakeAlwaysOnCaptureTests {
    let dir: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("fake-always-on-\(UUID().uuidString)", isDirectory: true)
    let clock = TestClock()

    init() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    var request: AlwaysOnRequest { AlwaysOnRequest(directory: dir, now: { [clock] in clock.date }) }

    /// Everything the capture sent, once its stream has finished (after `stop()`).
    static func drain(_ capture: any AlwaysOnCapture) async -> [AlwaysOnEvent] {
        var out: [AlwaysOnEvent] = []
        for await e in capture.events { out.append(e) }
        return out
    }

    /// Frames of a segment file as Int16 samples.
    static func frames(url: URL, firstFrame: Int, count: Int) throws -> [Int16] {
        let data = try WAVFrameReader.read(url: url, firstFrame: firstFrame, count: count)
        return data.withUnsafeBytes { raw in
            stride(from: 0, to: raw.count - 1, by: 2).map { Int16(bitPattern: UInt16(raw[$0]) | UInt16(raw[$0 + 1]) << 8) }
        }
    }

    /// Polls (real time, at most `timeout`) until `condition` holds.
    static func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    static func closed(_ events: [AlwaysOnEvent]) -> [BufferSegment] {
        events.compactMap { if case .segmentClosed(let s) = $0 { s } else { nil } }
    }

    /// Waits (real time, at most `timeout`) until the capture sends an event matching `match`; returns every event
    /// seen up to and including it, or nil on timeout.
    static func waitFor(_ capture: any AlwaysOnCapture, timeout: TimeInterval = 5,
                        _ match: @escaping @Sendable (AlwaysOnEvent) -> Bool) async -> [AlwaysOnEvent]? {
        await withTaskGroup(of: [AlwaysOnEvent]?.self) { group in
            group.addTask {
                var seen: [AlwaysOnEvent] = []
                for await e in capture.events {
                    seen.append(e)
                    if match(e) { return seen }
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(Int(timeout * 1000)))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: ScriptedAlwaysOnCapture

    @Test func scriptedCaptureWritesRealSegmentsWhoseNamesParse() async throws {
        let capture = ScriptedAlwaysOnCapture(request: request)
        let closedByPush = await capture.push(seconds: 130)
        #expect(closedByPush.count == 2)
        let last = try #require(await capture.stop())
        #expect(await capture.stop() == nil, "stop is idempotent")
        #expect(capture.calls == ["start", "stop", "stop"])

        let events = await Self.drain(capture)
        guard case .started(let detail) = events.first else { Issue.record("no .started first"); return }
        #expect(detail?.input == CaptureDetail.Input.fake)
        #expect(Self.closed(events) == closedByPush)

        let all = closedByPush + [last]
        #expect(all.map(\.frames) == [AlwaysOnBuffer.segmentFrames, AlwaysOnBuffer.segmentFrames, 160_000])
        for segment in all {
            let parsed = try #require(SegmentName.parse(segment.name))
            #expect(parsed.start == segment.start && parsed.run == segment.run && parsed.seq == segment.seq)
        }
        // On disk exactly as the writer reported, and one contiguous run that starts at the first chunk's wall time.
        let scanned = BufferIndex.scan(dir)
        #expect(scanned.unknown.isEmpty)
        #expect(scanned.segments.sorted() == all)
        #expect(Set(all.map(\.run)).count == 1)
        #expect(all.map(\.seq) == [0, 1, 2])
        #expect(all[1].start == all[0].end && all[2].start == all[1].end)
        #expect(abs(all[0].start.timeIntervalSince(clock.date.addingTimeInterval(-0.1))) < 0.001)
        // Real audio: the tone, not zeros.
        let samples = try Self.frames(url: dir.appendingPathComponent(last.name), firstFrame: 0, count: 16_000)
        #expect(samples.contains { $0 != 0 })
    }

    @Test func aFrozenClockStillGivesUniqueNamesAcrossRolls() async throws {
        let capture = ScriptedAlwaysOnCapture(request: request)    // the clock never moves in this test
        var names: [String] = []
        for _ in 0 ..< 5 {
            await capture.push(seconds: 1)
            names.append(try #require(await capture.roll()).name)
        }
        await capture.push(seconds: 1)
        names.append(try #require(await capture.stop()).name)
        #expect(Set(names).count == 6)
        #expect(names.allSatisfy { SegmentName.parse($0) != nil })
        #expect(BufferIndex.scan(dir).segments.count == 6)
        #expect(capture.calls == ["start", "roll", "roll", "roll", "roll", "roll", "stop"])
        #expect(await capture.roll() == nil, "nothing open after stop")
    }

    @Test func pushWithAHostJumpStartsANewRun() async throws {
        let capture = ScriptedAlwaysOnCapture(request: request)
        await capture.push(seconds: 2)
        clock.advance(2)
        let small = await capture.push(seconds: 2, hostJump: 0.1)     // within the 0.25 s tolerance: the same run
        #expect(small.isEmpty)
        clock.advance(2)
        let closed = await capture.push(seconds: 2, hostJump: 5)
        #expect(closed.count == 1, "the jump closes the run's segment")
        #expect(closed.first?.frames == 64_000)
        let second = try #require(await capture.stop())
        #expect(second.run != closed.first?.run)
        #expect(second.seq == 0 && second.frames == 32_000)
        #expect(Set(BufferIndex.scan(dir).segments.map(\.run)).count == 2)
        #expect(Self.closed(await Self.drain(capture)) == closed)
    }

    @Test func aClockAdvancedByThePushedAudioKeepsOneRunAndAJumpAheadBreaksIt() async throws {
        let capture = ScriptedAlwaysOnCapture(request: request)
        for _ in 0 ..< 3 {
            await capture.push(seconds: 10)
            clock.advance(10)
        }
        #expect(BufferIndex.scan(dir).segments.count == 1)
        clock.advance(30)                                            // 30 s with no audio (a silent suspension)
        let closed = await capture.push(seconds: 1)
        #expect(closed.count == 1 && closed.first?.frames == 480_000)
        _ = await capture.stop()
        #expect(Set(BufferIndex.scan(dir).segments.map(\.run)).count == 2)
    }

    @Test func failNextResumeThrowsOnce() async throws {
        let capture = ScriptedAlwaysOnCapture(request: request)
        await capture.push(seconds: 3)
        await capture.send(.interrupted)
        #expect(capture.isPaused)
        #expect(await capture.push(seconds: 3).isEmpty)
        #expect(BufferIndex.scan(dir).segments.map(\.frames) == [48_000], "nothing is written while interrupted")

        capture.failNextResume(.needsForeground)
        await #expect(throws: AlwaysOnFailure.needsForeground) { try await capture.resume() }
        #expect(capture.isPaused)
        try await capture.resume()
        #expect(!capture.isPaused)
        await capture.push(seconds: 1)
        try await capture.resume()                                   // a resume always starts a new run
        _ = await capture.stop()
        #expect(capture.calls == ["start", "resume", "resume", "resume", "stop"])

        let events = await Self.drain(capture)
        // The interruption closed the open segment first, as the real capture does.
        let interrupted = try #require(events.firstIndex(of: .interrupted))
        guard case .segmentClosed(let s) = events[interrupted - 1] else { Issue.record("no segment before .interrupted"); return }
        #expect(s.frames == 48_000)
        #expect(Set(BufferIndex.scan(dir).segments.map(\.run)).count == 2)
    }

    @Test func sentEventsArePassedOnAndEndedStopsTheAudio() async throws {
        let capture = ScriptedAlwaysOnCapture(request: request, sendsStarted: false)
        await capture.push(seconds: 1)
        await capture.send(.interruptionEnded(shouldResume: false))
        await capture.send(.stalled)                                 // closes the open segment first
        await capture.push(seconds: 1)
        await capture.send(.ended(.mediaServicesReset))
        #expect(capture.isFinished)
        #expect(await capture.push(seconds: 1).isEmpty)
        #expect(await capture.stop() == nil, "the end closed the segment")
        let events = await Self.drain(capture)
        #expect(events.count == 5)
        #expect(events[0] == .interruptionEnded(shouldResume: false))
        #expect(events[2] == .stalled && events[4] == .ended(.mediaServicesReset))
        #expect(Self.closed(events).map(\.frames) == [16_000, 16_000])
    }

    @Test func lowStorageAtAFlushEndsTheCaptureAndSendsTheClosedSegment() async throws {
        let capture = ScriptedAlwaysOnCapture(request: request, freeBytes: { _ in 1_000 })
        await capture.push(seconds: 8)                               // the first header flush is at 5 s
        #expect(capture.isFinished)
        _ = await capture.stop()
        let events = await Self.drain(capture)
        #expect(events.last == .ended(.lowStorage))
        #expect(Self.closed(events).map(\.frames) == [80_000])
        #expect(BufferIndex.scan(dir).segments.map(\.frames) == [80_000])
    }

    @Test func aWriteErrorNeverSendsARolledSegmentAgain() async throws {
        let capture = ScriptedAlwaysOnCapture(request: request, freeBytes: { _ in 1_000 })
        await capture.push(seconds: 1)
        let rolled = try #require(await capture.roll())             // known to the owner through roll()'s result
        clock.advance(1)
        let late = await capture.push(seconds: 6)                    // the new run's first flush finds no room
        #expect(capture.isFinished)
        _ = await capture.stop()
        let events = await Self.drain(capture)
        #expect(late.map(\.frames) == [80_000])
        #expect(Self.closed(events) == late, "only the segment the error closed is sent, never the rolled one")
        #expect(!Self.closed(events).contains(rolled))
        #expect(events.last == .ended(.lowStorage))
    }

    @Test func onCallIsAwaitedInOrder() async throws {
        let log = Log()
        let capture = ScriptedAlwaysOnCapture(request: request, onCall: { await log.add($0) })
        await capture.push(seconds: 1)
        _ = await capture.roll()
        try await capture.resume()
        _ = await capture.stop()
        #expect(await log.entries == ["roll", "resume", "stop"])
    }

    actor Log {
        var entries: [String] = []
        func add(_ e: String) { entries.append(e) }
    }

    // MARK: AlwaysOnSeed

    @Test func theSeedWritesNSegmentsEndingAtTheDate() throws {
        let end = Date(timeIntervalSince1970: 1_800_000_123.4567)
        let written = try AlwaysOnSeed.writeBuffer(minutes: 7, endingAt: end, directory: dir)
        let scanned = BufferIndex.scan(dir).segments.sorted()
        #expect(scanned == written)
        #expect(scanned.count == 7)
        #expect(Set(scanned.map(\.run)).count == 1)
        #expect(scanned.map(\.seq) == Array(0 ..< 7))
        #expect(scanned.allSatisfy { $0.frames == AlwaysOnBuffer.segmentFrames })
        for (a, b) in zip(scanned, scanned.dropFirst()) { #expect(b.start == a.end) }
        #expect(abs(try #require(scanned.last).end.timeIntervalSince(SegmentName.canonical(end))) < 1e-6)
        #expect(abs(try #require(scanned.last).end.timeIntervalSince(end)) <= 0.0005)
        // Speech-like: turns of tone with silence between them.
        let samples = try Self.frames(url: dir.appendingPathComponent(scanned[0].name), firstFrame: 0,
                                              count: 7 * 16_000)
        #expect(samples[0 ..< 96_000].contains { $0 != 0 })
        #expect(samples[96_000 ..< 112_000].allSatisfy { $0 == 0 })
        #expect(try AlwaysOnSeed.writeBuffer(minutes: 0, endingAt: end, directory: dir).isEmpty)
    }

    @Test func theSeedCreatesItsFolder() throws {
        let inner = dir.appendingPathComponent("AlwaysOn", isDirectory: true)
        try AlwaysOnSeed.writeBuffer(minutes: 1, endingAt: clock.date, directory: inner)
        #expect(BufferIndex.scan(inner).segments.count == 1)
    }

    // MARK: FakeSpeechEngine.startAlwaysOn

    static func engine(mic: String = "granted", fact: String? = nil,
                       factory: (@Sendable (AlwaysOnRequest) -> any AlwaysOnCapture)? = nil) -> FakeSpeechEngine {
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting],
                                  environment: [LaunchConfig.envMic: mic])
        return FakeSpeechEngine(config: config, script: FakeScript.named(.newVoices), alwaysOnFact: fact,
                                alwaysOnFactory: factory)
    }

    @Test func startAlwaysOnRefusesWhenTheMicrophoneIsDeniedAndUsesTheFactory() async throws {
        let made = Made()
        let factory: @Sendable (AlwaysOnRequest) -> any AlwaysOnCapture = { req in
            let c = ScriptedAlwaysOnCapture(request: req)
            made.set(c)
            return c
        }
        for mic in ["denied", "undetermined"] {
            let refusing = Self.engine(mic: mic, factory: factory)
            await #expect(throws: AlwaysOnFailure.micDenied) { _ = try await refusing.startAlwaysOn(self.request) }
            #expect(await refusing.callCount("startAlwaysOn") == 0)
        }
        #expect(made.capture == nil)

        let engine = Self.engine(factory: factory)
        let capture = try await engine.startAlwaysOn(request)
        #expect(capture === made.capture)
        #expect(await engine.callCount("startAlwaysOn") == 1)
        #expect(await engine.callLog == ["startAlwaysOn"])
        _ = await capture.stop()
    }

    final class Made: @unchecked Sendable {
        private let lock = NSLock()
        private var value: ScriptedAlwaysOnCapture?
        var capture: ScriptedAlwaysOnCapture? { lock.withLock { value } }
        func set(_ c: ScriptedAlwaysOnCapture) { lock.withLock { value = c } }
    }

    @Test func startAlwaysOnHoldsInTheHookBeforeMakingTheCapture() async throws {
        let engine = Self.engine(factory: { ScriptedAlwaysOnCapture(request: $0) })
        let gate = AsyncStream<Void>.makeStream()
        await engine.setAlwaysOnBeforeStart { for await _ in gate.stream { return } }
        let req = request
        let start = Task { try await engine.startAlwaysOn(req) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await engine.callCount("startAlwaysOn") == 1)
        gate.continuation.yield()
        let capture = try await start.value
        #expect(capture is ScriptedAlwaysOnCapture)
        _ = await capture.stop()
    }

    // MARK: FakeAlwaysOnCapture

    @Test func theFakeCaptureWritesAudioInRealTime() async throws {
        let engine = Self.engine()                                     // uiTesting: instant speed
        let real = AlwaysOnRequest(directory: dir, now: { Date() })
        let began = ContinuousClock.now
        let capture = try await engine.startAlwaysOn(real)
        #expect(capture is FakeAlwaysOnCapture)
        try await Task.sleep(for: .milliseconds(1_200))
        let segment = try #require(await capture.stop())
        let elapsed = ContinuousClock.now - began
        let elapsedFrames = Int(Double(elapsed.components.seconds) * 16_000
                                + Double(elapsed.components.attoseconds) / 1e18 * 16_000)
        // Real time's worth of audio, less the time since the last tick (0.1 s apart at instant speed); never more.
        // (A tick held up by over a second would start a new run, so count every segment.)
        let segments = BufferIndex.scan(dir).segments
        #expect(segments.contains(segment))
        let total = segments.map(\.frames).reduce(0, +)
        #expect(total <= elapsedFrames)
        #expect(total >= 8_000)
        let events = await Self.drain(capture)
        guard case .started(let detail) = events.first else { Issue.record("no .started"); return }
        #expect(detail?.input == FakeAlwaysOnCapture.input)
        #expect(await engine.callLog == ["startAlwaysOn", "alwaysOn.stop"])
    }

    @Test func nothingIsWrittenAfterTheFakeCaptureStops() async throws {
        let engine = Self.engine()                                     // instant speed: a tick every 0.1 s
        for _ in 0 ..< 3 {
            let earlierRuns = Set(BufferIndex.scan(dir).segments.map(\.run))
            let capture = try await engine.startAlwaysOn(AlwaysOnRequest(directory: dir, now: { Date() }))
            try await Task.sleep(for: .milliseconds(350))
            // Stop only once a tick has written this capture's audio: in a full parallel `swift test` the ticker can
            // go without a turn for longer than the 350 ms (the stop() below would then rightly return nil).
            #expect(await Self.waitUntil {
                BufferIndex.scan(self.dir).segments.contains { !earlierRuns.contains($0.run) && $0.frames > 0 }
            }, "the capture wrote audio")
            let last = try #require(await capture.stop())
            let atStop = BufferIndex.scan(dir).segments.sorted()
            #expect(atStop.contains(last), "the last tick's audio is in the segment stop() returns")
            try await Task.sleep(for: .milliseconds(300))
            #expect(BufferIndex.scan(dir).segments.sorted() == atStop, "no file opened or grown after stop()")
            #expect(await capture.roll() == nil)
        }
    }

    @Test func theFakeCapturePlaysACallAndResumes() async throws {
        let engine = Self.engine(fact: "call")
        let capture = try await engine.startAlwaysOn(AlwaysOnRequest(directory: dir, now: { Date() }))
        let seen = try #require(await Self.waitFor(capture) { $0 == .interrupted })
        // The open segment was closed before the interruption.
        #expect(seen.count >= 3)
        #expect(Self.closed(seen).count == 1)
        try await capture.resume()
        try await Task.sleep(for: .milliseconds(600))
        let after = try #require(await capture.stop())
        #expect(after.frames > 0 && after.seq == 0)
        await #expect(throws: AlwaysOnFailure.other("capture ended")) { try await capture.resume() }
        #expect(Set(BufferIndex.scan(dir).segments.map(\.run)).count == 2)
        #expect(await engine.callLog == ["startAlwaysOn", "alwaysOn.resume", "alwaysOn.stop", "alwaysOn.resume"])
    }

    @Test func theFakeCapturePlaysMicSilentWithZeros() async throws {
        let engine = Self.engine(fact: " micSilent ")
        let capture = try await engine.startAlwaysOn(AlwaysOnRequest(directory: dir, now: { Date() }))
        #expect(await Self.waitFor(capture) { $0 == .silent } != nil)
        try await Task.sleep(for: .milliseconds(600))
        let segment = try #require(await capture.stop())
        let tail = try Self.frames(url: dir.appendingPathComponent(segment.name),
                                           firstFrame: segment.frames - 3_200, count: 3_200)
        #expect(tail.allSatisfy { $0 == 0 })
    }

    @Test func startFailuresComeFromTheFact() async throws {
        for (fact, failure) in [("noBuiltInMic", AlwaysOnFailure.noBuiltInMic), ("cannotMix", .cannotMix)] {
            let engine = Self.engine(fact: fact)
            await #expect(throws: failure) { _ = try await engine.startAlwaysOn(self.request) }
        }
        #expect(BufferIndex.scan(dir).segments.isEmpty)
        // Facts the capture does not play (the conditions' and the environment's) and unknown ones start normally.
        for fact in ["lowPower", "hot", "storage", "otherCopy", "nonsense"] {
            let capture = try await Self.engine(fact: fact).startAlwaysOn(request)
            _ = await capture.stop()
        }
        #expect(FakeAlwaysOnFact(raw: "call") == .call)
        #expect(FakeAlwaysOnFact(raw: "nonsense") == nil && FakeAlwaysOnFact(raw: nil) == nil)
        #expect(FakeAlwaysOnFact.allCases.count == 8)
    }
}
