import Foundation
import Observation

/// Tells macOS that always-on is listening (design §9): a user-initiated `ProcessInfo` activity that still lets the Mac
/// sleep when idle (`.userInitiatedAllowingIdleSystemSleep`), held while always-on holds the microphone and no
/// recording runs. It never disables idle sleep: the Mac may sleep while listening, and always-on stops on willSleep
/// and starts again after waking (`MacAlwaysOnWatcher`). A recording's own activity (`CaptureActivity`, which keeps the
/// Mac awake) takes over while one runs. Owned by the app, not a window.
@MainActor final class ListeningActivity {
    static let reason = "Always-on listening"

    private var activity: NSObjectProtocol?
    private var following = false

    /// Follows `listening` for the life of the app, whichever windows are open. Calling it again does nothing.
    func follow(_ listening: @escaping @MainActor @Sendable () -> Bool) {
        guard !following else { return }
        following = true
        observe(listening)
    }

    private func observe(_ listening: @escaping @MainActor @Sendable () -> Bool) {
        let on = withObservationTracking { listening() } onChange: { [weak self] in
            Task { @MainActor in self?.observe(listening) }
        }
        set(listening: on)
    }

    func set(listening: Bool) {
        if listening, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                             reason: Self.reason)
        } else if !listening, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}
