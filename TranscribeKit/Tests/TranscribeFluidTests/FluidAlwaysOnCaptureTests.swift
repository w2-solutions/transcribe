import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFluid

/// `FluidAlwaysOnCapture` over a scripted stamped source: no microphone, real segment files in a temp folder. The wall
/// clock is frozen unless a test moves it (a frozen clock never breaks a run, so runs break only on host jumps,
/// events and resumes), and the ticker's sleeper is a gate the test opens tick by tick.
struct FluidAlwaysOnCaptureTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    struct Rig {
        let dir: URL
        let clock = WallClock(FluidAlwaysOnCaptureTests.t0)
        let source: AlwaysOnTestSource
        let gate: TickGate
        let sleeping: SleepingLog
        let capture: FluidAlwaysOnCapture
        let log: EventLog

        /// `sleepingInitial`: the process's SleepingIsAllowed before the capture starts (0 blocks idle sleep during
        /// audio IO, 1 allows it).
        init(freeBytes: @escaping @Sendable (URL) -> Int64? = { _ in .max },
             startError: (any Error)? = nil, sendDuringStart: Bool = false, sleepingInitial: UInt32 = 0) throws {
            sleeping = SleepingLog(initial: sleepingInitial)
            dir = FileManager.default.temporaryDirectory.appendingPathComponent("ao-fluid-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            source = AlwaysOnTestSource(startError: startError, sendDuringStart: sendDuringStart)
            gate = TickGate(clock: clock)
            let clock = self.clock, gate = self.gate, sleeping = self.sleeping
            let request = AlwaysOnRequest(directory: dir, now: { clock.now })
            capture = FluidAlwaysOnCapture(
                request: request, source: source, recorder: BufferRecorder(directory: dir, freeBytes: freeBytes),
                sleeper: { _ in await gate.sleep() },
                sleeping: FluidAlwaysOnCapture.SleepingControl(read: { sleeping.value }, set: { sleeping.set($0) }))
            log = EventLog(capture.events)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: dir) }

