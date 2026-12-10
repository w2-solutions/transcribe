@preconcurrency import AVFoundation
#if os(macOS)
import CoreAudio
#endif
import Foundation
import os
import TranscribeCore

// MARK: - Capture source abstraction

/// Something a capture source reports besides audio. Delivered in order with the audio.
enum CaptureSourceEvent: Sendable, Equatable {
    /// The system interrupted capture (phone call, Siri, another app took the session).
    case interrupted
    /// The interruption ended. `shouldResume` is the system's hint that resuming is appropriate.
    case interruptionEnded(shouldResume: Bool)
    /// The input device went away (headset unplugged, Bluetooth dropped) and capture could not continue.
    case routeLost
    /// The media server restarted; every audio object is invalid.
    case mediaServicesReset
    /// Capture failed for another reason.
    case failed(String)
    /// Mac audio delivered only exact silence for a while although another app is playing sound (access is likely
    /// off). Capture carries on.
    case systemAudioSilent
    /// As `systemAudioSilent`, but the default output is muted, which silences the tap (measured 2026-12-01). Capture
    /// carries on.
    case systemAudioMuted
    /// Mac audio has sound again after `systemAudioMuted` (the output was unmuted). Never `systemAudioRestored`, which
    /// is for a lost tap only.
    case systemAudioUnmuted
    /// Mac audio stopped and could not be restarted. A Both source carries on with the microphone.
    case systemAudioLost
    /// Mac audio came back after `systemAudioLost` (rebuilt after a later device change, a retry, or a resume).
    case systemAudioRestored
    /// Both only (`MixedCaptureSource`): the microphone stopped and could not be restarted; Mac audio carries on and
    /// the microphone is tried again. A microphone's own loss is `routeLost`.
    case microphoneLost
    /// Both only: the microphone's audio arrives again after `microphoneLost`.
    case microphoneRestored
}

/// The latest level of each stream of a source that captures two (the microphone and Mac audio), 0...1 like
/// `RecordingEvent.tick`'s level. Single-stream sources have none.
struct StreamLevels: Sendable, Equatable {
    var mic: Float
    var system: Float
}

/// One item from a capture source: 16 kHz mono Float32 samples, or an event.
enum CaptureInput: Sendable {
    case audio([Float])
    case event(CaptureSourceEvent)
}

/// Where a live recording's audio comes from. The app uses `MicrophoneCapture`; tests use a scripted source.
/// A source never delivers audio while paused or after `stop()`.
protocol CaptureSource: AnyObject, Sendable {
    /// Begins delivering input. Throws `EngineError` if capture cannot start.
    func start(_ deliver: @escaping @Sendable (CaptureInput) -> Void) async throws
    func pause() async
    /// Restarts after a user pause, an interruption or a route change (re-activating the session and
    /// rebuilding the converter if the input format changed).
    func resume() async throws
    func stop() async
    /// The hardware and input route of this capture (log-only, §6.1). Read after `stop()`; nil when unknown.
    func captureDetail() async -> CaptureDetail?
    /// The per-stream levels of a two-stream source (`MixedCaptureSource`); nil for a single stream.
    func streamLevels() async -> StreamLevels?
}

extension CaptureSource {
    func captureDetail() async -> CaptureDetail? { nil }
    /// The per-stream levels of a two-stream source, read on each tick; nil (the default) for one stream.
    func streamLevels() async -> StreamLevels? { nil }
}

// MARK: - Stamped sources (one stream of a Both recording)

/// One item from a stamped source: a 16 kHz mono chunk with the host time of its first sample (seconds on the host
/// clock, nil when the hardware did not give one), or an event.
enum StampedInput: Sendable {
    case audio([Float], hostSeconds: Double?)
    case event(CaptureSourceEvent)
}

/// A capture source that can also stamp its chunks with host time, so `MixedCaptureSource` can put two of them on one
/// timeline (`StreamAligner`). Its plain `start` delivers the same audio without the stamps.
protocol StampedCaptureSource: CaptureSource {
    /// Like `start`, with each chunk's host time. Call one of the two, once.
    func startStamped(_ deliver: @escaping @Sendable (StampedInput) -> Void) async throws
}

extension StampedCaptureSource {
    func start(_ deliver: @escaping @Sendable (CaptureInput) -> Void) async throws {
        try await startStamped { input in
            switch input {
            case .audio(let samples, _): deliver(.audio(samples))
            case .event(let event): deliver(.event(event))
            }
        }
    }
}

