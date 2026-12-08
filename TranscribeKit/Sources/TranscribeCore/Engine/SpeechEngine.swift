import Foundation

public enum EngineKind: String, Sendable { case fluid, fake }

public struct EngineInfo: Sendable, Equatable {
    public let kind: EngineKind
    public let asrDisplayName: String           // "Parakeet"
    public let asrModelID: String               // "parakeet-tdt-0.6b-v3-coreml@7dd20fe6" / "fake-parakeet"
    public let embeddingModel: EmbeddingModelID
    public init(kind: EngineKind, asrDisplayName: String, asrModelID: String, embeddingModel: EmbeddingModelID) {
        self.kind = kind; self.asrDisplayName = asrDisplayName; self.asrModelID = asrModelID
        self.embeddingModel = embeddingModel
    }
}

/// The speech models ship inside the app (read-only), so there is nothing to download or remove:
/// only the on-device prepare (load, the Neural Engine compile of Parakeet and community-1, warm-up) runs.
public enum ModelStatus: Sendable, Equatable {
    case installed          // shipped in the app, not loaded yet
    case preparing          // loading + ANE compile + warm-up
    case ready
    case failed(String)
}

public extension ModelStatus {
    /// The bundled model files are missing or damaged in this copy of the app.
    static let missingFromAppMessage = "Speech models are missing from this copy of Transcribe. Install it again to fix this."
}

public enum LanguageHint: Sendable, Hashable, Codable {
    case automatic
    case language(String)   // ISO 639-1, from Languages.parakeetV3
}

public enum MicPermission: String, Sendable, Equatable { case undetermined, granted, denied }

public struct RecordingRequest: Sendable {
    public var audioURL: URL          // destination: 16 kHz mono Int16 WAV
    public var liveText: Bool         // false when models not ready
    public var language: LanguageHint
    /// What to capture. Anything but `.microphone` needs `SpeechEngine.systemAudioAvailable`, else
    /// `EngineError.sourceUnavailable`. With `.both`, `audioURL` gets the mix (live text, playback and separation
    /// read it as before) and `stems` the per-stream files.
    public var sources: CaptureSources
    /// Where a `.both` recording writes its per-stream files; nil means `CaptureStems.beside(audioURL:)`.
    /// Ignored for the other sources.
    public var stems: CaptureStems?
    public init(audioURL: URL, liveText: Bool, language: LanguageHint, sources: CaptureSources = .microphone,
                stems: CaptureStems? = nil) {
        self.audioURL = audioURL; self.liveText = liveText; self.language = language
        self.sources = sources; self.stems = stems
    }
}

public struct LiveText: Sendable, Equatable {
    public var confirmed: String
    public var volatile: String
    public init(confirmed: String = "", volatile: String = "") { self.confirmed = confirmed; self.volatile = volatile }
    public var isEmpty: Bool { confirmed.isEmpty && volatile.isEmpty }
}

public enum PauseReason: Sendable, Equatable { case user, interruption, routeLost }
public enum LiveTextUnavailableReason: Sendable, Equatable { case modelsNotReady, pausedInBackground, failed(String) }
public enum RecordingEndReason: Sendable, Equatable { case lowStorage, mediaServicesReset, failed(String) }

/// Something about Mac audio the recording window shows while recording goes on.
public enum RecordingNotice: Sendable, Equatable {
    /// Mac audio has been exactly silent for a while although another app is playing sound: most likely access to
    /// Mac audio is off (System Settings → Privacy & Security → Screen & System Audio Recording).
    case systemAudioSilent
    /// As `systemAudioSilent`, but the Mac's output is muted, which silences Mac audio (measured 2026-12-01 on
    /// built-in speakers): the note says to unmute, and offers no Privacy Settings.
    case systemAudioMuted
    /// Mac audio has sound again after `systemAudioMuted` (the output was unmuted): the muted note goes.
    case systemAudioUnmuted
    /// Mac audio stopped and could not be restarted. In a Both recording the microphone carries on.
    case systemAudioLost
    /// Mac audio came back after `systemAudioLost` (a later device change or a retry rebuilt it): the lost note goes.
    case systemAudioRestored
    /// Both only: the microphone stopped (a Bluetooth headset switching mode as a call app takes it, a device change
    /// it could not restart after) and Mac audio carries on while the microphone is tried again.
    case microphoneLost
    /// The microphone's audio arrives again after `microphoneLost`: the lost note goes.
    case microphoneRestored
}

public enum RecordingEvent: Sendable, Equatable {
    /// ~20 Hz; elapsed excludes pauses; level 0...1 smoothed. `systemLevel` is Mac audio's level in a Both
    /// recording (then `level` is the microphone's), else nil.
    case tick(elapsed: TimeInterval, level: Float, systemLevel: Float? = nil)
    case notice(RecordingNotice)
    case liveText(LiveText)
    case liveTextUnavailable(LiveTextUnavailableReason)
    case paused(PauseReason)
    case resumed
    case endedBySystem(RecordingEndReason)           // capture stopped; caller must still call stop()
}

