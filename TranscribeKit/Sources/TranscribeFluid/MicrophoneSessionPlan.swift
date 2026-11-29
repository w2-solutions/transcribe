#if os(iOS)
@preconcurrency import AVFoundation
#endif
import Foundation
import TranscribeCore

/// The iOS audio session a `MicrophoneCapture` profile asks for, as plain values so the macOS test run can pin it
/// (the `AVAudioSession` types exist on iOS only; `avCategory`, `avMode` and `avOptions` map them there).
///
/// - Standard (every recording and dictation): `.playAndRecord` / `.measurement` / `[.allowBluetoothHFP]`, a 20 ms IO
///   buffer, and the two always-on preferences reset explicitly (no preference against system alerts, no preferred
///   input), so an always-on session that ran before never leaks into a recording. This is the session recordings
///   had before always-on, plus those two resets.
/// - Always-on: `.playAndRecord` with `alwaysOnModes[modeIndex]`, `[.mixWithOthers, .allowBluetoothA2DP,
///   .defaultToSpeaker]` (no HFP, so AirPods stay in A2DP and music can keep playing), a 100 ms IO buffer, no
///   preference against system alerts (`prefersNoInterruptionsFromSystemAlerts` false: with the default Banner call
///   style, true silences the ringtone and alert sounds for as long as the session is active, all day; with false a
///   ringing call interrupts the session, and the interruption, resume and notification path handles it), and the
///   built-in microphone as the preferred input. The session is accepted only when it reads back as mixable with a
///   built-in input (`accepts`, after `builtInInput` has asked for the built-in microphone once more on the active
///   session when it was not the input); otherwise the next mode is tried. The alerts preference stays a plan field,
///   applied on every activation and reset by the teardown, so it is one constant to flip.
struct MicrophoneSessionPlan: Equatable, Sendable {
    var category: String
    var mode: String
    var options: Set<String>
    var prefersNoInterruptionsFromSystemAlerts: Bool
    /// Make the built-in microphone the preferred input (always-on); false resets the preference to none.
    var preferBuiltInInput: Bool
    var ioBufferDuration: Double
    /// The session must read back as mixable with other audio (`.mixWithOthers`).
    var expectsMixable: Bool

    /// Category, mode and option names, as `AVAudioSession` spells them in Swift.
    enum Name {
        static let playAndRecord = "playAndRecord"
        static let measurement = CaptureDetail.SessionMode.measurement
        static let `default` = CaptureDetail.SessionMode.default
        static let allowBluetoothHFP = "allowBluetoothHFP"
        static let allowBluetoothA2DP = "allowBluetoothA2DP"
        static let mixWithOthers = "mixWithOthers"
        static let defaultToSpeaker = "defaultToSpeaker"
    }

    /// The always-on session modes, in the order they are tried.
    static let alwaysOnModes = [Name.measurement, Name.default]

    static func plan(profile: MicrophoneCapture.Profile, modeIndex: Int = 0) -> MicrophoneSessionPlan {
        switch profile {
        case .standard:
            return MicrophoneSessionPlan(category: Name.playAndRecord, mode: Name.measurement,
                                         options: [Name.allowBluetoothHFP],
                                         prefersNoInterruptionsFromSystemAlerts: false, preferBuiltInInput: false,
                                         ioBufferDuration: 0.02, expectsMixable: false)
        case .alwaysOn:
            let mode = alwaysOnModes[Swift.min(Swift.max(0, modeIndex), alwaysOnModes.count - 1)]
            return MicrophoneSessionPlan(category: Name.playAndRecord, mode: mode,
                                         options: [Name.mixWithOthers, Name.allowBluetoothA2DP, Name.defaultToSpeaker],
                                         // false, so the iPhone keeps ringing (see the type's doc).
                                         prefersNoInterruptionsFromSystemAlerts: false, preferBuiltInInput: true,
                                         ioBufferDuration: 0.1, expectsMixable: true)
        }
    }

    /// The plans a start tries, in order: the standard one alone, or each always-on mode. An override naming one of
    /// `alwaysOnModes` restricts the always-on list to that mode; any other override is ignored.
    static func attempts(profile: MicrophoneCapture.Profile, sessionModeOverride: String?) -> [MicrophoneSessionPlan] {
        switch profile {
        case .standard:
            return [plan(profile: .standard)]
        case .alwaysOn:
            if let override = sessionModeOverride, let i = alwaysOnModes.firstIndex(of: override) {
                return [plan(profile: .alwaysOn, modeIndex: i)]
            }
            return alwaysOnModes.indices.map { plan(profile: .alwaysOn, modeIndex: $0) }
        }
    }