        var closed: [BufferSegment] {
            log.events.compactMap { if case .segmentClosed(let s) = $0 { s } else { nil } }
        }
    }

    // MARK: Audio into segments

    @Test func oneHundredThirtySecondsGiveTwoContiguousSegments() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(seconds: 130)
        try await rig.log.waitFor { $0.closedCount == 2 }
        let open = await rig.capture.stop()
        let closed = rig.closed
        #expect(closed.count == 2)
        #expect(rig.log.events.first == .started(AlwaysOnTestSource.detail))
        let all = closed + [try #require(open)]
        #expect(Set(all.map(\.run)).count == 1)
        #expect(all.map(\.seq) == [0, 1, 2])
        #expect(all[1].start == all[0].end)
        #expect(all[2].start == all[1].end)
        #expect(all.map(\.frames) == [960_000, 960_000, 160_000])
        #expect(all.reduce(0) { $0 + $1.frames } == 130 * 16_000)
        // The run starts at the wall time of its first sample (the arrival time minus the chunk's length).
        #expect(all[0].start == SegmentName.canonical(Self.t0.addingTimeInterval(-0.1)))
        // What is on disk is what the events said.
        #expect(BufferIndex.scan(rig.dir).segments.sorted() == all.sorted())
    }

    @Test func eventsDuringTheStartFollowStarted() async throws {
        let rig = try Rig(sendDuringStart: true)
        defer { rig.cleanUp() }
        try await rig.capture.start()
        try await rig.log.waitFor { $0.events.contains(.interrupted) }
        let events = rig.log.events
        #expect(events.count == 3)
        #expect(events.first == .started(AlwaysOnTestSource.detail))
        guard case .segmentClosed(let segment) = events[1] else {
            Issue.record("expected the closed segment after .started, got \(events)")
            return
        }
        #expect(segment.frames == 8_000)
        #expect(events[2] == .interrupted)
        _ = await rig.capture.stop()
    }

    @Test func aHostJumpStartsANewRun() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(seconds: 2)
        await rig.source.jumpHost(by: 0.3)
        await rig.source.send(seconds: 1)
        try await rig.log.waitFor { $0.closedCount == 1 }
        let second = try #require(await rig.capture.stop())
        let first = try #require(rig.closed.first)
        #expect(first.frames == 32_000)
        #expect(second.frames == 16_000)
        #expect(second.run != first.run)
        #expect(second.seq == 0)
    }

    // MARK: Events

    @Test func anInterruptionPausesAndClosesTheSegmentFirst() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(seconds: 2)
        await rig.source.send(event: .interrupted)
        try await rig.log.waitFor { $0.events.contains(.interrupted) }
        let events = rig.log.events
        #expect(events.count == 3)
        #expect(events.first == .started(AlwaysOnTestSource.detail))
        guard case .segmentClosed(let segment) = events[1] else {
            Issue.record("expected the segment to close before .interrupted, got \(events)")
            return
        }
        #expect(segment.frames == 32_000)
        #expect(events[2] == .interrupted)
        #expect(await rig.source.calls == ["start", "pause"])

        // Audio delivered while interrupted is never written.
        await rig.source.deliverIgnoringPause(seconds: 1)
        await rig.source.send(event: .interruptionEnded(shouldResume: true))
        try await rig.log.waitFor { $0.events.contains(.interruptionEnded(shouldResume: true)) }
        #expect(await rig.capture.roll() == nil)

        // A resume starts a new run.
        try await rig.capture.resume()
        await rig.source.send(seconds: 1)
        let after = try #require(await rig.capture.stop())
        #expect(after.run != segment.run)
        #expect(after.frames == 16_000)
        #expect(await rig.source.calls == ["start", "pause", "resume", "stop"])
    }

    @Test func audioThatArrivesWhileTheSourceResumesIsKept() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(event: .interrupted)
        try await rig.log.waitFor { $0.events.contains(.interrupted) }
        // A real engine can deliver its first chunk before resume() is back on the capture's actor.
        await rig.source.deliverOnNextResume(seconds: 0.5)
        try await rig.capture.resume()
        await rig.source.send(seconds: 0.5)
        let after = try #require(await rig.capture.stop())
        #expect(after.frames == 16_000)
        #expect(after.seq == 0)
    }

    @Test func resumeFailuresMapThroughTheSessionErrorTable() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(event: .interrupted)
        try await rig.log.waitFor { $0.events.contains(.interrupted) }

        await rig.source.failNextResume(MicrophoneSessionError(code: AudioSessionErrorTable.cannotStartRecording,
                                                               message: "!rec"))
        await #expect(throws: AlwaysOnFailure.needsForeground) { try await rig.capture.resume() }
        await rig.source.failNextResume(MicrophoneSessionError(code: AudioSessionErrorTable.insufficientPriority,
                                                               message: "!pri"))
        await #expect(throws: AlwaysOnFailure.callInProgress) { try await rig.capture.resume() }
        await rig.source.failNextResume(MicrophoneSessionError(code: AudioSessionErrorTable.cannotInterruptOthers,
                                                               message: "!int"))
        await #expect(throws: AlwaysOnFailure.needsForeground) { try await rig.capture.resume() }
        await rig.source.failNextResume(MicrophoneSessionError(code: AudioSessionErrorTable.siriIsRecording,
                                                               message: "siri"))
        await #expect(throws: AlwaysOnFailure.callInProgress) { try await rig.capture.resume() }
        await rig.source.failNextResume(AlwaysOnFailure.notBuiltIn)
        await #expect(throws: AlwaysOnFailure.notBuiltIn) { try await rig.capture.resume() }
        await rig.source.failNextResume(MicrophoneSessionError(code: -50, message: "param"))
        await #expect(throws: AlwaysOnFailure.other("OSStatus -50")) { try await rig.capture.resume() }

        // Still interrupted after the failures: the next resume works.
        try await rig.capture.resume()
        await rig.source.send(seconds: 1)
        #expect(await rig.capture.stop()?.frames == 16_000)
    }

    @Test func aStallIsSentOnceAfterThreeSecondsWithoutAudio() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(seconds: 1)
        try await rig.log.waitFor { _ in await rig.capture.openSegment?.frames == 16_000 }

        // Three ticks of 1 s: exactly 3 s without audio is not a stall yet. A marker sent after the third tick's check
        // reaches the log after anything that check sent.
        await rig.gate.allow(3)
        await rig.gate.waitUntilWaiting(afterTicks: 3)
        await rig.source.send(event: .interruptionEnded(shouldResume: false))
        try await rig.log.waitFor { $0.events.contains(.interruptionEnded(shouldResume: false)) }
        #expect(!rig.log.events.contains(.stalled))

        // The fourth tick stalls; later ticks without audio send nothing more.
        await rig.gate.allow(7)
        await rig.gate.waitUntilWaiting(afterTicks: 10)
        await rig.source.send(event: .interruptionEnded(shouldResume: true))
        try await rig.log.waitFor { $0.events.contains(.interruptionEnded(shouldResume: true)) }
        let events = rig.log.events
        #expect(events.filter { $0 == .stalled }.count == 1)
        // The segment was closed before the stall was sent.
        let stallIndex = try #require(events.firstIndex(of: .stalled))
        #expect(events[..<stallIndex].contains { if case .segmentClosed = $0 { true } else { false } })

        // Audio again, then another silence: a second stall.
        await rig.source.send(seconds: 1)
        try await rig.log.waitFor { _ in await rig.capture.openSegment?.frames == 16_000 }
        await rig.gate.allow(4)
        await rig.gate.waitUntilWaiting(afterTicks: 14)
        _ = await rig.capture.stop()
        try await rig.log.waitFor { $0.finished }
        #expect(rig.log.events.filter { $0 == .stalled }.count == 2)
    }

    /// Audio is dated when the source delivered it: a consumer that only reads it 10 s later (here, behind a slow
    /// detail at start) never moves the run's start.
    @Test func audioIsDatedWhenItArrivedNotWhenItIsWritten() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        await rig.source.deliverDuringStart(seconds: 1)
        await rig.source.holdNextDetail()
        let capture = rig.capture
        let start = Task { try await capture.start() }
        try await rig.log.waitFor { _ in await rig.source.isHoldingDetail }
        rig.clock.advance(10)
        await rig.source.releaseDetail()
        try await start.value
        try await rig.log.waitFor { _ in await rig.capture.openSegment?.frames == 16_000 }
        let open = try #require(await rig.capture.stop())
        #expect(open.seq == 0)
        #expect(open.start == SegmentName.canonical(Self.t0.addingTimeInterval(-0.1)))
    }

    /// Audio that keeps arriving while a slow write holds the consumer is not a stall: the ticker counts from the last
    /// delivery.
    @Test func audioWaitingBehindASlowWriteIsNotAStall() async throws {
        let space = BlockingFreeSpace()
        let rig = try Rig(freeBytes: { space.check($0) })
        defer { rig.cleanUp() }
        try await rig.capture.start()
        space.arm()
        await rig.source.send(seconds: 5)          // the 5 s header flush reads the free space, which blocks
        try await rig.log.waitFor { _ in space.isBlocked }
        for tick in 1...5 {
            await rig.gate.allow(1)
            await rig.gate.waitUntilWaiting(afterTicks: tick)
            await rig.source.send(seconds: 0.1)
        }
        space.release()
        try await rig.log.waitFor { _ in await rig.capture.openSegment?.frames == 88_000 }
        _ = await rig.capture.stop()
        try await rig.log.waitFor { $0.finished }
        #expect(!rig.log.events.contains(.stalled))
    }

    @Test func aStartThatNeverDeliversStalls() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.gate.allow(4)
        await rig.gate.waitUntilWaiting(afterTicks: 4)
        _ = await rig.capture.stop()
        try await rig.log.waitFor { $0.finished }
        #expect(rig.log.events == [.started(AlwaysOnTestSource.detail), .stalled])
    }

    #if os(macOS)
    @Test func tenSecondsOfZerosIsSilent() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(seconds: 9.9, silent: true)
        await rig.source.send(seconds: 0.1, silent: true)
        await rig.source.send(seconds: 5, silent: true)
        try await rig.log.waitFor { $0.events.contains(.silent) }
        let open = try #require(await rig.capture.stop())
        #expect(rig.log.events.filter { $0 == .silent }.count == 1)
        // The zeros were still written.
        #expect(open.frames == 15 * 16_000)
    }

    @Test func nineSecondsOfZerosIsNotSilent() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(seconds: 9, silent: true)
        await rig.source.send(seconds: 1)
        await rig.source.send(seconds: 9, silent: true)
        _ = await rig.capture.stop()
        #expect(!rig.log.events.contains(.silent))
    }

    /// The value read at start is put back, whatever it was.
    @Test(arguments: [UInt32(0), 1])
    func sleepingIsAllowedWhileCapturingAndRestoredAfter(initial: UInt32) async throws {
        let rig = try Rig(sleepingInitial: initial)
        defer { rig.cleanUp() }
        try await rig.capture.start()
        #expect(rig.sleeping.value == 1)
        _ = await rig.capture.stop()
        #expect(rig.sleeping.value == initial)
        #expect(rig.sleeping.writes == [1, initial])
        _ = await rig.capture.stop()
        #expect(rig.sleeping.writes == [1, initial])
    }
    #endif

    @Test func lowStorageEndsTheCapture() async throws {
        let rig = try Rig(freeBytes: { _ in AlwaysOnBuffer.hardFloorBytes - 1 })
        defer { rig.cleanUp() }
        try await rig.capture.start()
        // The first header flush (at 5 s) finds less than the floor.
        await rig.source.send(seconds: 7)
        try await rig.log.waitFor { $0.events.contains(.ended(.lowStorage)) }
        let events = rig.log.events
        #expect(events.count == 3)
        guard case .segmentClosed(let segment) = events[1] else {
            Issue.record("expected the closed segment before .ended, got \(events)")
            return
        }
        #expect(segment.frames == 80_000)
        #expect(events[2] == .ended(.lowStorage))
        // Nothing more is written, and the segment was already sent.
        #expect(await rig.capture.stop() == nil)
        #expect(BufferIndex.scan(rig.dir).segments == [segment])
        await #expect(throws: AlwaysOnFailure.other("capture ended")) { try await rig.capture.resume() }
    }

    @Test func stopIsIdempotentAndReturnsTheOpenSegment() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(seconds: 2)
        let open = try #require(await rig.capture.stop())
        #expect(open.frames == 32_000)
        #expect(open.seq == 0)
        #expect(await rig.capture.stop() == nil)
        #expect(await rig.source.calls == ["start", "stop"])
        // The stream finished, and the open segment was returned, not sent as closed.
        try await rig.log.waitFor { $0.finished }
        #expect(rig.log.events == [.started(AlwaysOnTestSource.detail)])
        #expect(BufferIndex.scan(rig.dir).segments == [open])
    }

    @Test func rollClosesTheOpenSegmentAndTheNextAudioStartsANewRun() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(seconds: 2)
        try await rig.log.waitFor { _ in await rig.capture.openSegment?.frames == 32_000 }
        let rolled = try #require(await rig.capture.roll())
        #expect(rolled.frames == 32_000)
        #expect(await rig.capture.roll() == nil)
        await rig.source.send(seconds: 1)
        let next = try #require(await rig.capture.stop())
        #expect(next.run != rolled.run)
        // A rolled segment is returned, never sent as closed.
        #expect(rig.closed.isEmpty)
    }

    @Test func aLostRouteIsInputLost() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(seconds: 1)
        await rig.source.send(event: .routeLost)
        try await rig.log.waitFor { $0.events.contains(.inputLost) }
        let events = rig.log.events
        #expect(events.count == 3)
        guard case .segmentClosed(let segment) = events[1] else {
            Issue.record("expected the closed segment before .inputLost, got \(events)")
            return
        }
        #expect(segment.frames == 16_000)
        #expect(await rig.source.calls == ["start", "pause"])
        // A resume brings the audio back in a new run.
        try await rig.capture.resume()
        await rig.source.send(seconds: 1)
        let after = try #require(await rig.capture.stop())
        #expect(after.run != segment.run)
    }

    @Test func mediaServicesResetAndFailuresEndTheCapture() async throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        try await rig.capture.start()
        await rig.source.send(seconds: 1)
        await rig.source.send(event: .mediaServicesReset)
        try await rig.log.waitFor { $0.events.contains(.ended(.mediaServicesReset)) }
        #expect(rig.closed.map(\.frames) == [16_000])
        // Audio after the end is dropped; a later failure sends nothing more.
        await rig.source.send(seconds: 1)
        await rig.source.send(event: .failed("x"))
        #expect(await rig.capture.stop() == nil)
        #expect(rig.log.events.count == 3)

        let other = try Rig()
        defer { other.cleanUp() }
        try await other.capture.start()
        await other.source.send(seconds: 1)
        await other.source.send(event: .failed("Engine stopped"))
        try await other.log.waitFor { $0.events.contains(.ended(.failed("Engine stopped"))) }
        #expect(other.closed.map(\.frames) == [16_000])
        _ = await other.capture.stop()
    }

    @Test(arguments: [UInt32(0), 1])
    func aFailedStartThrowsItsFailureAndRestoresSleeping(initial: UInt32) async throws {
        let rig = try Rig(startError: AlwaysOnFailure.noBuiltInMic, sleepingInitial: initial)
        defer { rig.cleanUp() }
        await #expect(throws: AlwaysOnFailure.noBuiltInMic) { try await rig.capture.start() }
        #expect(rig.sleeping.value == initial)
        #expect(await rig.source.calls == ["start", "stop"])
        try await rig.log.waitFor { $0.finished }
        #expect(rig.log.events.isEmpty)

        let session = try Rig(startError: MicrophoneSessionError(code: AudioSessionErrorTable.cannotStartRecording,
                                                                  message: "!rec"))
        defer { session.cleanUp() }
        await #expect(throws: AlwaysOnFailure.needsForeground) { try await session.capture.start() }

        let engine = try Rig(startError: EngineError.failed("No microphone input is available"))
        defer { engine.cleanUp() }
        await #expect(throws: AlwaysOnFailure.other("No microphone input is available")) {
            try await engine.capture.start()
        }
    }

    @Test func theEnginePassesAlwaysOnFailuresThrough() async throws {
        let engine = FluidSpeechEngine(modelsRoot: FileManager.default.temporaryDirectory
            .appendingPathComponent("no-models-\(UUID().uuidString)"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ao-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let request = AlwaysOnRequest(directory: dir, now: { FluidAlwaysOnCaptureTests.t0 })
        await #expect(throws: AlwaysOnFailure.cannotMix) {
            _ = try await engine.startAlwaysOn(request, source: AlwaysOnTestSource(startError: AlwaysOnFailure.cannotMix),
                                               recorder: BufferRecorder(directory: dir))
        }
        let capture = try await engine.startAlwaysOn(request, source: AlwaysOnTestSource(),
                                                     recorder: BufferRecorder(directory: dir))
        #expect(await capture.stop() == nil)
    }

    @Test func failureMapping() {
        #expect(FluidAlwaysOnCapture.failure(for: AlwaysOnFailure.lowStorage) == .lowStorage)
        #expect(FluidAlwaysOnCapture.failure(for: NSError(domain: NSOSStatusErrorDomain,
                                                          code: AudioSessionErrorTable.insufficientPriority))
                == .callInProgress)
        struct DiskTrouble: Error {}
        #expect(FluidAlwaysOnCapture.failure(for: DiskTrouble()) == .other("DiskTrouble"))
        // An error from another domain says only its type, never its message.
        #expect(FluidAlwaysOnCapture.failure(for: NSError(domain: NSCocoaErrorDomain, code: 4,
                                                          userInfo: [NSLocalizedDescriptionKey: "/Users/x"]))
                == .other("NSError"))
    }
}

