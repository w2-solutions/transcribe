import AppKit
import Observation
import os
import TranscribeCore
import TranscribeKit

/// One starter for every way of starting a recording on the Mac (redesign §3.5.3): the toolbar record control and its
/// menu, ⌘N and File → Record From, the empty list, the `recording` launch route, the "Start or stop a recording"
/// shortcut, the menu bar item and the call prompt's Record. It asks the pure `RecordStartPlan` what to do with this
/// Mac's source:
///
/// - `.start`: records; a start from inside the app shows the recording in the main window's detail pane
///   (`MacRecordingPane`; glass build of 2026-12-19, `recording-in-place.md`); the shortcut, the menu bar item and the
///   call prompt with Transcribe in front show the small Recording window, and otherwise the HUD says what started
///   (the shortcut names its key, the menu bar item does not).
/// - `.explainFirst`: the main window shows the Mac audio explainer (`explainer`), which then records, records the
///   microphone (Microphone Only) or records nothing (Cancel).
/// - `.startMicrophoneFallback`: the shortcut, the menu bar item or the call prompt with another app in front before the
///   explainer was answered. Records the microphone only, never brings Transcribe forward, leaves the setting alone and
///   remembers the fallback, so the sidebar asks for the one-time OK (`AppSettings.macAudioNeedsOK`).
///
/// A start may carry a title typed before the recording existed (the call prompt's meeting name): it is given to the
/// recording as soon as the recording starts.
///
/// A denied microphone and a dictation in progress behave as before: in the app, the microphone sheet or "Can't
/// record"; from another app, the HUD.
@MainActor @Observable
final class MacRecordingStarter {
    /// What the explainer sheet does with its buttons.
    enum ExplainerMode: Equatable {
        /// Before a recording: Continue records `sources`, Microphone Only records the microphone, Cancel nothing. Either
        /// recording gets `title` when one was typed.
        case record(CaptureSources, origin: RecordStartOrigin, title: String? = nil)
        /// From the sidebar's "Mac audio needs a one-time OK": the same choices, recording nothing.
        case saveOnly
    }

    struct ExplainerRequest: Identifiable, Equatable {
        let id = UUID()
        let mode: ExplainerMode
    }

    /// The microphone was denied while starting from inside the app: the main window shows `MicDeniedSheet`.
    struct MicDeniedRequest: Identifiable, Equatable {
        let id = UUID()
        /// Both mode: the sheet also offers to record Mac audio only.
        let duringBoth: Bool
    }

    /// The explainer the main window presents (nil: none).
    var explainer: ExplainerRequest?
    /// The microphone sheet the main window presents (nil: none).
    var micDenied: MicDeniedRequest?
    /// "Can't record" with this message, shown by the main window.
    var failure: String?

