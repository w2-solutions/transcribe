import Foundation
import Synchronization
import TranscribeCore

/// An always-on capture a test drives by hand (`swift test`). It writes through a real `BufferRecorder` into
/// `request.directory`, so the segments on disk are real 16 kHz WAV files named by `SegmentName`, and it names them
/// with `request.now()`, so a `TestClock` drives their times.
///
/// - `push(seconds:hostJump:silent:)` writes synthetic audio in 0.1 s chunks, with a synthetic host time that advances
///   with the frames (a `hostJump` moves it first, which starts a new run as a restart in place would). Every segment
///   that closes is sent as `.segmentClosed`. The wall time of each chunk is `request.now()`: advance the clock by what
///   was pushed to keep one run going (a clock more than 2 s ahead of the run's end starts a new run, as a silent
///   suspension does; a clock more than 150 s behind it does too, as a clock set back does; a frozen clock does only
///   after 150 s of audio).
/// - `send(_:)` sends an event. Like `FluidAlwaysOnCapture`, an `.interrupted` first closes the open segment (sent as
///   `.segmentClosed`) and pauses the audio until `resume()`; `.inputLost` and `.stalled` also close it first; an
///   `.ended` closes it and ends the capture (no more audio).
/// - `failNextResume(_:)` makes the next `resume()` throw that failure, once.
/// - `calls` logs "start", "roll", "resume" and "stop", in order ("start" when made). `onCall`, when given, is awaited
///   with each entry before the call does its work, so a test can merge it into another ordered log.
///
/// It sends `.started(detail)` when made (unless `sendsStarted` is false), as the real capture does once it runs.
/// Audio pushed while paused or after `stop()` or an `.ended` is dropped.
public final class ScriptedAlwaysOnCapture: AlwaysOnCapture {
    public let events: AsyncStream<AlwaysOnEvent>
    public let request: AlwaysOnRequest
    private let continuation: AsyncStream<AlwaysOnEvent>.Continuation
    private let recorder: BufferRecorder
    private let onCall: (@Sendable (String) async -> Void)?
    private let state = Mutex(State())
    /// The runs the recorder started for this capture.
    private let runs: RunLog

    private final class RunLog: Sendable {
        let ids = Mutex<Set<String>>([])
    }

    /// Length of each pushed chunk, in frames (0.1 s).
    public static let chunkFrames = AlwaysOnBuffer.sampleRate / 10
    /// Where the synthetic host time starts.
    public static let firstHostSeconds: Double = 1_000

    private struct State {
        var calls: [String] = []
        var hostSeconds = ScriptedAlwaysOnCapture.firstHostSeconds
        /// Frames of tone written so far (keeps the tone's phase continuous across chunks).
        var toneFrame = 0
        var failNextResume: AlwaysOnFailure?
        var paused = false
        var ended = false
        var stopped = false
        /// The segments the owner already knows: sent as `.segmentClosed`, or returned by `roll()`.
        var sent: Set<String> = []
    }

    /// - Parameters:
    ///   - freeBytes: what the recorder's free-space check at each header flush sees (default: plenty, so tests do not
    ///     depend on the disk). Less than `AlwaysOnBuffer.hardFloorBytes` makes the next flush end the capture with
    ///     `.ended(.lowStorage)`, as the real one does.
    ///   - detail: sent with `.started`.
    public init(request: AlwaysOnRequest,
                detail: CaptureDetail? = ScriptedAlwaysOnCapture.defaultDetail,
                sendsStarted: Bool = true,
                freeBytes: @escaping @Sendable (URL) -> Int64? = { _ in .max },
                onCall: (@Sendable (String) async -> Void)? = nil) {
        self.request = request
        self.onCall = onCall
        let runs = RunLog()
        self.runs = runs
        self.recorder = BufferRecorder(directory: request.directory, freeBytes: freeBytes, makeRun: {
            let run = SegmentName.randomRun()
            runs.ids.withLock { _ = $0.insert(run) }
            return run
        })
        (events, continuation) = AsyncStream.makeStream(of: AlwaysOnEvent.self, bufferingPolicy: .unbounded)
        state.withLock { $0.calls.append("start") }
        if sendsStarted { continuation.yield(.started(detail)) }
    }

    /// The detail a scripted capture reports: this device's hardware, the fake input.
    public static var defaultDetail: CaptureDetail {
        CaptureDetail(hardwareModel: CaptureChannel.hardwareModel, input: CaptureDetail.Input.fake)
    }

    /// Every call so far, in order: "start", "roll", "resume", "stop".
    public var calls: [String] { state.withLock { $0.calls } }

    /// The name of the segment being written, if any.
    public var openName: String? { get async { await recorder.openName } }

    /// The synthetic host time the next chunk will carry.
    public var hostSeconds: Double { state.withLock { $0.hostSeconds } }

    /// True after `stop()` or an `.ended` event.
    public var isFinished: Bool { state.withLock { $0.ended || $0.stopped } }

    /// True while an `.interrupted` has not been followed by a successful `resume()`.
    public var isPaused: Bool { state.withLock { $0.paused } }

    // MARK: Driving

