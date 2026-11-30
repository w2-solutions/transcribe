import Foundation

/// What `SpeechEngine.startAlwaysOn` needs: where the rolling buffer's segments go and the wall clock that names
/// them (`TestClock` in tests, so a scripted capture's segment times follow the test's clock).
public struct AlwaysOnRequest: Sendable {
    /// The buffer folder, `<root>/AlwaysOn` (`AppPaths.alwaysOnDirectory`). It must exist.
    public var directory: URL
    /// Wall time, for segment names and `RunBreak`.
    public var now: @Sendable () -> Date
    /// iOS only, for device measurements: "measurement" or "default" (`CaptureDetail.SessionMode`) tries only that
    /// session mode. nil tries measurement, then default.
    public var sessionModeOverride: String?

    public init(directory: URL, now: @escaping @Sendable () -> Date, sessionModeOverride: String? = nil) {
        self.directory = directory; self.now = now; self.sessionModeOverride = sessionModeOverride
    }
}

/// Why an always-on capture could not start or resume.
public enum AlwaysOnFailure: Error, Sendable, Equatable {
    /// iOS will not start or resume recording from the background (`'!int'`, `'!rec'`): only the app in front can.
    case needsForeground
    /// A call or Siri holds the microphone (`'!pri'`, `'siri'`).
    case callInProgress
    /// This device has no built-in microphone (a Mac mini, a Mac Pro, a Mac Studio).
    case noBuiltInMic
    /// The built-in microphone could not be made the input (another input was kept).
    case notBuiltIn
    /// No session mode read back as mixable with other audio, so always-on would stop the user's music.
    case cannotMix
    /// Microphone access is denied.
    case micDenied
    /// Less free space than the buffer's hard floor (`AlwaysOnBuffer.hardFloorBytes`).
    case lowStorage
    /// Anything else, with a short log-safe description (no names, no paths).
    case other(String)
}

/// Why a running always-on capture ended by itself. The caller still calls `stop()`.
public enum AlwaysOnEndReason: Sendable, Equatable {
    case lowStorage
    case mediaServicesReset
    case failed(String)
}

/// What an always-on capture reports. Never carries samples: audio stays inside the capture and its files.
public enum AlwaysOnEvent: Sendable, Equatable {
    /// Capture is running; the detail describes the hardware, input and session mode (nil when unknown).
    case started(CaptureDetail?)
    /// A segment file was closed and is complete on disk.
    case segmentClosed(BufferSegment)
    /// The session was interrupted: the open segment has been closed and the source paused.
    case interrupted
    /// The interruption ended. The controller decides whether to `resume()`.
    case interruptionEnded(shouldResume: Bool)
    /// The built-in input is gone or is no longer the input.
    case inputLost
    /// No audio arrived for 3 s while running (`StallWatch`).
    case stalled
    /// Mac: 10 s of exact zeros (a closed lid, a hardware microphone switch). The audio keeps being written.
    case silent
    /// Capture ended by itself; the open segment has been closed.
    case ended(AlwaysOnEndReason)
}

/// One running always-on capture. Its single consumer of `events` is `AlwaysOnController`.
public protocol AlwaysOnCapture: AnyObject, Sendable {
    var events: AsyncStream<AlwaysOnEvent> { get }
    /// Closes the open segment now and returns it (nil if none is open). The next audio starts a new run.
    func roll() async -> BufferSegment?
    /// Restarts capture after an interruption, a stall or an input loss. Throws `AlwaysOnFailure`.
    func resume() async throws
    /// Closes the open segment and tears capture down. Idempotent: a second call returns nil.
    func stop() async -> BufferSegment?
}

/// Maps an `AVAudioSession` error code (an `NSError.code`) to an `AlwaysOnFailure`.
///
/// The codes are `AVAudioSessionErrorCode` from `CoreAudioTypes.framework/Headers/AudioSessionTypes.h` in the
/// iOS 27 SDK (checked 2026-11-28). Pure, so the macOS test run covers it.
public enum AudioSessionErrorTable {
    /// `AVAudioSessionErrorCodeCannotInterruptOthers`, '!int': a non-mixable session started from the background.
    public static let cannotInterruptOthers = 0x21696E74       // 560557684
    /// `AVAudioSessionErrorCodeCannotStartRecording`, '!rec': recording refused, typically from the background.
    public static let cannotStartRecording = 0x21726563        // 561145187
    /// `AVAudioSessionErrorCodeInsufficientPriority`, '!pri': a higher-priority session (a call) holds the audio.
    public static let insufficientPriority = 0x21707269        // 561017449
    /// `AVAudioSessionErrorCodeSiriIsRecording`, 'siri'.
    public static let siriIsRecording = 0x73697269             // 1936290409
    /// `AVAudioSessionErrorCodeBadParam`, -50: a category, mode and options that do not go together.
    public static let badParam = -50
    /// `AVAudioSessionErrorCodeIncompatibleCategory`, '!cat'.
    public static let incompatibleCategory = 0x21636174        // 560161140

    /// A refusal of the session's configuration itself (its category, mode and options), which another always-on
    /// mode may not meet; every other code is about the session as a whole, which another mode cannot change.
    public static func isConfigurationRefusal(code: Int) -> Bool {
        code == badParam || code == incompatibleCategory
    }

    public static func failure(forCode code: Int) -> AlwaysOnFailure {
        switch code {
        case cannotInterruptOthers, cannotStartRecording: return .needsForeground
        case insufficientPriority, siriIsRecording: return .callInProgress
        default: return .other("OSStatus \(fourCC(code))")
        }
    }

    /// For logs: the four characters when the code is four printable ASCII bytes ("!int"), else the number in
    /// decimal ("-50").
    public static func fourCC(_ code: Int) -> String {
        guard code >= 0, code <= 0xFFFF_FFFF else { return String(code) }
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else { return String(code) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
