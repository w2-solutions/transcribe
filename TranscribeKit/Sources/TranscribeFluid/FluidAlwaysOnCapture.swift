import Foundation
import os
import Synchronization
import TranscribeCore

/// The real always-on capture: a stamped microphone source (`MicrophoneCapture(profile: .alwaysOn)` in the app, a
/// scripted source in tests) written into the rolling buffer by a `BufferRecorder`. Audio never leaves this actor and
/// the recorder; `events` carries only `AlwaysOnEvent`s.
///
/// The source delivers on the audio thread into one ordered stream, drained by a single consumer task, so audio and
/// source events are handled in the order they happened:
/// Every input is stamped with `request.now()` when the source delivers it, so a consumer that falls behind (a slow
/// write, the wait for the detail at start) never dates audio later than it was heard, nor breaks a run for it.
/// - audio: `recorder.ingest(samples, host, <arrival>)`; each closed segment is sent as `.segmentClosed`. It also
///   feeds `StallWatch` and, on the Mac, `SilenceWatch` (10 s of exact zeros sends `.silent`; the audio keeps being
///   written). Audio is dropped while interrupted, after an input loss and once the capture has ended.
/// - `.interrupted`: pause the source, close the open segment (sent as `.segmentClosed`), then send `.interrupted`.
/// - `.interruptionEnded(r)`: sent as is; the controller decides whether to `resume()`.
/// - `.routeLost`: pause the source, close the open segment, send `.inputLost`.
/// - `.mediaServicesReset` and `.failed(m)`: close the segment, send `.ended(.mediaServicesReset)` / `.ended(.failed(m))`.
/// - A write error or the 150 MB floor (`BufferRecorderError.lowStorage`): the recorder has closed the open segment;
///   segments closed in that call are found by rescanning the folder and sent, then `.ended(.lowStorage)` or
///   `.ended(.failed(<error type>))`.
///
/// A ticker (every `tick`, 1 s; the sleeper is injectable) sends `.stalled` once when no audio arrived for more than
/// 3 s while running, closing the open segment first. It counts from the last delivery (`arrivals`), not the last
/// chunk handled, so audio waiting behind a slow write is not a stall. On the Mac `kAudioHardwarePropertySleepingIsAllowed` is set to
/// 1 for the capture's life and put back to the value read at start when it stops (or fails to start).
///
/// The controller calls `stop()` after any `.ended`, and after every other event it acts on by stopping.
actor FluidAlwaysOnCapture: AlwaysOnCapture {
    /// Reads and sets the process's "sleeping is allowed" HAL property (the Mac only; tests inject a fake).
    struct SleepingControl: Sendable {
        var read: @Sendable () -> UInt32?
        var set: @Sendable (UInt32) -> Void

        /// The real property on the Mac; nil on iOS, which has none.
        static var system: SleepingControl? {
            #if os(macOS)
            SleepingControl(read: { SleepingAllowed.read() }, set: { SleepingAllowed.set($0) })
            #else
            nil
            #endif
        }
    }

    private enum State: Equatable {
        case idle, running, interrupted, inputLost, ended, stopped
    }

    nonisolated let events: AsyncStream<AlwaysOnEvent>
    private let eventContinuation: AsyncStream<AlwaysOnEvent>.Continuation
    /// An input and the wall time the source delivered it.
    private struct Arrival: Sendable {
        let input: StampedInput
        let at: Date
    }

    /// The wall time of the last audio the source delivered, written on the audio thread.
    private final class LastArrival: Sendable {
        private let value = Mutex<Date?>(nil)
        func set(_ date: Date) { value.withLock { $0 = date } }
        var date: Date? { value.withLock { $0 } }
    }

    private let inputs: AsyncStream<Arrival>
    private let inputContinuation: AsyncStream<Arrival>.Continuation
    private let arrivals = LastArrival()

    private let request: AlwaysOnRequest
    private let source: any StampedCaptureSource
    private let recorder: BufferRecorder
    private let tick: Duration
    private let sleeper: @Sendable (Duration) async -> Void
    private let sleeping: SleepingControl?
    private let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "alwaysOn")

    private var state = State.idle
    private var consumer: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var stopping = false
    private var stallWatch = StallWatch()
    private var stallReported = false
    /// A `resume()` is waiting for the source; the ticker does not count that wait as a stall.
    private var resuming = false
    #if os(macOS)
    private var silenceWatch = SilenceWatch()
    #endif
    /// The value of "sleeping is allowed" read at start, to put back.
    private var sleepingBefore: UInt32?

    /// Segments the owner already knows (sent as `.segmentClosed`, or returned by `roll()`).
    private var sent: Set<String> = []
    /// Runs of this capture (from every segment it closed or had open), and where its open segment ended last.
    private var runs: Set<String> = []
    private var lastOpenEnd: Date?
    /// Segments closed and frames written in this capture (log-only).
    private var segmentsClosed = 0

    init(request: AlwaysOnRequest, source: any StampedCaptureSource, recorder: BufferRecorder,
         tick: Duration = .seconds(1),
         sleeper: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         sleeping: SleepingControl? = SleepingControl.system) {
        self.request = request
        self.source = source
        self.recorder = recorder
        self.tick = tick
        self.sleeper = sleeper
        self.sleeping = sleeping
        (events, eventContinuation) = AsyncStream.makeStream(of: AlwaysOnEvent.self, bufferingPolicy: .unbounded)
        (inputs, inputContinuation) = AsyncStream.makeStream(of: Arrival.self, bufferingPolicy: .unbounded)
    }

    /// Starts the source and the ticker, then sends `.started(detail)`. Throws `AlwaysOnFailure`; after a throw the
    /// capture is finished (its source stopped, nothing written) and must not be used again.
    func start() async throws {
        guard state == .idle else { throw AlwaysOnFailure.other("Capture already started") }
        if let sleeping {
            sleepingBefore = sleeping.read()
            sleeping.set(1)
        }
        state = .running
        stallWatch.chunk(at: request.now())             // a start that never delivers is a stall too
        let continuation = inputContinuation, now = request.now, arrivals = self.arrivals
        do {
            try await source.startStamped { input in
                let at = now()
                if case .audio = input { arrivals.set(at) }
                continuation.yield(Arrival(input: input, at: at))
            }
        } catch {
            let failure = Self.failure(for: error)
            log.error("Always-on start failed: \(Self.logName(failure), privacy: .public)")
            state = .stopped
            stopping = true
            await source.stop()
            inputContinuation.finish()
            await consumer?.value
            consumer = nil
            restoreSleeping()
            eventContinuation.finish()
            throw failure
        }
        // A slow session activation is not a stall: count from when the source is running.
        stallWatch.chunk(at: request.now())
        let detail = await source.captureDetail()
        log.info("Always-on capture started (session mode \(detail?.sessionMode ?? "-", privacy: .public))")
        eventContinuation.yield(.started(detail))
        // Only now take the input: what the source delivered meanwhile waits in the stream, so every event it causes
        // (an interruption at once, say) follows `.started`.
        let stream = inputs
        consumer = Task { [weak self] in
            for await arrival in stream {
                guard let self else { return }
                await self.handle(arrival.input, at: arrival.at)
            }
        }
        startTicker()
    }

    /// The segment being written, if any (tests).
    var openSegment: BufferSegment? { get async { await recorder.openSegment } }

    // MARK: AlwaysOnCapture

    func roll() async -> BufferSegment? {
        guard let segment = (try? await recorder.roll()) ?? nil else { return nil }
        known(segment)
        return segment
    }

    func resume() async throws {
        guard !stopping, state != .ended, state != .stopped, state != .idle else {
            throw AlwaysOnFailure.other("capture ended")
        }
        // A resume always starts a new run. Close any open segment and take audio again before the source restarts:
        // its first chunks can reach the consumer before this call is back on the actor, and must not be dropped.
        await closeOpenSegment()
        guard !stopping, state != .ended, state != .stopped else { throw AlwaysOnFailure.other("capture ended") }
        let previous = state
        state = .running
        resuming = true
        defer { resuming = false }
        stallWatch.chunk(at: request.now())
        stallReported = false
        #if os(macOS)
        silenceWatch.reset()
        #endif
        do {
            try await source.resume()
        } catch {
            // Still paused: back to what it was, unless an event moved it on meanwhile.
            if state == .running { state = previous }
            if state != .running { stallWatch.reset() }
            let failure = Self.failure(for: error)
            log.notice("Always-on resume failed: \(Self.logName(failure), privacy: .public)")
            throw failure
        }
        guard !stopping, state != .ended, state != .stopped else { throw AlwaysOnFailure.other("capture ended") }
        // A slow session activation is not a stall: count from now.
        if state == .running { stallWatch.chunk(at: request.now()) }
        log.info("Always-on capture resumed")
    }

    func stop() async -> BufferSegment? {
        guard !stopping else { return nil }
        stopping = true
        ticker?.cancel()
        await ticker?.value
        ticker = nil
        await source.stop()
        // Write every chunk the source delivered before it stopped.
        inputContinuation.finish()
        await consumer?.value
        consumer = nil
        let segment = (try? await recorder.close()) ?? nil
        if let segment { known(segment) }
        state = .stopped
        restoreSleeping()
        eventContinuation.finish()
        log.info("Always-on capture stopped (\(self.segmentsClosed, privacy: .public) segments closed)")
        return segment
    }

    // MARK: Input

    private func handle(_ input: StampedInput, at arrived: Date) async {
        switch input {
        case .audio(let samples, let host):
            await ingest(samples, host: host, arrived: arrived)
        case .event(let event):
            guard !stopping else { return }
            await handle(event)
        }
    }

    private func ingest(_ samples: [Float], host: Double?, arrived now: Date) async {
        guard state == .running, !samples.isEmpty else { return }
        noteChunk(at: now)
        stallReported = false
        #if os(macOS)
        if silenceWatch.ingest(samples, at: now) {
            log.notice("Always-on heard 10 s of exact zeros")
            eventContinuation.yield(.silent)
        }
        #endif
        do {
            let closed = try await recorder.ingest(samples, hostSeconds: host, wallNow: now)
            for segment in closed { sendClosed(segment) }
            if let open = await recorder.openSegment {
                runs.insert(open.run)
                lastOpenEnd = open.end
            }
        } catch {
            endAfterWriteError(error)
        }
    }

    private func handle(_ event: CaptureSourceEvent) async {
        switch event {
        case .interrupted:
            guard state == .running || state == .inputLost else { return }
            state = .interrupted
            await source.pause()
            await closeOpenSegment()
            stallWatch.reset()
            log.notice("Always-on interrupted")
            eventContinuation.yield(.interrupted)
        case .interruptionEnded(let shouldResume):
            guard state != .ended, state != .stopped else { return }
            log.info("Always-on interruption ended (shouldResume=\(shouldResume, privacy: .public))")
            eventContinuation.yield(.interruptionEnded(shouldResume: shouldResume))
        case .routeLost:
            guard state == .running else { return }
            state = .inputLost
            await source.pause()
            await closeOpenSegment()
            stallWatch.reset()
            log.notice("Always-on lost the built-in input")
            eventContinuation.yield(.inputLost)
        case .mediaServicesReset:
            await end(.mediaServicesReset)
        case .failed(let message):
            await end(.failed(message))
        case .systemAudioSilent, .systemAudioMuted, .systemAudioUnmuted, .systemAudioLost, .systemAudioRestored,
             .microphoneLost, .microphoneRestored:
            break                                         // Mac audio (and so Both) is never part of always-on
        }
    }

    private func end(_ reason: AlwaysOnEndReason) async {
        guard state != .ended, state != .stopped else { return }
        state = .ended
        if let segment = (try? await recorder.close()) ?? nil { sendClosed(segment) }
        log.notice("Always-on capture ended: \(Self.logName(reason), privacy: .public)")
        eventContinuation.yield(.ended(reason))
    }

    /// After `ingest` threw, the recorder has closed the open segment, and segments closed earlier in that call are on
    /// disk but were not returned: rescan the folder and send every segment of this capture not sent yet, then
    /// `.ended`.
    private func endAfterWriteError(_ error: any Error) {
        state = .ended
        let runs = self.runs, sent = self.sent, after = lastOpenEnd
        let late = BufferIndex.scan(request.directory).segments.filter { segment in
            guard !sent.contains(segment.name) else { return false }
            // This capture's runs, or one it began in the failing call (it starts where the last chunk ended or later).
            return runs.contains(segment.run) || after.map { segment.start >= $0.addingTimeInterval(-0.001) } ?? false
        }.sorted()
        for segment in late { sendClosed(segment) }
        let reason: AlwaysOnEndReason = (error as? BufferRecorderError) == .lowStorage
            ? .lowStorage : .failed(String(describing: type(of: error)))
        log.notice("Always-on capture ended: \(Self.logName(reason), privacy: .public)")
        eventContinuation.yield(.ended(reason))
    }

    // MARK: Ticker

    private func startTicker() {
        let tick = self.tick, sleeper = self.sleeper
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                await sleeper(tick)
                guard !Task.isCancelled, let self else { return }
                await self.onTick()
            }
        }
    }

    private func onTick() async {
        // Audio the source delivered that the consumer has not reached yet (a slow write) is not a stall.
        if let arrived = arrivals.date, stallWatch.lastChunk != nil { noteChunk(at: arrived) }
        guard !stopping, !resuming, state == .running, !stallReported,
              stallWatch.stalled(now: request.now(), running: true) else { return }
        stallReported = true
        await closeOpenSegment()
        guard !stopping, state == .running else { return }
        log.notice("Always-on stalled: no audio for more than 3 s")
        eventContinuation.yield(.stalled)
    }

    // MARK: Helpers

    /// Audio arrived at `time`: the stall watch moves on, never back (an arrival stamped before a start or a resume
    /// does not undo the time they set), unless the wall clock itself went back.
    private func noteChunk(at time: Date) {
        if let last = stallWatch.lastChunk, time < last, request.now() >= last { return }
        stallWatch.chunk(at: time)
    }

    private func closeOpenSegment() async {
        if let segment = (try? await recorder.breakRun()) ?? nil { sendClosed(segment) }
    }

    private func sendClosed(_ segment: BufferSegment) {
        known(segment)
        segmentsClosed += 1
        eventContinuation.yield(.segmentClosed(segment))
    }

    private func known(_ segment: BufferSegment) {
        sent.insert(segment.name)
        runs.insert(segment.run)
    }

    private func restoreSleeping() {
        guard let sleeping, let before = sleepingBefore else { return }
        sleeping.set(before)
        sleepingBefore = nil
    }

    /// What a start or resume error means for always-on: an `AlwaysOnFailure` as is; an audio session error by its
    /// code (`AudioSessionErrorTable`); anything else `.other` with a short, log-safe description.
    static func failure(for error: any Error) -> AlwaysOnFailure {
        let typeName = String(describing: type(of: error))     // before any cast, which may bridge it to NSError
        switch error {
        case let failure as AlwaysOnFailure:
            return failure
        case let session as MicrophoneSessionError:
            return AudioSessionErrorTable.failure(forCode: session.code)
        case let engine as EngineError:
            return .other(FluidErrorMapping.describe(engine))
        default:
            let ns = error as NSError
            if ns.domain == NSOSStatusErrorDomain { return AudioSessionErrorTable.failure(forCode: ns.code) }
            return .other(typeName)
        }
    }

    /// The case name (and OSStatus for `.other`), for logs.
    static func logName(_ failure: AlwaysOnFailure) -> String {
        switch failure {
        case .other(let message): "other(\(message))"
        default: String(describing: failure)
        }
    }

    static func logName(_ reason: AlwaysOnEndReason) -> String {
        switch reason {
        case .lowStorage: "lowStorage"
        case .mediaServicesReset: "mediaServicesReset"
        case .failed(let message): "failed(\(message))"
        }
    }
}
