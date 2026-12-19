// The Mac Settings window of the glass build (2026-12-19; boards S-Mac-*; `settings-glass.md`): ids for what is new.
// Every control that moved keeps the id it had (`AX.Shortcuts.*`, `AX.DictationWords.*`, `AX.RecordingSource.*`,
// `AX.CallPrompt.*`, `AX.Settings.*`, `AX+MacSettings2.swift`).
extension AX.MacSettings {
    /// "Search Settings" at the top of the sidebar.
    static let search = "settings.search"
    /// The line under the pane's title.
    static let paneSubtitle = "settings.pane.subtitle"

    // Overview
    /// "What Transcribe can do": the card of capability rows.
    static let capabilities = "settings.overview.capabilities"
    /// A capability's words (label the title, value the state); `raw` is `SettingsCapability.rawValue`.
    static func capability(_ raw: String) -> String { "settings.overview.capability.\(raw)" }
    /// A capability's button ("Record", "Change…", "Turn On Pasting…").
    static func capabilityAction(_ raw: String) -> String { "settings.overview.capability.\(raw).action" }

    // Recording
    /// Recording → "Shortcut": the card with the "Start or stop a recording" recorder.
    static let recordingShortcut = "settings.recording.shortcut"

    // Calls
    /// "Calls record from": value the source's title.
    static let callsSource = "settings.calls.source"
    /// "Change in Recording" (opens the Recording pane).
    static let callsChangeSource = "settings.calls.changeSource"
    /// "What you’ll see": the two example panels (pictures, not controls).
    static let callsExamples = "settings.calls.examples"

    // Always-on
    /// "It pauses by itself": the list.
    static let alwaysOnPauses = "settings.alwaysOn.pauses"
    /// What is never done with the buffer, under the list.
    static let alwaysOnNothing = "settings.alwaysOn.nothing"
    /// The amber note about recording people without their agreement.
    static let alwaysOnLaw = "settings.alwaysOn.law"

    // Dictation
    /// The "Try it" card, and its text field (dictation pastes where the cursor is).
    static let dictationTry = "settings.dictation.try"
    static let dictationTryField = "settings.dictation.try.field"
    /// Dictation → "Shortcuts": the card with the two dictation recorders.
    static let dictationShortcuts = "settings.dictation.shortcuts"
    /// Dictation → "Permissions": the heading and its card.
    static let dictationPermissions = "settings.dictation.permissions"

    // Summaries & Models
    /// The Summaries | Models control (value the segment's raw value), and each segment.
    static let summariesSegment = "settings.summaries.segment"
    static func summariesSegmentOption(_ raw: String) -> String { "settings.summaries.segment.\(raw)" }

    // General
    /// "In Transcribe · fixed": the list of the app's own menu keys; row `i`'s label is the command, its value the key.
    static let fixedShortcuts = "settings.general.fixedShortcuts"
    static func fixedShortcut(_ i: Int) -> String { "settings.general.fixedShortcut.\(i)" }
}
