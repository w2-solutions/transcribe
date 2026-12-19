import AppKit
import SwiftUI
import TranscribeCore
import TranscribeKit

/// The menu bar item's icon: the app icon's six bars as a template image (`MenuBarIcon`), with a record dot beside
/// them while a recording runs (`MenuBarIconRecording`), as the Dock badge shows, or a hollow ring while always-on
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

/// The menu bar item's menu, in board M-MenuBar's order (glass build of 2026-12-19, `mac-menus.md`): New Recording or
/// Stop Recording, Record From ▸ (the three verbs; a disabled line while recording), the two dictation key lines,
/// Copy Last Dictation…, Always-On (a submenu while it is on, "Always-On Listening…" while it is off and can be
/// turned on here), Ask to Record Calls with its tick, Open Transcribe, Settings… and Quit Transcribe.
///
/// New Recording and Stop Recording do what the "Start or stop a recording" shortcut does (`MeetingShortcut`, through
/// `MacRecordingStarter` with this Mac's source): with another app in front no window opens and the HUD says what
/// happened (before the Mac audio explainer has been answered, the microphone only, and the HUD says so); with
/// Transcribe in front the recording shows, or the explainer first. A Record From verb sets this Mac's source and
/// starts the same way. A menu cannot start a hold-to-talk dictation, and nothing outside `ShortcutCenter` may feed it
/// a hands-free press, so both dictation lines only show their keys and are disabled.
///
/// An always-on Save, or anything else that leaves a toast, chosen while another app is in front shows the HUD
/// instead (`MenuBarCopy.hud`) and opens no window. Its items carry no accessibility identifiers: SwiftUI gives every
/// item of this menu the identifier `menuAction:` whatever the view sets (read through Accessibility on macOS 27), so
/// a UI test finds them by title, as for the app's other menus. The buffer is read again whenever the menu opens
/// (`MacAlwaysOnWatcher`).
struct MacMenuBarMenu: View {
    let env: AppEnvironment
    let shortcuts: MacShortcuts
    let selection: MacSelection
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let state = MenuBarState.resolve(recorder: env.recorder.state, dictationBusy: shortcuts.dictation.isBusy,
                                         launched: env.isLaunched,
                                         alwaysOn: env.settings.alwaysOn ? env.alwaysOn.menuInput : nil)
        Button(state.recordTitle) { shortcuts.toggleMeeting() }
            .disabled(!state.recordEnabled)
        MacRecordFromMenu(env: env, starter: shortcuts.starter, origin: .menuBarItem, asSubmenu: true)
        Divider()
        MacDictationKeyLines(bindings: shortcuts.settings.bindings)
        // A menu bar item's menu never activates the app, so the panel would open behind the app in front.
        Button(ShortcutCopy.copyLastDictation) {
            NSApplication.shared.activate()
            openWindow(id: LastDictationPanel.windowID)
        }
        .disabled(shortcuts.dictation.lastText == nil)
        Divider()
        if state.alwaysOnStatusLine != nil {
            Menu(MenuBarCopy.alwaysOnMenu) {
                MacAlwaysOnMenuItems(env: env, shortcuts: shortcuts, state: state)
            }
        } else if AlwaysOnMenuItem.isOffered(env) {
            // While always-on is off and can be turned on here: the consent sheet in the main window the first time,
            // otherwise straight on (redesign §3.8).
            Button(AlwaysOnMenuItem.title) {
                if !env.settings.alwaysOnConsentShown {
                    NSApplication.shared.activate()
                    openWindow(id: "main")
                }
                AlwaysOnMenuItem.choose(env: env, selection: selection)
            }
        }
        MacAskToRecordCallsToggle(settings: env.settings)
        Divider()
        Button(MenuBarCopy.openApp) {
            NSApplication.shared.activate()
            openWindow(id: "main")
        }
        // A menu bar item's menu never activates the app, so Settings would open behind the app in front.
        Button(MenuBarCopy.settings) {
            NSApplication.shared.activate()
            openSettings()
        }
        Divider()
        Button(MenuBarCopy.quit) { NSApplication.shared.terminate(nil) }
    }
}

// MARK: Pieces the menu bar item and the app's Record menu share

