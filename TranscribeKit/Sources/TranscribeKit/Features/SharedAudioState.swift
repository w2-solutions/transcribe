import Foundation
import TranscribeCore

/// Where a shared copy's audio is, for the shared transcript's player and banner (`sharing-ui.md` "Kit types"). Its
/// own wait cases: a copy is not the user's library, so there is no "sync paused" (receiving needs no sync switch).
public enum SharedAudioState: Equatable, Sendable {
    /// The copy is below the audio level: no audio, no banner.
    case none
    /// Shared at the audio level, but the sender's audio has not reached iCloud yet.
    case notArrived
    /// In iCloud (`bytes`), waiting for something before it downloads by itself.
    case inICloud(bytes: Int64, wait: Wait)
    case downloading(Double?)
    case failed
    /// Downloaded: the file to play.
    case local(URL)
    /// The audio is in a format this build cannot play.
    case needsUpdate

    public enum Wait: String, Equatable, Sendable {
        /// Automatic downloads wait for Wi-Fi (or Ethernet on the Mac); the iPhone also waits for a recording older
        /// than 30 days to be asked for.
        case network
        case lowPower
        /// Not enough room on this device.
        case room
        /// Nothing about this device holds it: it downloads by itself in turn (after a recording or processing ends,
        /// once its retry wait is over, or in front).
        case queued
    }

    /// - Parameters:
    ///   - level: the copy's level (nil: unknown, no audio).
    ///   - audioInCloud: `SharedCopy.audioInCloud`.
    ///   - file: the downloaded file, when it exists on disk.
    ///   - format: `SharedCopy.audioFormat`.
    ///   - progress: a download in flight (`SharedWithMeCoordinator.downloadProgress`).
    ///   - failed: the last download failed.
    ///   - wait: why an automatic download is not running now.
    public static func make(level: ShareLevel?, audioInCloud: Bool, bytes: Int64, file: URL?, format: String?,
                            progress: Double?, failed: Bool, wait: Wait) -> SharedAudioState {
        guard level == .audio else { return .none }
        if let format, !AudioFormat(rawValue: format).isPlayable { return .needsUpdate }
        if let file { return .local(file) }
        if let progress { return .downloading(progress) }
        guard audioInCloud else { return .notArrived }
        if failed { return .failed }
        return .inICloud(bytes: bytes, wait: wait)
    }

    /// There is audio to play here.
    public var playableURL: URL? { if case .local(let url) = self { url } else { nil } }
}

public extension DeviceCopy {
    /// The shared transcript's audio banner: where the copy's audio is, with the one button that helps (Download Now
    /// and Try Again call `SharedWithMeCoordinator.downloadNow`). Nil when the audio is here or the copy has none.
    func sharedAudioBanner(_ state: SharedAudioState) -> AudioBannerCopy? {
        let network = platform == .mac ? "Wi-Fi or Ethernet" : "Wi-Fi"
        switch state {
        case .none, .local:
            return nil
        case .notArrived:
            return AudioBannerCopy(text: SharingCopy.audioNotArrived)
        case .downloading(let fraction):
            guard let fraction else { return AudioBannerCopy(text: "Downloading audio…") }
            let percent = Int((min(max(fraction, 0), 1) * 100).rounded())
            return AudioBannerCopy(text: "Downloading audio… \(percent)%")
        case .inICloud(let bytes, let wait):
            let size = AudioCopy.size(bytes)
            switch wait {
            case .queued:
                return AudioBannerCopy(text: "Audio is in iCloud (\(size)) and downloads shortly.", action: .downloadNow)
            case .network:
                return AudioBannerCopy(text: "Audio is in iCloud (\(size)). It downloads on \(network).", action: .downloadNow)
            case .lowPower:
                return AudioBannerCopy(text: "Audio is in iCloud (\(size)). It downloads when Low Power Mode is off.",
                                       action: .downloadNow)
            case .room:
                return AudioBannerCopy(text: "There isn't enough storage on this \(platform.noun) to download the audio (\(size)).",
                                       action: .tryAgain)
            }
        case .failed:
            return AudioBannerCopy(text: "Couldn't download the audio. Check your connection and try again.", action: .tryAgain)
        case .needsUpdate:
            return AudioBannerCopy(text: "Update Transcribe to play this audio.")
        }
    }
}
