import Foundation
import TranscribeCore

/// The Mac's menu bar item (Mac only): the logo's bars, with a record dot beside them while a recording runs, or a
/// hollow ring while always-on listens, and a short menu. Pure, so its rules are tested here; `MacMenuBar` in the Mac
/// app draws it.
public struct MenuBarState: Equatable, Sendable {
    public enum Icon: Equatable, Sendable { case idle, recording, listening }

    /// An always-on Save item: its title and the choice it saves.
    public struct SaveItem: Equatable, Sendable {
        public var title: String
        public var choice: SaveChoiceValue
        public init(title: String, choice: SaveChoiceValue) { self.title = title; self.choice = choice }
    }

    /// The Keep Going item, with its checkmark.
    public struct KeepGoingItem: Equatable, Sendable {
        public var title: String
        public var checked: Bool
        public var enabled: Bool
        public init(title: String = MenuBarCopy.keepGoing, checked: Bool, enabled: Bool) {
            self.title = title; self.checked = checked; self.enabled = enabled
        }
    }

    public var icon: Icon
    /// The icon's accessibility label.
    public var label: String
    /// "New Recording", or "Stop Recording" while a meeting records.
    public var recordTitle: String
    /// Whether the record item can be chosen.
    public var recordEnabled: Bool

    // Always-on (all nil or empty while it is off): a disabled status line, the Save items, Keep Going and Turn Off,
    // above New Recording.

    /// The disabled first line ("Listening · last 48 min").
    public var alwaysOnStatusLine: String? = nil
    /// One item per save choice ("Save Last 5 Minutes", …, "Save All 7 Minutes").
    public var saveItems: [SaveItem] = []
    /// Whether the Save items can be chosen: after launch, while the buffer is this copy's (`AlwaysOnStatus.allowsSaving`:
    /// not with another copy running, and not in a build without always-on; a microphone that stopped leaves what it
    /// buffered savable). Saving during a recording or a dictation is allowed: it reads what was buffered before.
    public var saveEnabled: Bool = false
    public var keepGoingItem: KeepGoingItem? = nil
    /// "Turn Off Always-On".
    public var turnOffTitle: String? = nil

    /// The icon shows a recording whenever the recorder is not idle, as the Dock badge does; with the recorder idle it
    /// shows listening while always-on listens. The record item does what the "Start or stop a recording" shortcut
    /// does, and is off where that shortcut would do nothing: before launch has finished, during a dictation, and while
    /// a recording is starting or stopping. `alwaysOn` is nil while the setting is off.
    public static func resolve(recorder: RecorderController.State, dictationBusy: Bool, launched: Bool,
                               alwaysOn: AlwaysOnMenuInput? = nil) -> MenuBarState {
        let active = recorder != .idle
        let settled: Bool
        switch recorder {
        case .idle, .recording, .paused: settled = true
        case .starting, .stopping: settled = false
        }
        let listening = !active && alwaysOn?.enabled == true && alwaysOn?.status == .listening
        var state = MenuBarState(icon: active ? .recording : listening ? .listening : .idle,
                                 label: active ? MenuBarCopy.labelRecording
                                     : listening ? MenuBarCopy.labelListening : MenuBarCopy.label,
                                 recordTitle: active ? MenuBarCopy.stopRecording : MenuBarCopy.newRecording,
                                 recordEnabled: launched && !dictationBusy && settled)
        guard let alwaysOn, alwaysOn.enabled, alwaysOn.status != .off else { return state }
        state.alwaysOnStatusLine = AlwaysOnCopy.status(alwaysOn.status, keepGoing: alwaysOn.keepGoingOn,
                                                       keptSeconds: alwaysOn.keptSeconds,
                                                       bufferedSeconds: alwaysOn.bufferedSeconds, platform: .mac)
        state.saveItems = alwaysOn.choices.map { SaveItem(title: MenuBarCopy.saveTitle($0), choice: $0) }
        state.saveEnabled = launched && !alwaysOn.choices.isEmpty && alwaysOn.status.allowsSaving
        // Keep going can always be turned off (that saves what it kept), but only turned on where always-on can run.
        state.keepGoingItem = KeepGoingItem(checked: alwaysOn.keepGoingOn,
                                            enabled: launched && (alwaysOn.keepGoingOn || !alwaysOn.status.isUnavailable))
        state.turnOffTitle = MenuBarCopy.turnOffAlwaysOn
        return state
    }
}

public extension MenuBarState {
    /// The keys the menu shows beside New Recording, Dictate and Dictate Hands-Free, as display strings ("fn Z",
    /// "fn X", "fn ⇧ X"; `KeyCombo.display`); nil for a shortcut that is Off.
    static func keyHints(bindings: ShortcutBindings) -> (record: String?, dictateHold: String?, dictateToggle: String?) {
        (record: bindings.toggleRecording?.display, dictateHold: bindings.dictateHold?.display,
         dictateToggle: bindings.dictateToggle?.display)
    }
}

