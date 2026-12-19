import AppKit
import Observation
import os
import TranscribeCore
import TranscribeFluid
import TranscribeKit

/// Asks whether to record a call another app on this Mac starts (decided 2026-12-14). Call detection
/// (`MacCallDetection`) reports each call's start and end; the pure `CallPromptRules` say which call to ask about and
/// when (only with "Ask to record calls" on, after launch, never while recording or dictating, not again for a call
/// already answered, gone when the call ends); `CallPromptPresenter` shows the prompt at the top right of the screen
/// without taking focus from the call app. Record starts through `MacRecordingStarter` with this Mac's source and origin
/// `.callPrompt`, as every other start does (so before Mac audio's one-time OK, with another app in front, it records
/// the microphone and the HUD says so). Nothing records unless the user chooses Record; no calendar, no joining. When a
/// call the recording covered ends and stays ended for `CallPromptRules.sameCallGap`, the same panel asks whether to
/// stop recording (Keep Recording, Stop Recording); Stop goes through `MacRecordingStarter.stop()` as fn Z does.
///
/// The question's ⋯ (glass build of 2026-12-19): "Don't Ask About Calls" turns `AppSettings.askToRecordCalls` off (the
/// one switch for both prompts; nothing else changes, and Settings → Calls turns it back on), and "Call Settings…"
/// opens Settings → Calls through `showCallSettings`.
@MainActor final class MacCallPrompt {
    /// Opens Settings at the Calls pane. Set once by `MacShortcuts`, which holds the Settings navigator and the window
    /// actions; this class is built without them.
    static var showCallSettings: (@MainActor () -> Void)?

    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "callDetection")
    private let env: AppEnvironment
    private let starter: MacRecordingStarter
    private let dictation: DictationController
    private let hud: HUDPresenter
    private let presenter: CallPromptPresenter
    /// Asks again once a recorded call's end is `sameCallGap` old, since nothing else may happen by then.
    private var stopCheck: Task<Void, Never>?
    private let origin = ContinuousClock.now
    private var rules = CallPromptRules()
    private var observers: [NSObjectProtocol] = []
    private var started = false

    /// - Parameter offScreen: `TRANSCRIBE_CALL_PROMPT`'s `offscreen` (DEBUG): the prompt is put past the screen's edge
    ///   but for a sliver, and may be captured, for screenshots.
    init(env: AppEnvironment, starter: MacRecordingStarter, dictation: DictationController, hud: HUDPresenter,
         offScreen: Bool) {
        self.env = env
        self.starter = starter
        self.dictation = dictation
        self.hud = hud
        presenter = CallPromptPresenter(offScreen: offScreen)
        presenter.onNotNow = { [weak self] prompt in self?.notNow(prompt) }
        presenter.onRecord = { [weak self] prompt, name in self?.record(prompt, name: name) }
        presenter.onKeepRecording = { [weak self] stop in self?.keepRecording(stop) }
        presenter.onStop = { [weak self] stop in self?.stopRecording(stop) }
        presenter.onDontAsk = { [weak self] in self?.dontAsk() }
        presenter.onCallSettings = { MacCallPrompt.showCallSettings?() }
    }

    /// Follows the setting, launch, the recorder and dictation for the life of the app. Once, from `App.init`'s task.
    func start() {
        guard !started else { return }
        started = true
        follow()
        // Whether Transcribe is in front changes what Record would do before Mac audio's one-time OK (the explainer in
        // front, the microphone alone behind), so the prompt's line follows it.
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    /// A call started or ended in another app.
    func handle(_ event: CallEvent) {
        switch event {
        case .started(let bundleID, let pid):
            rules.callStarted(pid: pid, bundleID: bundleID, at: now())
        case .ended(_, let pid):
            rules.callEnded(pid: pid, at: now())
        }
        refresh()
    }

    // MARK: Private

    /// Reads what the rules and the prompt's line depend on, and reads them again whenever any of them changes.
    private func follow() {
        let conditions = withObservationTracking {
            _ = env.recordingSource
            _ = env.settings.macAudioExplained
            return CallPromptConditions(enabled: env.settings.askToRecordCalls, launched: env.isLaunched,
                                        recording: env.recorder.isActive || starter.isStarting,
                                        dictating: dictation.isBusy)
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        rules.update(conditions)
        refresh()
    }

    private func refresh() {
        scheduleStopCheck()
        if let stop = rules.stopPrompt(at: now()) {
            let content = CallPromptContent(kind: .stop(stop), call: stop.call,
                                            title: CallPromptCopy.endedTitle(appName: CallAppName.resolve(stop.bundleID)),
                                            body: CallPromptCopy.endedBody)
            if presenter.show(content) {
                Self.log.notice("Call prompt: \(stop.bundleID, privacy: .public)'s call ended, asking whether to stop")
            }
            return
        }
        guard let prompt = rules.prompt, let call = rules.promptCall else {
            presenter.hide()
            return
        }
        let plan = RecordStartPlan.decide(source: env.recordingSource, explained: env.settings.macAudioExplained,
                                          origin: .callPrompt, appIsActive: NSApplication.shared.isActive)
        let content = CallPromptContent(kind: .record(prompt), call: call,
                                        title: CallPromptCopy.title(appName: CallAppName.resolve(prompt.bundleID)),
                                        body: CallPromptCopy.body(plan))
        if presenter.show(content) {
            Self.log.notice("Call prompt: asking about \(prompt.bundleID, privacy: .public) (pid \(prompt.pid, privacy: .public))")
        }
    }

    private func notNow(_ prompt: CallPromptRules.Prompt) {
        Self.log.notice("Call prompt: Not Now for \(prompt.bundleID, privacy: .public)")
        rules.answer(prompt)
        refresh()
    }

    /// The name typed in the prompt is never logged.
    private func record(_ prompt: CallPromptRules.Prompt, name: String) {
        Self.log.notice("Call prompt: Record for \(prompt.bundleID, privacy: .public)")
        rules.recordChosen(prompt)
        refresh()
        starter.start(origin: .callPrompt, title: name)
    }

    /// The setting goes off; `follow()` sees it, and the rules take the prompt away.
    private func dontAsk() {
        Self.log.notice("Call prompt: Don't Ask About Calls")
        env.settings.askToRecordCalls = false
    }

    private func keepRecording(_ stop: CallPromptRules.StopPrompt) {
        Self.log.notice("Call prompt: Keep Recording after \(stop.bundleID, privacy: .public)'s call")
        rules.answerStop(stop)
        refresh()
    }

    private func stopRecording(_ stop: CallPromptRules.StopPrompt) {
        Self.log.notice("Call prompt: Stop Recording after \(stop.bundleID, privacy: .public)'s call")
        rules.answerStop(stop)
        refresh()
        Task { [starter, hud] in
            guard await starter.stop() != nil else { return }
            if !NSApplication.shared.isActive { hud.show(DictationHUD.meetingSaved) }
        }
    }

    /// Refreshes once the pending stop question is due. Called from every refresh, so the latest end decides.
    private func scheduleStopCheck() {
        stopCheck?.cancel()
        stopCheck = nil
        guard let due = rules.stopPromptDue else { return }
        let wait = due - now()
        guard wait > 0 else { return }
        stopCheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait + 0.25))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    /// Seconds on the continuous clock since this prompt was made.
    private func now() -> TimeInterval {
        let elapsed = (ContinuousClock.now - origin).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }
}

/// The name of the app a call's process stands for, from what macOS says about apps (never a window or the screen).
enum CallAppName {
    /// The running app's name, else the installed app's; nil when the bundle id is not an app's (a system service).
    static func resolve(_ bundleID: String) -> String? {
        let app = CallApp.appBundleID(bundleID)
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app).first?.localizedName {
            return running
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app), url.pathExtension == "app" else {
            return nil
        }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(".app".count)) : name
    }
}