/// The three Record verbs ("Record Mic and Mac Audio", "Record Microphone Only", "Record Mac Audio Only";
/// `RecordMenuModel`), the current source ticked. Choosing one makes it this Mac's source and starts a recording
/// (`MacRecordingStarter.record(from:origin:)`). Nothing where this Mac cannot record Mac audio. In the menu bar item
/// they sit in a "Record From" submenu, which is one plain disabled line while a recording runs or starts (`.disabled`
/// on a `Menu` greys only its items, G4); in the app's Record menu they are items of the menu itself, each disabled.
struct MacRecordFromMenu: View {
    let env: AppEnvironment
    let starter: MacRecordingStarter
    let origin: RecordStartOrigin
    let asSubmenu: Bool

    var body: some View {
        let model = RecordMenuModel.make(current: env.recordingSource, macAudioAvailable: env.macAudioAvailable,
                                         busy: env.recorder.isActive || starter.isStarting)
        if model.verbs.isEmpty {
            EmptyView()
        } else if !asSubmenu {
            verbs(model)
        } else if model.isEnabled {
            Menu(MenuBarCopy.recordFrom) { verbs(model) }
        } else {
            Button(MenuBarCopy.recordFrom) {}
                .disabled(true)
        }
    }

    /// Toggles, for the tick. The setter gets `false` for the ticked source, and any choice records (G4).
    private func verbs(_ model: RecordMenuModel) -> some View {
        ForEach(model.verbs) { verb in
            Toggle(verb.title, isOn: Binding(get: { verb.isCurrent },
                                             set: { _ in starter.record(from: verb.source, origin: origin) }))
                .disabled(!model.isEnabled)
        }
    }
}

/// "Dictate (hold fn X)" and "Dictate Hands-Free (fn ⇧ X)": the keys, as disabled lines (a menu cannot hold a key, and
/// only `ShortcutCenter` dispatches a hands-free press). A shortcut that is Off shows no key.
struct MacDictationKeyLines: View {
    let bindings: ShortcutBindings

    var body: some View {
        let hints = MenuBarState.keyHints(bindings: bindings)
        Button(Self.line(MenuBarCopy.dictate, key: hints.dictateHold.map { MenuBarCopy.holdHint($0) })) {}
            .disabled(true)
        Button(Self.line(MenuBarCopy.dictateHandsFree, key: hints.dictateToggle)) {}
            .disabled(true)
    }

    static func line(_ title: String, key: String?) -> String {
        guard let key else { return title }
        return "\(title) (\(key))"
    }
}

/// "Ask to Record Calls" with its tick: `AppSettings.askToRecordCalls`, the one switch for both call prompts.
struct MacAskToRecordCallsToggle: View {
    let settings: AppSettings

    var body: some View {
        Toggle(MenuBarCopy.askToRecordCalls, isOn: Binding(get: { settings.askToRecordCalls },
                                                           set: { settings.askToRecordCalls = $0 }))
    }
}

/// Always-on's items while its setting is on: a disabled status line ("Listening · last 48 min"), the Save items
/// ("Save Last 5 Minutes", …, "Save All 7 Minutes"), Keep Going with a checkmark (choosing it while on saves what it
/// kept and turns it off) and Turn Off Always-On. Keep Going and Turn Off are off where this copy may not change the
/// setting (another copy owns the buffer, or a build without always-on). Draws nothing while always-on is off.
struct MacAlwaysOnMenuItems: View {
    let env: AppEnvironment
    let shortcuts: MacShortcuts
    let state: MenuBarState

    var body: some View {
        let alwaysOn = env.alwaysOn
        if let line = state.alwaysOnStatusLine {
            Button(line) {}
                .disabled(true)
            ForEach(state.saveItems, id: \.choice) { item in
                Button(item.title) { save(item.choice) }
                    .disabled(!state.saveEnabled || alwaysOn.isSaving)
            }
            if let keepGoing = state.keepGoingItem {
                Divider()
                Toggle(keepGoing.title, isOn: Binding(get: { keepGoing.checked },
                                                      set: { on in setKeepGoing(on) }))
                    .disabled(!keepGoing.enabled || !alwaysOn.mayChangeSetting || alwaysOn.isSaving)
            }
            if let turnOff = state.turnOffTitle {
                Divider()
                Button(turnOff) { turnOffAlwaysOn() }
                    .disabled(!alwaysOn.mayChangeSetting || alwaysOn.isSaving)
            }
        }
    }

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
