import AppKit
import TranscribeCore
import TranscribeKit

/// "Start or stop a recording" from any app: what the record button does, without a view. A start goes through
/// `MacRecordingStarter` with this Mac's recording source, so it never brings Transcribe forward or opens a window while
/// another app is in front; a short notice (the HUD) and the Dock badge show instead. Before the Mac audio explainer
/// has been answered, a start with another app in front records the microphone only and the HUD says so. With
/// Transcribe in front it presents the Recording window as the toolbar control does (or the explainer first).
@MainActor final class MeetingShortcut {
    private let env: AppEnvironment
    private let starter: MacRecordingStarter
    private let dictation: DictationController
    private let hud: HUDPresenter

    init(env: AppEnvironment, starter: MacRecordingStarter, dictation: DictationController, hud: HUDPresenter) {
        self.env = env; self.starter = starter; self.dictation = dictation; self.hud = hud
    }

    /// `fromMenuBar`: the menu bar's New Recording, whose HUD names no shortcut.
    func toggle(fromMenuBar: Bool = false) {
        if dictation.isBusy {
            hud.show(DictationHUD.meetingRefusedBusy)
            return
        }
        guard !starter.isStarting else { return }
        switch env.recorder.state {
        case .starting, .stopping:
            return
        case .recording, .paused:
            stop()
        case .idle:
            starter.start(origin: fromMenuBar ? .menuBarItem : .shortcut)
        }
    }

    private func stop() {
        Task {
            guard await starter.stop() != nil else { return }
            if !NSApplication.shared.isActive { hud.show(DictationHUD.meetingSaved) }
        }
    }
}