    /// Writes `seconds` of synthetic audio (a tone, or exact zeros with `silent`) in 0.1 s chunks. `hostJump` moves the
    /// host time before the first chunk (more than 0.25 s starts a new run). Returns the segments that closed, each also
    /// sent as `.segmentClosed`. A write error or low storage ends the capture with `.ended(...)`.
    @discardableResult
    public func push(seconds: Double, hostJump: Double = 0, silent: Bool = false) async -> [BufferSegment] {
        var left = Swift.max(0, Int((seconds * Double(AlwaysOnBuffer.sampleRate)).rounded()))
        var closed: [BufferSegment] = []
        var first = true
        while left > 0 {
            let n = Swift.min(left, Self.chunkFrames)
            let jump = first ? hostJump : 0
            first = false
            // Take the chunk's host time and tone phase under the lock, so concurrent pushes never share them.
            guard let (host, phase) = state.withLock({ s -> (Double, Int)? in
                guard !s.paused, !s.ended, !s.stopped else { return nil }
                s.hostSeconds += jump
                let taken = (s.hostSeconds, s.toneFrame)
                s.hostSeconds += AlwaysOnBuffer.seconds(n)
                s.toneFrame += n
                return taken
            }) else { break }
            let samples = silent ? [Float](repeating: 0, count: n) : Self.tone(from: phase, count: n)
            do {
                let done = try await recorder.ingest(samples, hostSeconds: host, wallNow: request.now())
                for segment in done { sendClosed(segment) }
                closed += done
            } catch {
                closed += endAfterWriteError(error)
                break
            }
            left -= n
        }
        return closed
    }

    /// Sends an event as the real capture would (see the type's notes for what each one does first).
    public func send(_ event: AlwaysOnEvent) async {
        switch event {
        case .interrupted:
            state.withLock { $0.paused = true }
            await closeOpenSegment()
        case .inputLost, .stalled:
            await closeOpenSegment()
        case .ended:
            state.withLock { $0.ended = true }
            await closeOpenSegment(closing: true)
        default:
            break
        }
        continuation.yield(event)
    }

    /// The next `resume()` throws `failure`, once.
    public func failNextResume(_ failure: AlwaysOnFailure) {
        state.withLock { $0.failNextResume = failure }
    }

    // MARK: AlwaysOnCapture

    /// Closes the open segment and returns it (not sent as `.segmentClosed`, as with the real capture).
    public func roll() async -> BufferSegment? {
        await log("roll")
        guard let segment = try? await recorder.roll() else { return nil }
        // Known to the owner already: a later write error's rescan must not send it as closed again.
        state.withLock { _ = $0.sent.insert(segment.name) }
        return segment
    }

    /// Throws the failure set by `failNextResume`, once. Otherwise the audio flows again, in a new run.
    public func resume() async throws {
        await log("resume")
        let failure: AlwaysOnFailure? = state.withLock { s in
            if let f = s.failNextResume { s.failNextResume = nil; return f }
            return nil
        }
        if let failure { throw failure }
        let finished = state.withLock { $0.stopped || $0.ended }
        if finished { throw AlwaysOnFailure.other("capture ended") }
        // A resume always starts a new run.
        if let segment = try? await recorder.breakRun() { sendClosed(segment) }
        state.withLock { $0.paused = false }
    }

    /// Closes the open segment and returns it; the event stream finishes. A second call returns nil.
    public func stop() async -> BufferSegment? {
        await log("stop")
        let first = state.withLock { s -> Bool in
            defer { s.stopped = true }
            return !s.stopped
        }
        guard first else { return nil }
        let segment = try? await recorder.close()
        continuation.finish()
        return segment
    }

    // MARK: Private

    private func log(_ call: String) async {
        await onCall?(call)
        state.withLock { $0.calls.append(call) }
    }

    /// Closes the open segment and sends it as `.segmentClosed`.
    private func closeOpenSegment(closing: Bool = false) async {
        let segment = closing ? try? await recorder.close() : try? await recorder.breakRun()
        if let segment { sendClosed(segment) }
    }

    private func sendClosed(_ segment: BufferSegment) {
        state.withLock { _ = $0.sent.insert(segment.name) }
        continuation.yield(.segmentClosed(segment))
    }

    /// After `ingest` threw, the recorder has closed the open segment, and segments closed earlier in that call are on
    /// disk but were not returned: rescan the folder and send every segment of this capture's runs not sent yet, then
    /// `.ended`. Returns the segments it sent.
    private func endAfterWriteError(_ error: Error) -> [BufferSegment] {
        let sent = state.withLock { s -> Set<String> in
            s.ended = true
            return s.sent
        }
        let runs = self.runs.ids.withLock { $0 }
        let late = BufferIndex.scan(request.directory).segments
            .filter { runs.contains($0.run) && !sent.contains($0.name) }
            .sorted()
        for segment in late { sendClosed(segment) }
        let reason: AlwaysOnEndReason = (error as? BufferRecorderError) == .lowStorage
            ? .lowStorage : .failed(String(describing: type(of: error)))
        continuation.yield(.ended(reason))
        return late
    }

    /// The synthetic voice's tone (SyntheticAudio's "liam" table), from frame `from` of the capture.
    static func tone(from: Int, count: Int) -> [Float] {
        let table = toneTable
        var out: [Float] = []
        out.reserveCapacity(count)
        var i = from % table.count, left = count
        while left > 0 {   // the table is periodic: copy whole runs instead of one sample at a time
            let run = Swift.min(left, table.count - i)
            out += table[i ..< i + run]
            left -= run; i = 0
        }
        return out
    }

    private static let toneTable = SyntheticAudio.cachedTable(for: .liam)
}