/// Host-clock seconds of an `AVAudioTime`, or nil when its host time is not valid.
func hostSeconds(_ time: AVAudioTime) -> Double? {
    time.isHostTimeValid ? AVAudioTime.seconds(forHostTime: time.hostTime) : nil
}

// MARK: - Input route detection (log-only, never throws)

/// Maps the platform's description of the current input to `CaptureDetail.Input` values.
enum CaptureRouteDetection {
    #if os(iOS)
    static func input(portType: AVAudioSession.Port) -> String {
        switch portType {
        case .builtInMic: CaptureDetail.Input.builtInMic
        case .headsetMic: CaptureDetail.Input.headsetMic
        case .bluetoothHFP, .bluetoothLE: CaptureDetail.Input.bluetoothHFP
        case .usbAudio, .carAudio: CaptureDetail.Input.usbAudio
        case .continuityMicrophone: CaptureDetail.Input.continuity
        case .virtual: CaptureDetail.Input.virtual
        default: CaptureDetail.Input.unknown
        }
    }

    /// The first input of the session's current route.
    static func currentDetail() -> CaptureDetail {
        guard let port = AVAudioSession.sharedInstance().currentRoute.inputs.first else {
            return CaptureDetail(hardwareModel: CaptureChannel.hardwareModel, input: CaptureDetail.Input.unknown)
        }
        return CaptureDetail(hardwareModel: CaptureChannel.hardwareModel, input: input(portType: port.portType),
                             inputName: port.portName, inputModelUID: port.uid)
    }
    #endif

    #if os(macOS)
    /// `kAudioDevicePropertyTransportType` → input.
    static func input(transportType: UInt32) -> String {
        switch transportType {
        case kAudioDeviceTransportTypeBuiltIn: CaptureDetail.Input.builtInMic
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: CaptureDetail.Input.bluetoothHFP
        case kAudioDeviceTransportTypeUSB: CaptureDetail.Input.usbAudio
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless:
            CaptureDetail.Input.continuity
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: CaptureDetail.Input.aggregate
        case kAudioDeviceTransportTypeVirtual: CaptureDetail.Input.virtual
        default: CaptureDetail.Input.unknown
        }
    }

    /// Reads the engine input node's Core Audio device through the HAL.
    static func detail(deviceID: AudioObjectID) -> CaptureDetail {
        guard deviceID != AudioObjectID(kAudioObjectUnknown) else {
            return CaptureDetail(hardwareModel: CaptureChannel.hardwareModel, input: CaptureDetail.Input.unknown)
        }
        // The engine's device is usually a private aggregate of the input and the output: name the microphone in it.
        let device = SystemAudioCapture.physicalDevices(deviceID, scope: kAudioObjectPropertyScopeInput).first ?? deviceID
        let transport = uint32(device, kAudioDevicePropertyTransportType)
        return CaptureDetail(hardwareModel: CaptureChannel.hardwareModel,
                             input: transport.map(input(transportType:)) ?? CaptureDetail.Input.unknown,
                             inputName: string(device, kAudioObjectPropertyName),
                             inputModelUID: string(device, kAudioDevicePropertyModelUID))
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0) }
        guard status == noErr, let value else { return nil }
        let s = value.takeRetainedValue() as String
        return s.isEmpty ? nil : s
    }
    #endif
}

// MARK: - Converter used on the tap thread

/// The one stateful `AVAudioConverter` for a capture session (input format → 16 kHz mono Float32).
/// Keeping one converter keeps the resampler's filter state across buffers, so chunk seams are clean.
///
/// `@unchecked Sendable`: it is created on the capture actor and afterwards used only from the audio
/// engine's tap callback, which Core Audio calls serially on one thread.
final class TapConverter: @unchecked Sendable {
    static let outputSampleRate: Double = 16_000

    let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private let converter: AVAudioConverter

    init?(inputFormat: AVAudioFormat) {
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.outputSampleRate,
                                         channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inputFormat, to: output)
        else { return nil }
        converter.downmix = true
        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        self.inputFormat = inputFormat
        self.outputFormat = output
        self.converter = converter
    }

    /// Converts one tap buffer. Returns the samples the resampler could produce for it (possibly empty).
    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard buffer.frameLength > 0 else { return [] }
        let ratio = outputFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return [] }
        let feeder = OneShotFeeder(buffer)
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            feeder.next(inputStatus)
        }
        guard status != .error, error == nil, let data = out.floatChannelData, out.frameLength > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))
    }
}