/// Every string of the menu bar item.
public enum MenuBarCopy {
    public static let label = "Transcribe"
    public static let labelRecording = "Transcribe, recording"
    public static let labelListening = "Transcribe, listening"
    public static let newRecording = "New Recording"
    public static let stopRecording = "Stop Recording"
    public static let openApp = "Open Transcribe"
    public static let settings = "Settings…"
    public static let quit = "Quit Transcribe"

    // The glass build of 2026-12-19 (board M-MenuBar): the menu's new lines.
    /// A line showing the hold-to-talk key (a menu cannot start a hold; the line is disabled).
    public static let dictate = "Dictate"
    public static let dictateHandsFree = "Dictate Hands-Free"
    /// The submenu holding always-on's status, Save items, Keep Going and Turn Off.
    public static let alwaysOnMenu = "Always-On"
    /// The ticked item for `AppSettings.askToRecordCalls`.
    public static let askToRecordCalls = "Ask to Record Calls"
    /// The source submenu.
    public static let recordFrom = RecordingSourceCopy.recordFromTitle
    /// Beside Dictate: "hold fn X".
    public static func holdHint(_ key: String) -> String { "hold \(key)" }

    /// The HUD after New Recording in the menu with another app in front: "Recording started" and the source
    /// ("Microphone and Mac audio."). Unlike the shortcut's (`DictationHUD.meetingStarted`) it names no key, since none
    /// was pressed.
    public static func recordingStarted(source: CaptureSources) -> HUDMessage {
        HUDMessage(symbol: "record.circle.fill", title: "Recording started",
                   detail: RecordingSourceCopy.title(source) + ".", tone: .record, seconds: 2.5)
    }

    // MARK: Always-on

    public static let keepGoing = "Keep Going"
    public static let turnOffAlwaysOn = "Turn Off Always-On"

    /// "Save Last 5 Minutes", "Save Last 15 Minutes", "Save Last Hour", "Save All 7 Minutes"; with the Mac's longer
    /// window, "Save All 14 h".
    public static func saveTitle(_ choice: SaveChoiceValue) -> String {
        if choice.all, choice.minutes > 60 { return "Save All \(AlwaysOnCopy.longSpan(Double(choice.minutes) * 60))" }
        if choice.all { return "Save All \(minutes(choice.minutes, capital: true))" }
        return choice.minutes == 60 ? "Save Last Hour" : "Save Last \(minutes(choice.minutes, capital: true))"
    }

    /// The HUD after a Save item with another app in front: "Saved the last 15 minutes", "Saved the last hour".
    public static func saved(minutes n: Int) -> HUDMessage {
        HUDMessage(symbol: "ear", title: n == 60 ? "Saved the last hour" : "Saved the last \(minutes(n, capital: false))",
                   tone: .neutral, seconds: 2.5)
    }

    /// The HUD after Save All: "Saved all 7 minutes", "Saved all 14 h".
    public static func savedAll(minutes n: Int) -> HUDMessage {
        let what = n > 60 ? AlwaysOnCopy.longSpan(Double(n) * 60) : minutes(n, capital: false)
        return HUDMessage(symbol: "ear", title: "Saved all \(what)", tone: .neutral, seconds: 2.5)
    }

    /// The HUD after an always-on item of the menu (a Save item, Keep Going turned off, Turn Off Always-On) chosen
    /// with another app in front, where the main window's toast cannot be seen: a save names what it saved ("Saved the
    /// last 15 minutes", "Saved all 7 minutes"), unless always-on missed part of it, when it says so as the toast does
    /// ("Saved 11 min. Always-on wasn't listening for 4 min of it."); every other outcome shows the toast's own text
    /// ("Saved 1 h 14 min", "Nothing to save yet", "Not enough space to save…"), a failure in the problem tone.
    public static func hud(for toast: AlwaysOnToast) -> HUDMessage {
        if case .saved(let choice) = toast.kind, toast.recordingID != nil,
           toast.missedSeconds < AlwaysOnCopy.missedSecondsShown {
            return choice.all ? savedAll(minutes: choice.minutes) : saved(minutes: choice.minutes)
        }
        let problem = toast.recordingID == nil && toast.kind != .nothingToSave
        return HUDMessage(symbol: problem ? "exclamationmark.triangle.fill" : "ear",
                          title: toast.copy(platform: .mac).text, tone: problem ? .problem : .neutral,
                          seconds: problem ? 4 : 2.5)
    }

    private static func minutes(_ n: Int, capital: Bool) -> String {
        let unit = n == 1 ? "minute" : "minutes"
        return "\(n) \(capital ? unit.capitalized : unit)"
    }
}
