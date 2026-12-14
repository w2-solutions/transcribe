import Foundation
import TranscribeCore

/// Where a Mac recording was started from (redesign §3.5.3). Every start path goes through one starter, which asks
/// `RecordStartPlan.decide` what to do.
public enum RecordStartOrigin: Sendable, CaseIterable {
    /// The toolbar record control and its menu.
    case recordControl
    /// ⌘N, File → New Recording and File → Record From.
    case menuCommand
    /// The `recording` launch route.
    case launchRoute
    /// The "Start or stop a recording" global shortcut (fn Z).
    case shortcut
    /// New Recording in the menu bar item.
    case menuBarItem
    /// Record in the prompt that shows when another app on this Mac starts a call (`CallPromptRules`).
    case callPrompt

    /// Origins that work from any app and never bring Transcribe forward by themselves.
    public var isBackground: Bool { self == .shortcut || self == .menuBarItem || self == .callPrompt }
}

/// What starting a recording does on the Mac (redesign §5.5). Pure.
public enum RecordStartPlan: Equatable, Sendable {
    /// Record these sources now.
    case start(CaptureSources)
    /// Show the Mac audio explainer first; it then records (or not).
    case explainFirst(CaptureSources)
    /// Record the microphone only, without changing the setting, and say so in the HUD: Mac audio has not been
    /// explained yet and Transcribe is not in front to explain it.
    case startMicrophoneFallback

    /// A source without Mac audio, or one already explained, starts. Otherwise the explainer shows first, except from
    /// a background origin (the shortcut, the menu bar item, the call prompt) with another app in front, which never
    /// brings Transcribe forward: those record the microphone instead.
    public static func decide(source: CaptureSources, explained: Bool, origin: RecordStartOrigin,
                              appIsActive: Bool) -> RecordStartPlan {
        if !source.includesSystemAudio || explained { return .start(source) }
        return origin.isBackground && !appIsActive ? .startMicrophoneFallback : .explainFirst(source)
    }

    /// What this plan records once it runs (the explainer's Continue for `explainFirst`).
    public var sources: CaptureSources {
        switch self {
        case .start(let sources), .explainFirst(let sources): sources
        case .startMicrophoneFallback: .microphone
        }
    }
}
