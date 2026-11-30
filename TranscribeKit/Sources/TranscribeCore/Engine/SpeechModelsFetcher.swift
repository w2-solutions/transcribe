import Foundation

/// Gets the speech models onto the device when they are not inside the app (prototype, 2026-11-30: an iPhone build
/// whose models come from an Apple-hosted asset pack, so an app update does not download them again).
///
/// The engine calls `fetch` at the start of a prepare, before its first stage, and loads the models from the folder
/// it returns: `<root>/parakeet-tdt-0.6b-v3`, `<root>/speaker-diarization` and `<root>/nemotron-3-diarization`, as
/// in `BundledModels/`. An app whose models ship in its bundle has no fetcher.
public protocol SpeechModelsFetcher: Sendable {
    /// Returns the models root once every file is on the device. When the models are already here it returns at
    /// once, needs no network and never calls `onProgress`. Otherwise it calls `onProgress` as the download moves
    /// (0...1, or nil while the size is not known yet), from any thread.
    ///
    /// Throws `SpeechModelsFetchError` with a message for the user, or `CancellationError`.
    func fetch(onProgress: @escaping @Sendable (Double?) -> Void) async throws -> URL
}

/// Why the models could not be fetched, worded for the user (`ModelStatus.failed`).
public struct SpeechModelsFetchError: Error, Sendable, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }

    /// No connection, or the download stopped.
    public static let downloadFailed = SpeechModelsFetchError(
        "The speech models couldn't be downloaded. Check your internet connection and try again.")
    /// The store does not offer this build's models (not uploaded or not processed yet).
    public static let notOffered = SpeechModelsFetchError(
        "The speech models for this version of Transcribe aren't available yet. Try again later.")
    /// The download finished but files are missing.
    public static let incomplete = SpeechModelsFetchError(
        "The downloaded speech models are incomplete. Try again.")
}