// MARK: - Test doubles

/// The microphone as the always-on capture sees it, driven by the test: it records its calls, stamps chunks with a
/// synthetic host time that advances with the frames, and delivers nothing while paused or after `stop()`.
actor AlwaysOnTestSource: StampedCaptureSource {
    static let detail = CaptureDetail(hardwareModel: "Test1,1", input: CaptureDetail.Input.builtInMic,
                                      sessionMode: CaptureDetail.SessionMode.measurement)

    private(set) var calls: [String] = []
    private var deliver: (@Sendable (StampedInput) -> Void)?
    private var paused = false
    private var host: Double = 1_000
    private var phase = 0
    private let startError: (any Error)?
    private var nextResumeError: (any Error)?
    private var resumeDelivery: Double?
    private var startDelivery: Double?
    private var holdsDetail = false
    private var detailWaiter: CheckedContinuation<Void, Never>?

    /// Delivers 0.5 s of audio and an interruption inside `startStamped`, and is slow to give its detail, as a real
    /// session interrupted at once can be.
    private let sendDuringStart: Bool

    init(startError: (any Error)? = nil, sendDuringStart: Bool = false) {
        self.startError = startError
        self.sendDuringStart = sendDuringStart
    }

    func startStamped(_ deliver: @escaping @Sendable (StampedInput) -> Void) async throws {
        calls.append("start")
        if let startError { throw startError }
        self.deliver = deliver
        if let seconds = startDelivery {
            startDelivery = nil
            deliverChunks(seconds: seconds, silent: false)
        }
        if sendDuringStart {
            deliverChunks(seconds: 0.5, silent: false)
            deliver(.event(.interrupted))
        }
    }

    func pause() async { calls.append("pause"); paused = true }

    func resume() async throws {
        calls.append("resume")
        if let error = nextResumeError {
            nextResumeError = nil
            throw error
        }
        paused = false
        if let seconds = resumeDelivery {
            resumeDelivery = nil
            deliverChunks(seconds: seconds, silent: false)
            // Give the capture's consumer time to take the chunks before resume() returns.
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func stop() async { calls.append("stop"); deliver = nil }
    func captureDetail() async -> CaptureDetail? {
        if sendDuringStart { try? await Task.sleep(for: .milliseconds(100)) }
        if holdsDetail {
            holdsDetail = false
            await withCheckedContinuation { detailWaiter = $0 }
        }
        return Self.detail
    }

    /// The next `startStamped` delivers this much audio before it returns.
    func deliverDuringStart(seconds: Double) { startDelivery = seconds }
    /// The next `captureDetail()` waits until `releaseDetail()`, as a slow session can.
    func holdNextDetail() { holdsDetail = true }
    var isHoldingDetail: Bool { detailWaiter != nil }
    func releaseDetail() {
        detailWaiter?.resume()
        detailWaiter = nil
    }

    func failNextResume(_ error: any Error) { nextResumeError = error }
    /// The next successful resume delivers this much audio before it returns.
    func deliverOnNextResume(seconds: Double) { resumeDelivery = seconds }
    func jumpHost(by seconds: Double) { host += seconds }
    func send(event: CaptureSourceEvent) { deliver?(.event(event)) }

    /// `seconds` of a tone (or exact zeros) in 0.1 s chunks, unless paused or stopped.
    func send(seconds: Double, silent: Bool = false) {
        guard !paused else { return }
        deliverChunks(seconds: seconds, silent: silent)
    }

    /// Delivers even while paused, as a late tap callback can.
    func deliverIgnoringPause(seconds: Double) { deliverChunks(seconds: seconds, silent: false) }

    private func deliverChunks(seconds: Double, silent: Bool) {
        guard let deliver else { return }
        var left = Int((seconds * 16_000).rounded())
        while left > 0 {
            let n = Swift.min(1_600, left)
            let samples: [Float] = silent ? [Float](repeating: 0, count: n)
                : (0 ..< n).map { 0.3 * Float(sin(2 * .pi * 220 * Double(phase + $0) / 16_000)) + 0.001 }
            deliver(.audio(samples, hostSeconds: host))
            host += Double(n) / 16_000
            phase += n
            left -= n
        }
    }
}

/// A free-space check that blocks the recorder (and so the capture's consumer) once armed, until released, as a slow
/// volume query can. It never waits more than 10 s.
final class BlockingFreeSpace: Sendable {
    private let armed = Mutex(false)
    private let blocked = Mutex(false)
    private let semaphore = DispatchSemaphore(value: 0)

    func arm() { armed.withLock { $0 = true } }
    var isBlocked: Bool { blocked.withLock { $0 } }
    func release() { semaphore.signal() }

    func check(_ url: URL) -> Int64? {
        let block = armed.withLock { a -> Bool in
            defer { a = false }
            return a
        }
        if block {
            blocked.withLock { $0 = true }
            _ = semaphore.wait(timeout: .now() + 10)
            blocked.withLock { $0 = false }
        }
        return .max
    }
}

final class WallClock: Sendable {
    private let date: Mutex<Date>
    init(_ start: Date) { date = Mutex(start) }
    var now: Date { date.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { date.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

/// The ticker's sleeper: each sleep takes one permit and moves the clock 1 s; with none it waits. A test allows
/// ticks and waits until the ticker is waiting again after a given number, so every tick's check has run.
actor TickGate {
    private let clock: WallClock
    private var permits = 0
    private var ticks = 0
    private var waiter: CheckedContinuation<Void, Never>?
    private var isWaiting = false
    private var watchers: [(ticks: Int, continuation: CheckedContinuation<Void, Never>)] = []

    init(clock: WallClock) { self.clock = clock }

    func sleep() async {
        while permits == 0 {
            if Task.isCancelled { return }
            isWaiting = true
            notifyWatchers()
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiter = $0 }
            } onCancel: {
                Task { await self.wake() }
            }
            isWaiting = false
        }
        permits -= 1
        ticks += 1
        clock.advance(1)
    }

    func allow(_ n: Int) {
        permits += n
        wake()
    }

    func waitUntilWaiting(afterTicks n: Int) async {
        if isWaiting, ticks >= n { return }
        await withCheckedContinuation { watchers.append((n, $0)) }
    }

    private func wake() {
        waiter?.resume()
        waiter = nil
    }

    private func notifyWatchers() {
        let ready = watchers.filter { $0.ticks <= ticks }
        watchers.removeAll { $0.ticks <= ticks }
        for w in ready { w.continuation.resume() }
    }
}

final class SleepingLog: Sendable {
    private struct State { var value: UInt32; var writes: [UInt32] = [] }
    private let state: Mutex<State>
    init(initial: UInt32) { state = Mutex(State(value: initial)) }
    var value: UInt32 { state.withLock { $0.value } }
    var writes: [UInt32] { state.withLock { $0.writes } }
    func set(_ v: UInt32) { state.withLock { $0.value = v; $0.writes.append(v) } }
}

/// Every event a capture sent, in order, collected as they arrive.
final class EventLog: Sendable {
    struct Snapshot {
        var events: [AlwaysOnEvent] = []
        var finished = false
        var closedCount: Int { events.filter { if case .segmentClosed = $0 { true } else { false } }.count }
    }

    private let state = Mutex(Snapshot())

    init(_ stream: AsyncStream<AlwaysOnEvent>) {
        Task {
            for await event in stream { self.state.withLock { $0.events.append(event) } }
            self.state.withLock { $0.finished = true }
        }
    }

    var events: [AlwaysOnEvent] { state.withLock { $0.events } }

    /// Polls until `condition` holds (5 s at most).
    func waitFor(_ condition: (Snapshot) async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if await condition(state.withLock { $0 }) { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out waiting; events: \(events)", sourceLocation: sourceLocation)
        throw CancellationError()
    }
}
