import AppKit
import TranscribeKit

/// What always-on needs to hear from macOS (design §9), for the life of the app, whichever windows are open:
/// - sleep and wake (`systemWillSleep` closes the segment and stops; `systemDidWake` starts again 2 s later);
/// - fast user switching (another user's session in front pauses always-on, and coming back resumes it);
/// - another copy of Transcribe quitting (this copy then repairs, prunes and arms; asked once more a second later in
///   case the workspace still lists the copy that just quit);
/// - the displays changing (a lid opened: a silent microphone is tried again);
/// - one of Transcribe's menus opening (the menu bar item's included): the buffer is read again, so the status line
///   and the Save items are current rather than as of the last segment close.
///
/// A screen lock is not observed: always-on keeps listening while the screen is locked.
@MainActor final class MacAlwaysOnWatcher {
    private let alwaysOn: AlwaysOnController
    private let settings: AppSettings
    /// Kept for the life of the app (the watcher is never released).
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var started = false

    /// How long after another copy quit the check runs a second time.
    static let otherCopyRecheck: Duration = .seconds(1)

    init(alwaysOn: AlwaysOnController, settings: AppSettings) {
        self.alwaysOn = alwaysOn
        self.settings = settings
    }

    /// Starts observing. Calling it again does nothing.
    func start() {
        guard !started else { return }
        started = true
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification) { $0.alwaysOn.systemWillSleep() }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.alwaysOn.systemDidWake() }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.alwaysOn.sessionActive(false) }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.alwaysOn.sessionActive(true) }
        let token = workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil,
                                          queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            let pid = app?.processIdentifier
            MainActor.assumeIsolated { self?.applicationTerminated(bundleID: bundleID, pid: pid) }
        }
        observers.append((workspace, token))
        let center = NotificationCenter.default
        observe(center, NSApplication.didChangeScreenParametersNotification) { $0.alwaysOn.screenChanged() }
        observe(center, NSMenu.didBeginTrackingNotification) { watcher in
            if watcher.settings.alwaysOn { watcher.alwaysOn.refreshBuffer() }
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ action: @escaping @MainActor (MacAlwaysOnWatcher) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self)
            }
        }
        observers.append((center, token))
    }

    /// Only another copy of this app (same bundle id, another process) counts.
    private func applicationTerminated(bundleID: String?, pid: pid_t?) {
        guard let bundleID, bundleID == Bundle.main.bundleIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return }
        alwaysOn.otherCopyMayHaveQuit()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.otherCopyRecheck)
            self?.alwaysOn.otherCopyMayHaveQuit()
        }
    }
}