    /// Whether the session that became active is the one the plan needs: nil when accepted, `.cannotMix` when it
    /// should mix with other audio and does not, `.notBuiltIn` when it should use the built-in microphone and does not.
    static func accepts(readBackOptionsContainMix: Bool, inputIsBuiltIn: Bool,
                        plan: MicrophoneSessionPlan) -> AlwaysOnFailure? {
        if plan.expectsMixable, !readBackOptionsContainMix { return .cannotMix }
        if plan.preferBuiltInInput, !inputIsBuiltIn { return .notBuiltIn }
        return nil
    }

    /// What the input check of an active always-on session found (`builtInInput`).
    enum InputCheck: Equatable, Sendable {
        /// The input is the built-in microphone.
        case builtIn
        /// It was not, and asking for the built-in microphone again on the active session made it the input.
        case builtInAfterReassert
        /// It still is not (or the preference could not be set): the read-back refuses the mode, or the route is lost.
        case notBuiltIn
    }

    /// Reads whether the active session's input is the built-in microphone, and when it is not, sets the preference
    /// again once (`reassert`) and reads once more. iOS may route a session that activates with a headset or CarPlay
    /// attached to that input although the preference was set before activation; Apple asks for the preference on the
    /// active session. Used straight after activation (before a mode is refused) and after every route or
    /// available-inputs change. A `reassert` that throws counts as not built in: the read-back stays the test.
    static func builtInInput(isBuiltIn: () -> Bool, reassert: () throws -> Void) -> InputCheck {
        if isBuiltIn() { return .builtIn }
        do { try reassert() } catch { return .notBuiltIn }
        return isBuiltIn() ? .builtInAfterReassert : .notBuiltIn
    }

    /// Tries `plans` in order and returns the first one whose session `attempt` made active and that `accepts`.
    /// `attempt` configures and activates the session for a plan and reads it back (whether its options mix, and
    /// whether the input is built in); it throws `AlwaysOnFailure` or `MicrophoneSessionError`. A plan the session
    /// refuses, by its read-back or by a configuration refusal (`AudioSessionErrorTable.isConfigurationRefusal`:
    /// -50, '!cat', which count as `.cannotMix`), is handed to `refused` (which deactivates the session) and the next
    /// plan is tried. Any other error (a session-level refusal such as '!rec', '!int', '!pri' or 'siri', or
    /// `.noBuiltInMic`) is thrown at once, since another mode cannot help. With every plan refused, the last refusal
    /// is thrown.
    static func firstAccepted(_ plans: [MicrophoneSessionPlan],
                              attempt: (MicrophoneSessionPlan) throws -> (mixes: Bool, builtIn: Bool),
                              refused: (MicrophoneSessionPlan, AlwaysOnFailure) -> Void) throws -> MicrophoneSessionPlan {
        var refusal = AlwaysOnFailure.cannotMix
        for plan in plans {
            let failure: AlwaysOnFailure
            do {
                let readBack = try attempt(plan)
                guard let refusedBy = accepts(readBackOptionsContainMix: readBack.mixes, inputIsBuiltIn: readBack.builtIn,
                                              plan: plan) else { return plan }
                failure = refusedBy
            } catch let session as MicrophoneSessionError where AudioSessionErrorTable.isConfigurationRefusal(code: session.code) {
                failure = .cannotMix
            }
            refused(plan, failure)
            refusal = failure
        }
        throw refusal
    }

    #if os(iOS)
    /// Every plan records and plays (`.playAndRecord`), the only category a plan names.
    var avCategory: AVAudioSession.Category { .playAndRecord }

    var avMode: AVAudioSession.Mode {
        switch mode {
        case Name.measurement: .measurement
        default: .default
        }
    }

    var avOptions: AVAudioSession.CategoryOptions {
        var result: AVAudioSession.CategoryOptions = []
        if options.contains(Name.allowBluetoothHFP) { result.insert(.allowBluetoothHFP) }
        if options.contains(Name.allowBluetoothA2DP) { result.insert(.allowBluetoothA2DP) }
        if options.contains(Name.mixWithOthers) { result.insert(.mixWithOthers) }
        if options.contains(Name.defaultToSpeaker) { result.insert(.defaultToSpeaker) }
        return result
    }
    #endif
}
