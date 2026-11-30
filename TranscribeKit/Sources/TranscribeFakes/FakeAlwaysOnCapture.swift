import Foundation
import Synchronization
import TranscribeCore

/// A fact a fake-engine run plays out (`TRANSCRIBE_ALWAYS_ON_FACT`). The capture plays `call`, `micSilent`,
/// `noBuiltInMic` and `cannotMix`; `lowPower`, `hot` and `storage` are the fake conditions', and `otherCopy` the
/// environment's, so the capture ignores them.
public enum FakeAlwaysOnFact: String, Sendable, CaseIterable {
    case call, lowPower, hot, storage, noBuiltInMic, otherCopy, cannotMix, micSilent

    /// Spaces around are allowed; anything else unknown is nil.
    public init?(raw: String?) {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces) else { return nil }
        self.init(rawValue: raw)
    }

    /// The failure `start()` throws for this fact, if any.
    public var startFailure: AlwaysOnFailure? {
        switch self {
        case .noBuiltInMic: .noBuiltInMic
        case .cannotMix: .cannotMix
        default: nil
        }
    }
}

/// The fake engine's always-on capture, for UI tests and fake-engine runs: no microphone, real files. Every tick it
/// writes the synthetic voice's tone into a real `BufferRecorder` in `request.directory`, as much audio as real time
/// has passed since the last tick, so the buffer always matches the wall clock (`FakeSpeed` changes only how often it
/// ticks: 0.5 s at demo speed, 0.1 s at instant; at frozen speed it writes nothing). Chunks carry a host time from a
/// monotonic clock, so a pause in ticking of over 0.25 s (the app suspended) starts a new run, as a real gap does.
///
/// With a fact (`FakeAlwaysOnFact`), 1 s after the start:
/// - `call`: the open segment closes, the audio pauses and `.interrupted` is sent; `resume()` brings the audio back
///   (the call ended).
/// - `micSilent`: `.silent` is sent and the audio turns to exact zeros, as with a closed lid.
/// - `noBuiltInMic`, `cannotMix`: `start()` throws that failure instead, at once.
///
/// `onCall`, when given, is awaited with "start", "roll", "resume" and "stop" as each call begins (the fake engine
/// puts them in its call log).
public actor FakeAlwaysOnCapture: AlwaysOnCapture {
    public nonisolated let events: AsyncStream<AlwaysOnEvent>
    private let continuation: AsyncStream<AlwaysOnEvent>.Continuation
    private let request: AlwaysOnRequest
    private let speed: FakeSpeed
    public nonisolated let fact: FakeAlwaysOnFact?
    private let recorder: BufferRecorder
    private let onCall: (@Sendable (String) async -> Void)?
    private let monotonic = ContinuousClock()
    private var started = false
    private var stopped = false
    /// A write failed: no more audio (`stop()` still finishes the stream).
    private var ended = false
    /// The segments the owner already knows (sent as `.segmentClosed`, or returned by `roll()`), so a write error's
    /// rescan sends only the ones it has not seen.
    private var reported: Set<String> = []
    /// The runs the recorder started for this capture.
    private let runs: RunLog

    private final class RunLog: Sendable {
        let ids = Mutex<Set<String>>([])
    }
    private var paused = false
    private var silent = false
    private var factPlayed = false
    private var startedAt: ContinuousClock.Instant?
    /// When the last chunk ended (monotonic), and how far into the tone the audio is.
    private var lastTick: ContinuousClock.Instant?
    private var toneFrame = 0
    private var frameRemainder: Double = 0
    private var ticker: Task<Void, Never>?

    /// Seconds after the start when the fact plays out.
    public static let factAfter: TimeInterval = 1.0
    /// A tick that comes this much later than the one before is a gap: only its last tick's worth of audio is written,
    /// in a new run.
    static let gapAfter: TimeInterval = 1.0
    /// `CaptureDetail.input` of the fake always-on capture.
    public static let input = CaptureDetail.Input.fake

    public init(request: AlwaysOnRequest, speed: FakeSpeed, fact: String?,
                onCall: (@Sendable (String) async -> Void)? = nil) {
        self.request = request
        self.speed = speed
        self.fact = FakeAlwaysOnFact(raw: fact)
        self.onCall = onCall
        let runs = RunLog()
        self.runs = runs
        self.recorder = BufferRecorder(directory: request.directory, freeBytes: { _ in .max }, makeRun: {
            let run = SegmentName.randomRun()
            runs.ids.withLock { _ = $0.insert(run) }
            return run
        })
        (events, continuation) = AsyncStream.makeStream(of: AlwaysOnEvent.self, bufferingPolicy: .unbounded)
    }

    /// How often the ticker runs.
    var tickInterval: TimeInterval { speed == .instant ? 0.1 : 0.5 }

    /// Starts capture: throws the fact's failure (`noBuiltInMic`, `cannotMix`), else sends `.started(detail)` and
    /// starts the ticker. Called once by `FakeSpeechEngine.startAlwaysOn`.
    public func start() async throws {
        await onCall?("start")
        if let failure = fact?.startFailure { throw failure }
        guard !started, !stopped else { return }
        started = true
        startedAt = monotonic.now
        lastTick = monotonic.now
        continuation.yield(.started(Self.detail(request)))
        guard speed != .frozen || fact != nil else { return }
        ticker = Task { [weak self, interval = tickInterval] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(Int(interval * 1000)))
                guard !Task.isCancelled else { return }
                await self?.tick()
            }
        }
    }

    /// The detail it reports: this device's hardware, the fake input, and on the iPhone the session mode asked for
    /// (else measurement, the first mode the real capture tries).
    static func detail(_ request: AlwaysOnRequest) -> CaptureDetail {
        #if os(iOS)
        let mode = request.sessionModeOverride ?? CaptureDetail.SessionMode.measurement
        #else
        let mode: String? = nil
        #endif
        return CaptureDetail(hardwareModel: CaptureChannel.hardwareModel, input: input, sessionMode: mode)
    }

    func tick() async {
        guard started, !stopped, !ended else { return }
        let now = monotonic.now
        if !factPlayed, let fact, let startedAt, now - startedAt >= .milliseconds(Int(Self.factAfter * 1000)) {
            factPlayed = true
            await play(fact)
            guard !stopped, !ended else { return }               // stop() may have run while the fact played
        }
        guard speed != .frozen else { lastTick = now; return }
        let previous = lastTick ?? now
        lastTick = now
        guard !paused else { return }
        var seconds = Self.seconds(now - previous)
        if seconds > Self.gapAfter {                              // a gap: the audio in it is lost, a new run starts
            seconds = tickInterval
            frameRemainder = 0
        }
        // Whole frames, carrying the fraction to the next tick, so the audio never drifts from real time.
        let exact = seconds * Double(AlwaysOnBuffer.sampleRate) + frameRemainder
        let frames = Int(exact.rounded(.down))
        frameRemainder = exact - Double(frames)
        guard frames > 0 else { return }
        let samples = silent ? [Float](repeating: 0, count: frames) : ScriptedAlwaysOnCapture.tone(from: toneFrame, count: frames)
        toneFrame += frames
        // The host time of the chunk's first sample: it ends now.
        let host = Self.seconds(now - (startedAt ?? now)) - AlwaysOnBuffer.seconds(frames)
        do {
            for segment in try await recorder.ingest(samples, hostSeconds: host, wallNow: request.now()) {
                sendClosed(segment)
            }
        } catch {
            // The recorder closed the open segment, and segments closed earlier in that call are on disk but were not
            // returned: send every segment of this capture's runs the owner has not seen, then end (the owner still
            // calls stop()).
            ended = true
            ticker?.cancel()
            let runs = self.runs.ids.withLock { $0 }
            let late = BufferIndex.scan(request.directory).segments
                .filter { runs.contains($0.run) && !reported.contains($0.name) }
                .sorted()
            for segment in late { sendClosed(segment) }
            continuation.yield(.ended(.failed(String(describing: type(of: error)))))
        }
    }

    private func play(_ fact: FakeAlwaysOnFact) async {
        switch fact {
        case .call:
            paused = true
            if let segment = try? await recorder.breakRun() { sendClosed(segment) }
            continuation.yield(.interrupted)
        case .micSilent:
            silent = true
            continuation.yield(.silent)
        default:
            break
        }
    }

    // MARK: AlwaysOnCapture

    /// Closes the open segment and returns it (not sent as `.segmentClosed`, as with the real capture).
    public func roll() async -> BufferSegment? {
        await onCall?("roll")
        guard let segment = try? await recorder.roll() else { return nil }
        reported.insert(segment.name)
        return segment
    }

    /// Succeeds while the capture runs (a fake call ends when asked): the audio comes back in a new run. After `stop()`
    /// or a write error it throws `.other("capture ended")`, as the scripted capture does.
    public func resume() async throws {
        await onCall?("resume")
        guard !stopped, !ended else { throw AlwaysOnFailure.other("capture ended") }
        if let segment = try? await recorder.breakRun() { sendClosed(segment) }
        paused = false
        lastTick = monotonic.now
        frameRemainder = 0
    }

    public func stop() async -> BufferSegment? {
        await onCall?("stop")
        guard !stopped else { return nil }
        stopped = true
        // Let a tick that is writing finish first, so its chunk lands before the close and no file is opened after it.
        let running = ticker
        ticker = nil
        running?.cancel()
        await running?.value
        let segment = try? await recorder.close()
        continuation.finish()
        return segment
    }

    private func sendClosed(_ segment: BufferSegment) {
        reported.insert(segment.name)
        continuation.yield(.segmentClosed(segment))
    }

    private static func seconds(_ d: Duration) -> Double {
        let c = d.components
        return Double(c.seconds) + Double(c.attoseconds) / 1e18
    }
}