    @ObservationIgnored private let env: AppEnvironment
    @ObservationIgnored private let router: Router
    @ObservationIgnored private let selection: MacSelection
    @ObservationIgnored private let opener: MacWindowOpener
    @ObservationIgnored private let dictation: DictationController
    @ObservationIgnored private let hud: HUDPresenter
    @ObservationIgnored private let shortcutSettings: ShortcutSettings
    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "recording")
    /// A start is on its way: the recorder only reports `.starting` once its task runs, so a second request in between
    /// must not start another.
    private(set) var isStarting = false

    init(env: AppEnvironment, router: Router, selection: MacSelection, opener: MacWindowOpener,
         dictation: DictationController, hud: HUDPresenter, shortcutSettings: ShortcutSettings) {
        self.env = env; self.router = router; self.selection = selection; self.opener = opener
        self.dictation = dictation; self.hud = hud; self.shortcutSettings = shortcutSettings
    }

    /// The record control is disabled while a dictation runs ("Finish dictating first.").
    var isBlockedByDictation: Bool { dictation.isBusy }

    // MARK: Starting

    /// Starts a recording with this Mac's source, from `origin`, titled `title` when one was typed. While a recording
    /// runs, an in-app origin shows it where it is, the pane or the Recording window, instead (the shortcut and the
    /// menu bar item stop it through `MeetingShortcut`).
    func start(origin: RecordStartOrigin, title: String? = nil) {
        if env.recorder.isActive {
            if !origin.isBackground { showRunningRecording() }
            return
        }
        guard !isStarting, env.recorder.state == .idle else { return }
        if dictation.isBusy, origin.isBackground {
            hud.show(DictationHUD.meetingRefusedBusy)
            return
        }
        let plan = RecordStartPlan.decide(source: env.recordingSource, explained: env.settings.macAudioExplained,
                                          origin: origin, appIsActive: NSApplication.shared.isActive)
        switch plan {
        case .start(let sources):
            run(sources, origin: origin, fallback: false, title: title)
        case .explainFirst(let sources):
            explain(.record(sources, origin: origin, title: title))
        case .startMicrophoneFallback:
            run(.microphone, origin: origin, fallback: true, title: title)
        }
    }

    /// File → Record From and the record control's menu: remembers `source` as this Mac's setting, then records with it
    /// (explaining Mac audio first when it has never been explained).
    func record(from source: CaptureSources, origin: RecordStartOrigin) {
        guard !env.recorder.isActive, !isStarting else { return }
        env.settings.recordingSource = source
        start(origin: origin)
    }

    /// The sidebar's "Mac audio needs a one-time OK": the explainer, recording nothing.
    func explainWithoutRecording() {
        // Its Microphone Only would change the source mid-recording.
        guard !env.recorder.isActive else { return }
        explain(.saveOnly)
    }

    // MARK: The explainer's buttons

    /// Continue: Mac audio is explained for good; a recording request records with its sources.
    func explainerContinue() {
        guard let request = explainer else { return }
        explainer = nil
        env.settings.macAudioExplained = true
        if case .record(let sources, let origin, let title) = request.mode {
            run(sources, origin: origin, fallback: false, title: title)
        }
    }

    /// Microphone Only: the microphone becomes this Mac's source and, for a recording request, is recorded now. Mac
    /// audio stays unexplained, so choosing it later explains first.
    func explainerMicrophoneOnly() {
        guard let request = explainer else { return }
        explainer = nil
        // A save-only explainer left open when a recording began (fn Z from another app) changes nothing now.
        if case .saveOnly = request.mode, env.recorder.isActive { return }
        env.settings.recordingSource = .microphone
        if case .record(_, let origin, let title) = request.mode {
            run(.microphone, origin: origin, fallback: false, title: title)
        }
    }

    /// Cancel (and Esc): nothing is recorded and nothing remembered.
    func explainerCancel() {
        explainer = nil
    }

    /// The microphone sheet's "Record Mac audio only" (Both mode): Mac audio becomes the source and records.
    func recordMacAudioOnlyAfterDenial() {
        record(from: .macAudio, origin: .recordControl)
    }

    // MARK: Stopping

    /// Stops the recording and selects it in the list. Returns its id, or nil when nothing stopped.
    @discardableResult
    func stop() async -> UUID? {
        guard let id = try? await env.recorder.stop() else { return nil }
        MacHomeState.shared.liveChatOpen = false
        router.isRecordingPresented = false
        // The main window's `onChange` closes the Recording window, but only while the main window is open.
        opener.dismiss("recording")
        selection.showLibraryRecording(id)
        return id
    }

    // MARK: Private

    /// A title typed before the recording began. Blank leaves it untitled; a failed save leaves it untitled too (the
    /// recording itself goes on).
    private func name(_ id: UUID, _ title: String) {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try env.store.rename(id: id, title: title)
        } catch {
            Self.log.error("Couldn't title the new recording: \(String(describing: error), privacy: .public)")
        }
    }

    private func explain(_ mode: ExplainerMode) {
        // Only ever reached with Transcribe in front, or from inside it; the sheet needs the main window.
        if !NSApplication.shared.isActive { NSApplication.shared.activate() }
        opener.open("main")
        explainer = ExplainerRequest(mode: mode)
    }

    /// Shows the recording that just started. In-app origins (the Record capsule, the menus, a launch route): the main
    /// window's detail pane. The shortcut, the menu bar item and the call prompt: the small Recording window, so the
    /// main window is left as it was.
    private func showRecording(origin: RecordStartOrigin) {
        if origin.isBackground {
            showRecordingWindow()
        } else {
            showRecordingPane()
        }
    }

    /// The recording that is running, where it already shows: the detail pane, or the Recording window after Pop Out
    /// or a start from the shortcut, the menu bar item or a call prompt. Never both (the Now card's recording line).
    func showRunningRecording() {
        guard env.recorder.isActive else { return }
        switch MacHomeState.shared.recordingPlacement {
        case .pane: showRecordingPane()
        case .window: showRecordingWindow()
        }
    }

    private func showRecordingPane() {
        let home = MacHomeState.shared
        home.recordingPlacement = .pane
        home.show(.recordings)
        selection.showsLiveRecording = true
        // The main window may be closed.
        opener.open("main")
    }

    private func showRecordingWindow() {
        let home = MacHomeState.shared
        home.recordingPlacement = .window
        home.liveChatOpen = false
        selection.showsLiveRecording = false
        router.presentRecording()
        // The main window may be closed, and it is what turns `isRecordingPresented` into a window.
        opener.open("recording")
    }

    // MARK: Pop Out and back

    /// The pane's Pop Out: the recording moves to the small Recording window and the detail pane goes back to the
    /// selected transcript. The chat over the live text closes with the pane (it is never saved).
    func popOut() {
        guard env.recorder.isActive else { return }
        showRecordingWindow()
    }

    /// The window's "Show in Transcribe": the recording moves into the main window's detail pane and the Recording
    /// window closes.
    func showInApp() {
        guard env.recorder.isActive else { return }
        router.isRecordingPresented = false
        opener.dismiss("recording")
        if !NSApplication.shared.isActive { NSApplication.shared.activate() }
        showRecordingPane()
    }

    private func run(_ sources: CaptureSources, origin: RecordStartOrigin, fallback: Bool, title: String? = nil) {
        guard !isStarting else { return }
        isStarting = true
        env.player.stop()
        Task {
            defer { isStarting = false }
            do {
                let id = try await env.recorder.start(sources: sources)
                if let title { name(id, title) }
                // A start from another app shows no screen: should the pane be asked for later, it is the window's
                // "Show in Transcribe" or the capturing row that moves it.
                if origin.isBackground { MacHomeState.shared.recordingPlacement = .window }
                if fallback {
                    env.settings.macAudioFallbackSeen = true
                    hud.show(DictationHUD.recordingMicrophoneFallback)
                } else if !origin.isBackground || NSApplication.shared.isActive {
                    showRecording(origin: origin)
                } else if origin == .shortcut {
                    hud.show(DictationHUD.meetingStarted(bindings: shortcutSettings.bindings, source: sources))
                } else {
                    hud.show(MenuBarCopy.recordingStarted(source: sources))
                }
            } catch EngineError.microphoneDenied {
                if origin.isBackground && !NSApplication.shared.isActive {
                    hud.show(DictationHUD.micDenied)
                } else {
                    opener.open("main")
                    micDenied = MicDeniedRequest(duringBoth: sources == .both)
                }
            } catch {
                let message = LibraryErrors.message(for: error)
                if origin.isBackground && !NSApplication.shared.isActive {
                    hud.show(DictationHUD.meetingFailed(message))
                } else {
                    opener.open("main")
                    failure = message
                }
            }
        }
    }
}

/// The order of the source choices in the record control's menu and File → Record From (redesign §3.5.1): the default
/// first.
enum RecordSourceOrder {
    static let all: [CaptureSources] = [.both, .microphone, .macAudio]
}
