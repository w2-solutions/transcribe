import AppKit
import os
import TranscribeCore
import TranscribeFluid

/// Call detection (2026-12-01, detection only): `CallWatch` logs when another app on this Mac starts or ends a call
/// (category `callDetection`). It shows nothing, offers nothing and changes no recording; how an offer to record would
/// fit with one-button recording is still open. Started once from `App.init`'s task, after the previous copy of a
/// relaunch has quit. As the global shortcuts: off in UI-test and fake-engine runs, and not started while another copy
/// of Transcribe runs (a Debug build beside `/Applications/Transcribe.app`); it starts once that copy quits, asked again
/// a second later in case the workspace still lists it (as `MacAlwaysOnWatcher` does).
@MainActor final class MacCallDetection {
    /// How long after another copy quit the check runs a second time.
    static let otherCopyRecheck: Duration = .seconds(1)

    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "callDetection")
    private let config: LaunchConfig
    private let otherCopyRunning: @MainActor () -> Bool
    private var watch: CallWatch?
    private var observer: NSObjectProtocol?
    private var started = false

    init(config: LaunchConfig, otherCopyRunning: @escaping @MainActor () -> Bool) {
        self.config = config
        self.otherCopyRunning = otherCopyRunning
    }

    /// Starts watching, or waits for the other copy to quit. Calling it again does nothing.
    func start() {
        guard !started else { return }
        started = true
        if config.uiTesting || config.useFakeEngine {
            Self.log.info("Call detection: off in test runs")
            return
        }
        guard otherCopyRunning() else {
            startWatching()
            return
        }
        Self.log.info("Call detection: waiting for the other copy of Transcribe to quit")
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Bundle.main.bundleIdentifier else { return }
                MainActor.assumeIsolated { self?.otherCopyMayHaveQuit() }
            }
    }

    private func otherCopyMayHaveQuit() {
        startIfAlone()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.otherCopyRecheck)
            self?.startIfAlone()
        }
    }

    private func startIfAlone() {
        guard watch == nil, !otherCopyRunning() else { return }
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        startWatching()
    }

    /// The released app's bundle id: a copy under another one (a Debug preview copy) never counts it as a call either.
    static let releasedBundleID = "ai.w2solutions.transcribe.mac"

    private func startWatching() {
        let watch = CallWatch(ownBundleIDs: Set([Bundle.main.bundleIdentifier, Self.releasedBundleID].compactMap { $0 }))
        self.watch = watch
        Task { await watch.start() }
    }
}
