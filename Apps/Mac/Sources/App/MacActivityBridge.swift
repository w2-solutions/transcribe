import Foundation
import Observation
import Synchronization
import TranscribeKit

/// Keeps the Mac awake while a recording is processed, or while the speech models prepare (`beginShortTask`): holds
/// a user-initiated `ProcessInfo` activity (idle system sleep disabled) from `begin` to `end`. The Mac never takes the
/// time away, so `onExpire` is never called.
nonisolated final class MacActivityBridge: BackgroundTaskBridge {
    /// `beginActivity`'s opaque token, which is only handed back to `endActivity`.
    private struct Activity: @unchecked Sendable { let object: NSObjectProtocol }
    private let activities = Mutex<[BackgroundToken: Activity]>([:])

    init() {}

    func begin(recordingID: UUID, title: String,
               onExpire: @escaping @Sendable () -> Void) async -> BackgroundToken? {
        let token = BackgroundToken()
        let activity = Activity(object: ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Processing \(title)"))
        activities.withLock { $0[token] = activity }
        return token
    }

    func beginShortTask(name: String, onExpire: @escaping @Sendable () -> Void) async -> BackgroundToken? {
        let token = BackgroundToken()
        let activity = Activity(object: ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: name))
        activities.withLock { $0[token] = activity }
        return token
    }

    func update(_ token: BackgroundToken, fraction: Double, subtitle: String) async {}

    func end(_ token: BackgroundToken, success: Bool) async {
        let activity = activities.withLock { $0.removeValue(forKey: token) }
        if let activity { ProcessInfo.processInfo.endActivity(activity.object) }
    }
}

/// Keeps the Mac awake while a recording or a dictation is being captured (the processing activity above covers the
/// rest), and while a recording plays during always-on listening: its `kAudioHardwarePropertySleepingIsAllowed` covers
/// the player's output IO too (`KeepAwake`). Owned by the app, not a window: closing the main window during a recording must not let the
/// Mac sleep.
@MainActor final class CaptureActivity {
    private var activity: NSObjectProtocol?
    private var heldReason: String?
    private var following = false

    /// Follows `reason` (nil lets the Mac sleep) for the life of the app, whichever windows are open. Calling it again
    /// does nothing.
    func follow(_ reason: @escaping @MainActor @Sendable () -> String?) {
        guard !following else { return }
        following = true
        observe(reason)
    }

    private func observe(_ reason: @escaping @MainActor @Sendable () -> String?) {
        let current = withObservationTracking { reason() } onChange: { [weak self] in
            Task { @MainActor in self?.observe(reason) }
        }
        set(reason: current)
    }

    /// Holds one activity under `reason`; a new reason begins its activity before the old one ends, so there is no gap.
    func set(reason: String?) {
        guard reason != heldReason else { return }
        let previous = activity
        activity = reason.map {
            ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: $0)
        }
        heldReason = reason
        if let previous { ProcessInfo.processInfo.endActivity(previous) }
    }
}
