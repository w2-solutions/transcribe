import AppKit
import os
import TranscribeCore
import TranscribeFluid

/// Call detection: `CallWatch` notices when another app on this Mac starts or ends a call (category `callDetection`)
/// and hands each start and end to `onEvent`, the call prompt (`MacCallPrompt`), which asks whether to record. Started
/// once from `App.init`'s task, after the previous copy of a relaunch has quit. As the global shortcuts: off in UI-test
/// and fake-engine runs, and not started while another copy of Transcribe runs (a Debug build beside
/// `/Applications/Transcribe.app`); it starts once that copy quits, asked again a second later in case the workspace
/// still lists it (as `MacAlwaysOnWatcher` does).
///
/// DEBUG builds only: `-callDetectionLive` watches for real calls in a fake-engine run (never in UI tests), so the prompt
/// can be tried on a real call without the real library; `TRANSCRIBE_CALL_PROMPT` (fake engine and UI tests) plays out
/// one call instead of watching (`FakeCall`).
@MainActor final class MacCallDetection {
    /// How long after another copy quit the check runs a second time.
    static let otherCopyRecheck: Duration = .seconds(1)
    /// The pid a played-out call reports (the prompt only keys calls by it, and no real process is watched while a call is played out).
    static let fakeCallPID: pid_t = 99_999

    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "callDetection")
    private let config: LaunchConfig
    private let otherCopyRunning: @MainActor () -> Bool
    private let onEvent: @MainActor (CallEvent) -> Void
    private var watch: CallWatch?
    private var observer: NSObjectProtocol?
    private var started = false

    init(config: LaunchConfig, otherCopyRunning: @escaping @MainActor () -> Bool,
         onEvent: @escaping @MainActor (CallEvent) -> Void) {
        self.config = config
        self.otherCopyRunning = otherCopyRunning
        self.onEvent = onEvent
    }

    /// Starts watching, or waits for the other copy to quit. Calling it again does nothing.
    func start() {
        guard !started else { return }
        started = true
        #if DEBUG
        if let call = config.fakeCall {
            Self.log.info("Call detection: playing out a call from \(call.bundleID, privacy: .public)")
            playOut(call)
            return
        }
        #endif
        // `callDetectionLive` is false in Release builds whatever the arguments say.
        if config.uiTesting || (config.useFakeEngine && !config.callDetectionLive) {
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
        let ownBundleIDs = Set([Bundle.main.bundleIdentifier, Self.releasedBundleID].compactMap { $0 })
        let watch = CallWatch(ownBundleIDs: ownBundleIDs) { [weak self] event in
            Task { @MainActor in self?.onEvent(event) }
        }
        self.watch = watch
        Task { await watch.start() }
    }

    #if DEBUG
    /// `TRANSCRIBE_CALL_PROMPT`: the call starts `after` seconds after launch and, with `ends`, ends that long after it
    /// started.
    private func playOut(_ call: FakeCall) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(call.after))
            self?.onEvent(.started(bundleID: call.bundleID, pid: Self.fakeCallPID))
            guard let ends = call.ends else { return }
            try? await Task.sleep(for: .seconds(ends))
            self?.onEvent(.ended(bundleID: call.bundleID, pid: Self.fakeCallPID))
        }
    }
    #endif
}
