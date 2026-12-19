import AppKit
import SwiftUI
import TranscribeCore
import TranscribeKit

/// The menu bar item's icon: the app icon's six bars as a template image (`MenuBarIcon`), with a record dot beside
/// them while a meeting records (`MenuBarIconRecording`), as the Dock badge shows, or a hollow ring while always-on
/// listens and no recording runs (`MenuBarIconListening`). The user hides the item in System Settings → Menu Bar.
struct MacMenuBarLabel: View {
    let env: AppEnvironment
    let dictation: DictationController

    var body: some View {
        let state = MenuBarState.resolve(recorder: env.recorder.state, dictationBusy: dictation.isBusy,
                                         launched: env.isLaunched,
                                         alwaysOn: env.settings.alwaysOn ? env.alwaysOn.menuInput : nil)
        Image(Self.imageName(state.icon))
            .accessibilityLabel(state.label)
            .accessibilityIdentifier(AX.Mac.menuBarItem)
    }

    static func imageName(_ icon: MenuBarState.Icon) -> String {
        switch icon {
        case .idle: "MenuBarIcon"
        case .recording: "MenuBarIconRecording"
        case .listening: "MenuBarIconListening"
        }
    }
}

/// The menu bar item's menu. While always-on is on, its items come first: a disabled status line ("Listening · last 48
/// min"), the Save items ("Save Last 5 Minutes", …, "Save All 7 Minutes"), Keep Going with a checkmark (choosing it
/// while on saves what it kept and turns it off) and Turn Off Always-On. A save, or anything else that leaves a toast,
/// chosen while another app is in front shows the HUD instead (`MenuBarCopy.hud`) and opens no window; with Transcribe
/// in front the main window's toast shows it. Keep Going and Turn Off are off where this copy may not change the
/// setting (another copy owns the buffer, or a build without always-on).
///
/// New Recording and Stop Recording do what the "Start or stop a recording" shortcut does (`MeetingShortcut`, through
/// `MacRecordingStarter` with this Mac's source): with another app in front no window opens and the HUD says what
/// happened (before the Mac audio explainer has been answered, the microphone only, and the HUD says so); with
/// Transcribe in front the Recording window shows, or the explainer first. Its items carry no accessibility identifiers: SwiftUI gives every item of this menu the identifier
/// `menuAction:` whatever the view sets (read through Accessibility on macOS 27), so a UI test finds them by title, as
/// for the app's other menus. The buffer is read again whenever the menu opens (`MacAlwaysOnWatcher`).
struct MacMenuBarMenu: View {
    let env: AppEnvironment
    let shortcuts: MacShortcuts
    let selection: MacSelection
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let alwaysOn = env.alwaysOn
        let state = MenuBarState.resolve(recorder: env.recorder.state, dictationBusy: shortcuts.dictation.isBusy,
                                         launched: env.isLaunched,
                                         alwaysOn: env.settings.alwaysOn ? alwaysOn.menuInput : nil)
        if let line = state.alwaysOnStatusLine {
            Button(line) {}
                .disabled(true)
            ForEach(state.saveItems, id: \.choice) { item in
                Button(item.title) { save(item.choice) }
                    .disabled(!state.saveEnabled || alwaysOn.isSaving)
            }
            if let keepGoing = state.keepGoingItem {
                Toggle(keepGoing.title, isOn: Binding(get: { keepGoing.checked },
                                                      set: { on in setKeepGoing(on) }))
                    .disabled(!keepGoing.enabled || !alwaysOn.mayChangeSetting || alwaysOn.isSaving)
            }
            if let turnOff = state.turnOffTitle {
                Button(turnOff) { turnOffAlwaysOn() }
                    .disabled(!alwaysOn.mayChangeSetting || alwaysOn.isSaving)
            }
            Divider()
        }
        Button(state.recordTitle) { shortcuts.toggleMeeting() }
            .disabled(!state.recordEnabled)
        Button(MenuBarCopy.openApp) {
            NSApplication.shared.activate()
            openWindow(id: "main")
        }
        // While always-on is off and can be turned on here: the consent sheet in the main window the first time,
        // otherwise straight on (redesign §3.8).
        if AlwaysOnMenuItem.isOffered(env) {
            Button(AlwaysOnMenuItem.title) {
                if !env.settings.alwaysOnConsentShown {
                    NSApplication.shared.activate()
                    openWindow(id: "main")
                }
                AlwaysOnMenuItem.choose(env: env, selection: selection)
            }
        }
        Divider()
        // A menu bar item's menu never activates the app, so Settings would open behind the app in front.
        Button(MenuBarCopy.settings) {
            NSApplication.shared.activate()
            openSettings()
        }
        Divider()
        Button(MenuBarCopy.quit) { NSApplication.shared.terminate(nil) }
    }

    // MARK: Always-on

    private func save(_ choice: SaveChoiceValue) {
        Task {
            let toast = await env.alwaysOn.save(choice)
            announce(toast)
        }
    }

    /// On: Keep going holds the buffer from its oldest sound. Off: what it kept is saved as a recording first.
    private func setKeepGoing(_ on: Bool) {
        Task {
            let toast = await env.alwaysOn.setKeepGoing(on)
            if let toast { announce(toast) }
        }
    }

    /// While the buffer holds sound that isn't saved and Keep going is off, asks first in an alert (issue #109: Keep
    /// Until It Expires, the default, Delete Now, Cancel), with Transcribe brought forward so the alert can be answered;
    /// otherwise off at once (Keep going's audio saved first; if that save fails, always-on still turns off, keeps that
    /// audio for another try and says so).
    private func turnOffAlwaysOn() {
        var keepBuffer = false
        if let held = env.alwaysOn.turnOffQuestionSeconds() {
            guard let choice = Self.askTurnOff(held: held, window: env.alwaysOn.window) else { return }
            keepBuffer = choice.keepsBuffer
        }
        Task {
            let toast = await env.alwaysOn.disable(keepBuffer: keepBuffer)
            if let toast { announce(toast) }
        }
    }

    /// The turn-off question as an `NSAlert` (the menu bar item has no window to hang a dialog on); nil for Cancel.
    private static func askTurnOff(held: TimeInterval, window: AlwaysOnWindow) -> AlwaysOnOffChoice? {
        NSApplication.shared.activate()
        let alert = NSAlert()
        alert.messageText = AlwaysOnCopy.offQuestionTitle(heldSeconds: held)
        alert.informativeText = AlwaysOnCopy.offQuestionMessage(window: window)
        let keep = alert.addButton(withTitle: AlwaysOnCopy.offKeep)
        keep.setAccessibilityIdentifier(AX.AlwaysOn.offKeep)
        let delete = alert.addButton(withTitle: AlwaysOnCopy.offDelete)
        delete.hasDestructiveAction = true
        delete.setAccessibilityIdentifier(AX.AlwaysOn.offDelete)
        let cancel = alert.addButton(withTitle: AlwaysOnCopy.offCancel)
        cancel.keyEquivalent = "\u{1b}"
        cancel.setAccessibilityIdentifier(AX.AlwaysOn.offCancel)
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .keep
        case .alertSecondButtonReturn: return .delete
        default: return nil
        }
    }

    /// With another app in front the main window's toast cannot be seen: the HUD says what happened, without bringing
    /// Transcribe forward. Checked when the outcome is known, as the meeting shortcut does.
    private func announce(_ toast: AlwaysOnToast) {
        guard !NSApplication.shared.isActive else { return }
        shortcuts.hud.show(MenuBarCopy.hud(for: toast))
    }
}