/// Hands the converter one buffer, then reports "no data now" so its state carries over to the next call.
private final class OneShotFeeder: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard let b = buffer else {
            status.pointee = .noDataNow
            return nil
        }
        buffer = nil
        status.pointee = .haveData
        return b
    }
}

// MARK: - Microphone

/// An always-on microphone error that keeps the underlying `NSError` code (an `AVAudioSession` OSStatus such as
/// '!rec' or '!pri'), so `FluidAlwaysOnCapture` can map it through `AudioSessionErrorTable`. Only the always-on
/// profile throws it; the standard profile wraps every error in `EngineError.failed`, as before.
struct MicrophoneSessionError: Error, Sendable, Equatable {
    var code: Int
    var message: String
}

/// Real capture (§5.9): an `AVAudioEngine` input tap feeding one stateful converter to 16 kHz mono Float32, and the
/// session notifications mapped to `CaptureSourceEvent`s. The iOS session comes from `MicrophoneSessionPlan`.
///
/// Profiles:
/// - `.standard` (recordings, dictation): `.playAndRecord` / `.measurement` / `.allowBluetoothHFP` on iOS, with no
///   preference against system alerts and no preferred input (reset explicitly). Any input; losing the old device
///   (`.oldDeviceUnavailable`) is a lost route. Errors are `EngineError.failed`.
/// - `.alwaysOn` (always-on listening): the built-in microphone only. On iOS a mixable session (`.mixWithOthers`,
///   A2DP, speaker), each mode of `MicrophoneSessionPlan.alwaysOnModes` tried in turn and accepted only when it reads
///   back as mixable with a built-in input (when the active session's input is not built in, the built-in microphone
///   is asked for once more on it before the mode is refused); the accepted mode goes in `detail.sessionMode`. Only input loss counts:
///   after a route change (other than our own category change) or a change of the available inputs, the built-in
///   microphone is asked for again, and only if it still is not the input is the route lost. On the Mac the input
///   node is pinned to the built-in device before its format is read (start, resume and configuration changes);
///   the output node and the main mixer are never touched. Errors are `AlwaysOnFailure` or `MicrophoneSessionError`.
actor MicrophoneCapture: StampedCaptureSource {
    enum Profile: Sendable, Equatable {
        case standard, alwaysOn
    }

    private let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "MicrophoneCapture")
    private let alwaysOnLog = Logger(subsystem: "ai.w2solutions.transcribe", category: "alwaysOn")
    private let engine = AVAudioEngine()
    nonisolated let profile: Profile
    /// iOS always-on only: try just this session mode (DEBUG `-alwaysOnSessionMode`).
    private let sessionModeOverride: String?
    /// The iOS always-on session mode that was accepted (log-only, `CaptureDetail.sessionMode`).
    private var acceptedMode: String?
    private var deliver: (@Sendable (StampedInput) -> Void)?
    private var converter: TapConverter?
    private var tapInstalled = false
    private var running = false
    private var stopped = false
    private var observers: [any NSObjectProtocol] = []
    /// The tries to restart after an engine configuration change (`MicrophoneRestartPolicy`), while they run.
    private var restartTask: Task<Void, Never>?
    /// The input this capture started on, plus whether it changed while recording (log-only).
    private var detail: CaptureDetail?

    init(profile: Profile = .standard, sessionModeOverride: String? = nil) {
        self.profile = profile
        self.sessionModeOverride = sessionModeOverride
    }

    func captureDetail() async -> CaptureDetail? { detail }

    func startStamped(_ deliver: @escaping @Sendable (StampedInput) -> Void) async throws {
        guard self.deliver == nil, !stopped else { throw EngineError.failed("Capture already started") }
        self.deliver = deliver
        do {
            try activateSession()
            try installTapIfNeeded()
            engine.prepare()
            try engine.start()
            running = true
            detail = detectDetail()
            detail?.sessionMode = acceptedMode
            observeNotifications()
        } catch {
            teardown()
            throw failure(error, action: "start")
        }
    }

    func pause() async {
        // A pause during the restart tries ends them: the engine stays stopped until resume.
        if let task = restartTask { task.cancel(); restartTask = nil }
        guard running else { return }
        engine.pause()
        running = false
    }

    func resume() async throws {
        guard !stopped, deliver != nil else { return }
        // A resume during the restart tries (a lost microphone tried again) makes the next try itself.
        if let task = restartTask { task.cancel(); restartTask = nil }
        guard !running else { return }
        do {
            try activateSession()
            // The route may have changed while paused: rebuild the tap if the hardware format differs.
            try installTapIfNeeded()
            engine.prepare()
            try engine.start()
            running = true
        } catch {
            throw failure(error, action: "resume")
        }
    }

    func stop() async {
        guard !stopped else { return }
        stopped = true
        teardown()
    }

    /// What a start or resume throws: `EngineError.failed` for the standard profile (as before always-on);
    /// for always-on, an `AlwaysOnFailure` or `EngineError` as thrown, anything else as `MicrophoneSessionError`
    /// with its `NSError` code.
    private func failure(_ error: any Error, action: String) -> any Error {
        switch profile {
        case .standard:
            return EngineError.failed("Could not \(action) the microphone: \(FluidErrorMapping.describe(error))")
        case .alwaysOn:
            return Self.alwaysOnError(error)
        }
    }

    static func alwaysOnError(_ error: any Error) -> any Error {
        if error is AlwaysOnFailure || error is EngineError || error is MicrophoneSessionError { return error }
        let ns = error as NSError
        return MicrophoneSessionError(code: ns.code, message: FluidErrorMapping.describe(error))
    }

    // MARK: Engine

    private func installTapIfNeeded() throws {
        #if os(macOS)
        // Always-on: the built-in microphone, pinned before the format is read (the format is the device's).
        if profile == .alwaysOn { try pinBuiltInInput() }
        #endif
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw EngineError.failed("No microphone input is available")
        }
        if tapInstalled, let converter, converter.inputFormat == format { return }
        if tapInstalled {
            input.removeTap(onBus: 0)
            tapInstalled = false
        }
        guard let newConverter = TapConverter(inputFormat: format), let deliver else {
            throw EngineError.failed("Unsupported microphone format \(format)")
        }
        converter = newConverter
        // About 100 ms per callback at the hardware rate; the system may choose a different size.
        let bufferSize = AVAudioFrameCount(Swift.max(1024, Int(format.sampleRate / 10)))
        // iOS/macOS 27 deprecate the non-throwing installTap. Its throwing replacement is NS_REFINED_FOR_SWIFT
        // without a Swift overlay in the 27.0 SDK, so it imports as `__installTap(…, error: ())` and throws.
        try input.__installTap(onBus: 0, bufferSize: bufferSize, format: format, error: (),
                               block: Self.makeTapBlock(converter: newConverter, deliver: deliver))
        tapInstalled = true
    }

    /// Built outside the actor so the closure is not actor-isolated: Core Audio calls it on its own thread.
    private nonisolated static func makeTapBlock(converter: TapConverter,
                                                 deliver: @escaping @Sendable (StampedInput) -> Void) -> AVAudioNodeTapBlock {
        { @Sendable buffer, when in
            let samples = converter.convert(buffer)
            if !samples.isEmpty { deliver(.audio(samples, hostSeconds: hostSeconds(when))) }
        }
    }

    #if os(macOS)
    /// Points the input node at the built-in microphone and checks it took (`noBuiltInMic`, `notBuiltIn`). Set only
    /// when it differs, so a configuration change's rebuild does not set it again and cause another change.
    private func pinBuiltInInput() throws {
        let id = try BuiltInMicrophone.find()
        let unit = engine.inputNode.auAudioUnit
        if unit.deviceID != id {
            do {
                try unit.setDeviceID(id)
            } catch {
                let code = AudioSessionErrorTable.fourCC((error as NSError).code)
                alwaysOnLog.error("Could not select the built-in microphone: \(code, privacy: .public)")
                throw AlwaysOnFailure.notBuiltIn
            }
        }
        guard unit.deviceID == id else {
            alwaysOnLog.error("The built-in microphone did not become the input")
            throw AlwaysOnFailure.notBuiltIn
        }
    }
    #endif

    private func teardown() {
        restartTask?.cancel()
        restartTask = nil
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
        running = false
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if profile == .alwaysOn {
            // Reset both always-on preferences before deactivating, so the next session (a recording's) starts clean.
            try? session.setPreferredInput(nil)
            try? session.setPrefersNoInterruptionsFromSystemAlerts(false)
        }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        // The category outlives deactivation: leave none of the recording category behind, or later playback
        // would go to the earpiece (.playAndRecord without .defaultToSpeaker).
        try? session.setCategory(.playback, mode: .spokenAudio)
        #endif
    }

    private func activateSession() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        switch profile {
        case .standard:
            let plan = MicrophoneSessionPlan.plan(profile: .standard)
            try session.setCategory(plan.avCategory, mode: plan.avMode, options: plan.avOptions)
            // The two always-on preferences, reset explicitly. A failure here must not stop a recording.
            do {
                try session.setPrefersNoInterruptionsFromSystemAlerts(plan.prefersNoInterruptionsFromSystemAlerts)
                try session.setPreferredInput(nil)
            } catch {
                log.error("Could not reset the session preferences: \(FluidErrorMapping.describe(error), privacy: .public)")
            }
            try session.setPreferredIOBufferDuration(plan.ioBufferDuration)
            try session.setActive(true)
        case .alwaysOn:
            try activateAlwaysOnSession(session)
        }
        #endif
    }

    #if os(iOS)
    /// Tries each always-on mode until one reads back as mixable with a built-in input (`MicrophoneSessionPlan
    /// .firstAccepted`: a configuration refusal also moves on to the next mode); throws the last refusal.
    private func activateAlwaysOnSession(_ session: AVAudioSession) throws {
        let plans = MicrophoneSessionPlan.attempts(profile: .alwaysOn, sessionModeOverride: sessionModeOverride)
        let plan = try MicrophoneSessionPlan.firstAccepted(plans, attempt: { plan in
            do {
                try session.setCategory(plan.avCategory, mode: plan.avMode, options: plan.avOptions)
                try session.setPrefersNoInterruptionsFromSystemAlerts(plan.prefersNoInterruptionsFromSystemAlerts)
                guard let builtIn = Self.builtInPort(session) else { throw AlwaysOnFailure.noBuiltInMic }
                try session.setPreferredInput(builtIn)
                try session.setPreferredIOBufferDuration(plan.ioBufferDuration)
                try session.setActive(true)
            } catch {
                throw Self.alwaysOnError(error)
            }
            // The preference set before activation may not take with a headset or CarPlay attached: ask once more on
            // the active session before the read-back refuses the mode.
            let input = Self.checkBuiltInInput(session)
            if input == .builtInAfterReassert {
                alwaysOnLog.info("The session activated off the built-in microphone; asked for it again and got it")
            }
            return (session.categoryOptions.contains(.mixWithOthers), input != .notBuiltIn)
        }, refused: { plan, failure in
            alwaysOnLog.notice("Session mode \(plan.mode, privacy: .public) refused: \(String(describing: failure), privacy: .public)")
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        })
        acceptedMode = plan.mode
        let readBack = session.mode == .measurement ? "measurement" : session.mode == .default ? "default" : "other"
        let otherPlaying = session.isOtherAudioPlaying
        let silenceHint = session.secondaryAudioShouldBeSilencedHint
        alwaysOnLog.info("Session mode \(plan.mode, privacy: .public) (read back \(readBack, privacy: .public)) otherAudioPlaying=\(otherPlaying, privacy: .public) secondaryAudioShouldBeSilenced=\(silenceHint, privacy: .public)")
    }

    private static func builtInPort(_ session: AVAudioSession) -> AVAudioSessionPortDescription? {
        session.availableInputs?.first { $0.portType == .builtInMic }
    }

    private static func inputIsBuiltIn(_ session: AVAudioSession) -> Bool {
        session.currentRoute.inputs.first?.portType == .builtInMic
    }

    /// The active session's input, with the built-in preference set again once when it is not the input
    /// (`MicrophoneSessionPlan.builtInInput`).
    private static func checkBuiltInInput(_ session: AVAudioSession) -> MicrophoneSessionPlan.InputCheck {
        MicrophoneSessionPlan.builtInInput(isBuiltIn: { inputIsBuiltIn(session) }, reassert: {
            guard let builtIn = builtInPort(session) else { throw AlwaysOnFailure.noBuiltInMic }
            try session.setPreferredInput(builtIn)
        })
    }

    /// Always-on: after a route or available-inputs change, keep the built-in microphone as the input; only when it
    /// cannot be made the input again is the route lost. An output-only change (headphones unplugged) delivers nothing.
    private func checkAlwaysOnInput() {
        guard profile == .alwaysOn, running, !stopped, let deliver else { return }
        switch Self.checkBuiltInInput(AVAudioSession.sharedInstance()) {
        case .builtIn:
            return
        case .builtInAfterReassert:
            alwaysOnLog.info("The input moved off the built-in microphone; asked for it again")
        case .notBuiltIn:
            alwaysOnLog.notice("The built-in microphone is no longer the input")
            deliver(.event(.routeLost))
        }
    }
    #endif

    /// Reads the current input route. Detection is log-only: it never throws, and anything unreadable is "unknown".
    private func detectDetail() -> CaptureDetail {
        #if os(iOS)
        return CaptureRouteDetection.currentDetail()
        #elseif os(macOS)
        return CaptureRouteDetection.detail(deviceID: engine.inputNode.auAudioUnit.deviceID)
        #else
        return CaptureDetail(hardwareModel: CaptureChannel.hardwareModel, input: CaptureDetail.Input.unknown)
        #endif
    }

    /// The input changed during the recording (any engine configuration change, or an iOS route change).
    private func noteRouteChanged() {
        guard deliver != nil, !stopped else { return }
        detail?.routeChanged = true
    }

    // MARK: Notifications

    private func observeNotifications() {
        guard let deliver else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) {
            [weak self] _ in
            Task { await self?.engineConfigurationChanged() }
        })
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        // iOS 27 replaces the interruption notification with an inactive / resumption-recommendation pair.
        observers.append(center.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: session,
                                            queue: nil) { note in
            let context = note.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext
            // Our own setActive(false) reports source .app; only the system's deactivation is an interruption.
            guard context?.source != .app else { return }
            deliver(.event(.interrupted))
        })
        observers.append(center.addObserver(forName: AVAudioSession.resumptionRecommendationNotification, object: session,
                                            queue: nil) { note in
            let context = note.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
            deliver(.event(.interruptionEnded(shouldResume: context?.recommendation == .shouldResume)))
        })
        let profile = self.profile
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: nil) {
            [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
            // Our own category changes are not a new input.
            if reason != .categoryChange { Task { await self?.noteRouteChanged() } }
            switch profile {
            case .standard:
                guard reason == .oldDeviceUnavailable else { return }
                deliver(.event(.routeLost))
            case .alwaysOn:
                // Only input loss counts: re-read the input (an output-only change delivers nothing).
                guard reason != .categoryChange else { return }
                Task { await self?.checkAlwaysOnInput() }
            }
        })
        if profile == .alwaysOn {
            observers.append(center.addObserver(forName: AVAudioSession.availableInputsChangeNotification,
                                                object: session, queue: nil) { [weak self] _ in
                Task { await self?.checkAlwaysOnInput() }
            })
        }
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session,
                                            queue: nil) { _ in
            deliver(.event(.mediaServicesReset))
        })
        #endif
    }

    /// The engine stops itself when the hardware configuration changes (sample rate, device). If we were capturing,
    /// rebuild the tap for the new format and restart, trying again along `MicrophoneRestartPolicy.delays` (a
    /// Bluetooth headset switching to call mode as a call app takes it settles over a second or more, and a restart
    /// straight away fails with -10868; 2026-12-08). Only when every try failed is the route lost. A change during
    /// the tries starts them again; a pause, resume or stop ends them.
    private func engineConfigurationChanged() {
        guard running || restartTask != nil, !stopped else { return }
        detail?.routeChanged = true
        log.info("Audio engine configuration changed; restarting capture")
        restartTask?.cancel()
        running = false
        restartTask = Task { await self.restartAfterConfigurationChange() }
    }

    private func restartAfterConfigurationChange() async {
        let delays = MicrophoneRestartPolicy.delays
        for (attempt, delay) in delays.enumerated() {
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            guard !Task.isCancelled, !stopped else { return }
            do {
                try rebuildAndStart()
                running = true
                restartTask = nil
                if attempt > 0 { log.notice("Microphone restarted after \(attempt + 1, privacy: .public) tries") }
                #if os(iOS)
                checkAlwaysOnInput()
                #endif
                return
            } catch {
                log.error("Restart after configuration change failed (try \(attempt + 1, privacy: .public) of \(delays.count, privacy: .public)): \(FluidErrorMapping.describe(error), privacy: .public)")
            }
        }
        guard !Task.isCancelled, !stopped else { return }
        restartTask = nil
        deliver?(.event(.routeLost))
    }

    /// A fresh start on the new configuration: the engine stopped, the old tap removed and the format read again.
    private func rebuildAndStart() throws {
        engine.stop()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        converter = nil
        try installTapIfNeeded()
        engine.prepare()
        try engine.start()
    }
}

/// When the microphone is tried again after an engine configuration change: at once, then after 0.3, 0.7, 1.5 and
/// 3 s (about 5.5 s in all) before its route counts as lost (2026-12-08).
enum MicrophoneRestartPolicy {
    static let delays: [Duration] = [.zero, .milliseconds(300), .milliseconds(700), .milliseconds(1_500), .seconds(3)]
}