public struct CapturedAudio: Sendable, Equatable {
    public var url: URL
    public var duration: TimeInterval
    public var marks: [TimeInterval]      // audio-timeline offsets
    public var peaks: [Float]             // <= 200 bins, 0...1
    /// The hardware and input route it was captured with (log-only); nil when unknown.
    public var detail: CaptureDetail?
    /// The per-stream files of a Both recording, on the same timeline as `url`; nil for every other recording.
    public var stems: CaptureStems?
    public init(url: URL, duration: TimeInterval, marks: [TimeInterval], peaks: [Float], detail: CaptureDetail? = nil,
                stems: CaptureStems? = nil) {
        self.url = url; self.duration = duration; self.marks = marks; self.peaks = peaks; self.detail = detail
        self.stems = stems
    }
}

/// One live capture session. Single consumer of `events` (RecorderController).
public protocol LiveRecording: AnyObject, Sendable {
    var events: AsyncStream<RecordingEvent> { get }
    func pause() async
    func resume() async
    func markMoment() async -> TimeInterval
    func setLiveTextEnabled(_ enabled: Bool) async
    /// Finalises the WAV header and finishes live ASR. Capture has ended once this returns or throws:
    /// a session is never stopped twice.
    func stop() async throws -> CapturedAudio
    func discard() async                           // stops and deletes the file
}

public enum EngineError: Error, Sendable, Equatable {
    case modelsMissing
    case noSpeech              // diarizer found no speech (FluidAudio .noSpeechDetected)
    case tooShort              // audio below ASR minimum
    case microphoneDenied
    /// The recording asked for a source this engine or device cannot capture (Mac audio on an iPhone).
    case sourceUnavailable
    case cancelled
    case failed(String)
}

/// What the app talks to. Real: FluidSpeechEngine. Fake: FakeSpeechEngine.
/// Every model-using call is made by at most one caller at a time (ProcessingCoordinator guarantees it).
public protocol SpeechEngine: Sendable {
    var info: EngineInfo { get }

    // Models
    func modelStatus() async -> ModelStatus
    func prepareModels() async throws                 // load + 1 s silent warm-up; idempotent
    /// The same prepare, reporting its plan and each stage as it starts and finishes (`PrepareEvent`). Only the
    /// caller that starts the prepare gets events. The default sends none.
    func prepareModels(onEvent: @escaping @Sendable (PrepareEvent) -> Void) async throws

    // Microphone
    func microphonePermission() async -> MicPermission
    func requestMicrophonePermission() async -> Bool
    /// Whether `startRecording` can capture Mac audio (`CaptureSources.both` and `.macAudio`). False on iOS and by
    /// default. macOS has no API that asks for or reads Mac audio access before the first capture.
    var systemAudioAvailable: Bool { get }

    // Capture (works without models; live text only when models are ready and request.liveText)
    func startRecording(_ request: RecordingRequest) async throws -> any LiveRecording
    /// Starts always-on listening: the built-in microphone into the rolling buffer in `request.directory`, never
    /// live text and never model work. Throws `AlwaysOnFailure` (`.micDenied`, `.noBuiltInMic`, `.cannotMix`, ...);
    /// engines without always-on throw `EngineError.sourceUnavailable` (the default).
    func startAlwaysOn(_ request: AlwaysOnRequest) async throws -> any AlwaysOnCapture

    // Post-processing, always one after the other
    func transcribe(_ audio: URL, language: LanguageHint,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> [TimedWord]
    /// Dictation's transcription: the same, rescored towards `vocabulary` when this engine can (the Mac's real engine
    /// once its keyword model has loaded). An empty vocabulary is the plain transcription. The default ignores the
    /// vocabulary.
    func transcribe(_ audio: URL, language: LanguageHint, vocabulary: [VocabularyTerm],
                    progress: @escaping @Sendable (Double) -> Void) async throws -> [TimedWord]
    func separateSpeakers(_ audio: URL,
                          progress: @escaping @Sendable (Double) -> Void) async throws -> SpeakerSeparation
    /// One normalised vector per span, same order. Spans must be inside the file.
    func embedVoice(_ audio: URL, spans: [TimeRange]) async throws -> [VoiceVector]
}

public extension SpeechEngine {
    /// Engines that record the microphone only.
    var systemAudioAvailable: Bool { false }

    /// Engines without always-on (test doubles).
    func startAlwaysOn(_ request: AlwaysOnRequest) async throws -> any AlwaysOnCapture {
        throw EngineError.sourceUnavailable
    }

    /// Engines without word boosting (test doubles): the plain transcription.
    func transcribe(_ audio: URL, language: LanguageHint, vocabulary: [VocabularyTerm],
                    progress: @escaping @Sendable (Double) -> Void) async throws -> [TimedWord] {
        try await transcribe(audio, language: language, progress: progress)
    }

    /// Engines without stage reporting (test doubles): the plain prepare, no events.
    func prepareModels(onEvent: @escaping @Sendable (PrepareEvent) -> Void) async throws {
        try await prepareModels()
    }
}
