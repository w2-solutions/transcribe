#if os(macOS)
import CoreAudio
#endif
import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFluid

/// The iOS session each microphone profile asks for, pinned in plain values (the macOS run cannot make an
/// `AVAudioSession`). The standard plan is the meeting path's session: it must not change with always-on.
struct MicrophoneSessionPlanTests {
    typealias Name = MicrophoneSessionPlan.Name

    @Test func standardPlanIsTodaysSession() {
        let plan = MicrophoneSessionPlan.plan(profile: .standard, modeIndex: 0)
        #expect(plan.category == "playAndRecord")
        #expect(plan.mode == "measurement")
        #expect(plan.options == ["allowBluetoothHFP"])
        #expect(plan.ioBufferDuration == 0.02)
        #expect(plan.expectsMixable == false)
        // The two explicit resets: no preference against system alerts, and no preferred input.
        #expect(plan.prefersNoInterruptionsFromSystemAlerts == false)
        #expect(plan.preferBuiltInInput == false)
        // The mode index means nothing to the standard profile.
        #expect(MicrophoneSessionPlan.plan(profile: .standard, modeIndex: 1) == plan)
        #expect(MicrophoneSessionPlan.attempts(profile: .standard, sessionModeOverride: "default") == [plan])
    }

    @Test func alwaysOnPlansForBothModes() {
        #expect(MicrophoneSessionPlan.alwaysOnModes == ["measurement", "default"])
        for (i, mode) in ["measurement", "default"].enumerated() {
            let plan = MicrophoneSessionPlan.plan(profile: .alwaysOn, modeIndex: i)
            #expect(plan == MicrophoneSessionPlan(category: "playAndRecord", mode: mode,
                                                   options: ["mixWithOthers", "allowBluetoothA2DP", "defaultToSpeaker"],
                                                   prefersNoInterruptionsFromSystemAlerts: false,
                                                   preferBuiltInInput: true, ioBufferDuration: 0.1,
                                                   expectsMixable: true))
            // No HFP, so AirPods stay in A2DP and music can keep playing.
            #expect(!plan.options.contains(Name.allowBluetoothHFP))
            // No preference against system alerts: with the Banner call style, true would silence the ringtone and
            // alert sounds for as long as always-on listens. A ringing call interrupts the session instead.
            #expect(plan.prefersNoInterruptionsFromSystemAlerts == false)
        }
        #expect(CaptureDetail.SessionMode.measurement == MicrophoneSessionPlan.alwaysOnModes[0])
        #expect(CaptureDetail.SessionMode.default == MicrophoneSessionPlan.alwaysOnModes[1])
    }

    @Test func alwaysOnAttemptsTryMeasurementThenDefault() {
        let all = MicrophoneSessionPlan.attempts(profile: .alwaysOn, sessionModeOverride: nil)
        #expect(all.map(\.mode) == ["measurement", "default"])
        #expect(MicrophoneSessionPlan.attempts(profile: .alwaysOn, sessionModeOverride: "default").map(\.mode)
                == ["default"])
        #expect(MicrophoneSessionPlan.attempts(profile: .alwaysOn, sessionModeOverride: "measurement").map(\.mode)
                == ["measurement"])
        // An override naming no always-on mode is ignored.
        #expect(MicrophoneSessionPlan.attempts(profile: .alwaysOn, sessionModeOverride: "voiceChat").map(\.mode)
                == ["measurement", "default"])
    }

    /// The input check of an active always-on session: a built-in input is taken as it is; any other input gets one
    /// more request for the built-in microphone, on the active session, before the mode is refused (a headset or
    /// CarPlay attached at activation); a request that throws, or one that does not take, leaves it not built in.
    @Test func builtInInputIsAskedForOnceMoreOnTheActiveSession() {
        struct Refused: Error {}
        func check(reads: [Bool], reassertThrows: Bool = false) -> (MicrophoneSessionPlan.InputCheck, reads: Int, asks: Int) {
            var readCount = 0, asks = 0
            let result = MicrophoneSessionPlan.builtInInput(isBuiltIn: {
                defer { readCount += 1 }
                return reads[Swift.min(readCount, reads.count - 1)]
            }, reassert: {
                asks += 1
                if reassertThrows { throw Refused() }
            })
            return (result, readCount, asks)
        }
        // Built in at once: nothing is asked again.
        #expect(check(reads: [true]) == (.builtIn, 1, 0))
        // A headset took the input at activation; asking again on the active session moves it back.
        #expect(check(reads: [false, true]) == (.builtInAfterReassert, 2, 1))
        // Still not built in after asking once: refused (the read-back stays the test), and asked only once.
        #expect(check(reads: [false, false]) == (.notBuiltIn, 2, 1))
        // The request itself fails (no built-in port, or iOS refuses it): refused without reading again.
        #expect(check(reads: [false, true], reassertThrows: true) == (.notBuiltIn, 1, 1))

        // In the mode loop: an input moved back by the second request is accepted on the first mode.
        let plans = MicrophoneSessionPlan.attempts(profile: .alwaysOn, sessionModeOverride: nil)
        var reads = [false, true]
        let accepted = try? MicrophoneSessionPlan.firstAccepted(plans, attempt: { _ in
            let input = MicrophoneSessionPlan.builtInInput(isBuiltIn: { reads.removeFirst() }, reassert: {})
            return (true, input != .notBuiltIn)
        }, refused: { _, _ in Issue.record("no mode is refused") })
        #expect(accepted?.mode == "measurement")
    }

    @Test func acceptsMatrix() {
        let alwaysOn = MicrophoneSessionPlan.plan(profile: .alwaysOn, modeIndex: 0)
        let standard = MicrophoneSessionPlan.plan(profile: .standard)
        let cases: [(mix: Bool, builtIn: Bool, alwaysOn: AlwaysOnFailure?)] = [
            (true, true, nil),
            (false, true, .cannotMix),
            (true, false, .notBuiltIn),
            (false, false, .cannotMix),          // mixing is checked first: without it always-on is unavailable
        ]
        for c in cases {
            #expect(MicrophoneSessionPlan.accepts(readBackOptionsContainMix: c.mix, inputIsBuiltIn: c.builtIn,
                                                  plan: alwaysOn) == c.alwaysOn)
            // The standard plan accepts any session.
            #expect(MicrophoneSessionPlan.accepts(readBackOptionsContainMix: c.mix, inputIsBuiltIn: c.builtIn,
                                                  plan: standard) == nil)
        }
    }

    /// The always-on mode loop: a configuration refusal (-50, '!cat') on `.measurement` moves on to `.default`, as a
    /// read-back refusal does; a session-level refusal or a missing built-in microphone is thrown at once.
    @Test func theModeLoopTriesTheNextModeAfterAConfigurationRefusal() throws {
        let plans = MicrophoneSessionPlan.attempts(profile: .alwaysOn, sessionModeOverride: nil)
        func run(_ results: [String: Result<(mixes: Bool, builtIn: Bool), any Error>])
            -> (Result<String, any Error>, tried: [String], refused: [String]) {
            var tried: [String] = []
            var refused: [String] = []
            let result = Result {
                try MicrophoneSessionPlan.firstAccepted(plans, attempt: { plan in
                    tried.append(plan.mode)
                    return try results[plan.mode]!.get()
                }, refused: { plan, failure in refused.append("\(plan.mode):\(failure)") }).mode
            }
            return (result, tried, refused)
        }
        let ok: Result<(mixes: Bool, builtIn: Bool), any Error> = .success((true, true))
        func code(_ c: Int) -> Result<(mixes: Bool, builtIn: Bool), any Error> {
            .failure(MicrophoneSessionError(code: c, message: "x"))
        }

        // The first mode accepted: only it is tried.
        var r = run(["measurement": ok, "default": ok])
        #expect(try r.0.get() == "measurement")
        #expect(r.tried == ["measurement"] && r.refused.isEmpty)
        // A read-back without mixing, then the next mode.
        r = run(["measurement": .success((false, true)), "default": ok])
        #expect(try r.0.get() == "default")
        #expect(r.refused == ["measurement:cannotMix"])
        // -50 and '!cat' on the first mode: the next mode is tried and accepted.
        for c in [AudioSessionErrorTable.badParam, AudioSessionErrorTable.incompatibleCategory] {
            r = run(["measurement": code(c), "default": ok])
            #expect(try r.0.get() == "default")
            #expect(r.tried == ["measurement", "default"])
            #expect(r.refused == ["measurement:cannotMix"], "the refused mode's session is deactivated")
        }
        // Every mode refused by configuration: cannotMix.
        r = run(["measurement": code(AudioSessionErrorTable.badParam), "default": code(AudioSessionErrorTable.badParam)])
        #expect(throws: AlwaysOnFailure.cannotMix) { try r.0.get() }
        // Session-level refusals, and no built-in microphone, are thrown at once.
        for c in [AudioSessionErrorTable.cannotStartRecording, AudioSessionErrorTable.cannotInterruptOthers,
                  AudioSessionErrorTable.insufficientPriority, AudioSessionErrorTable.siriIsRecording] {
            r = run(["measurement": code(c), "default": ok])
            #expect(throws: MicrophoneSessionError(code: c, message: "x")) { try r.0.get() }
            #expect(r.tried == ["measurement"] && r.refused.isEmpty)
        }
        r = run(["measurement": .failure(AlwaysOnFailure.noBuiltInMic), "default": ok])
        #expect(throws: AlwaysOnFailure.noBuiltInMic) { try r.0.get() }
        #expect(r.tried == ["measurement"])
        #expect(AudioSessionErrorTable.isConfigurationRefusal(code: -50))
        #expect(AudioSessionErrorTable.isConfigurationRefusal(code: 0x21636174))
        #expect(!AudioSessionErrorTable.isConfigurationRefusal(code: AudioSessionErrorTable.cannotStartRecording))
    }

    @Test func microphoneProfilesDefaultToStandard() async {
        #expect(MicrophoneCapture().profile == .standard)
        #expect(MicrophoneCapture(profile: .alwaysOn, sessionModeOverride: "default").profile == .alwaysOn)
    }

    @Test func alwaysOnErrorsKeepTheirCode() {
        let session = NSError(domain: NSOSStatusErrorDomain, code: AudioSessionErrorTable.cannotStartRecording)
        #expect(MicrophoneCapture.alwaysOnError(session) as? MicrophoneSessionError
                == MicrophoneSessionError(code: AudioSessionErrorTable.cannotStartRecording,
                                          message: FluidErrorMapping.describe(session)))
        #expect(MicrophoneCapture.alwaysOnError(AlwaysOnFailure.noBuiltInMic) as? AlwaysOnFailure == .noBuiltInMic)
        #expect(MicrophoneCapture.alwaysOnError(EngineError.failed("x")) as? EngineError == .failed("x"))
    }

    #if os(macOS)
    @Test func builtInMicrophoneChoice() {
        typealias C = BuiltInMicrophone.Candidate
        let usb = C(id: 10, transportType: kAudioDeviceTransportTypeUSB, inputStreams: 1)
        let builtInOut = C(id: 11, transportType: kAudioDeviceTransportTypeBuiltIn, inputStreams: 0)
        let builtInMic = C(id: 12, transportType: kAudioDeviceTransportTypeBuiltIn, inputStreams: 1)
        let builtInMic2 = C(id: 13, transportType: kAudioDeviceTransportTypeBuiltIn, inputStreams: 2)
        // No built-in input (a Mac mini with a USB microphone): none.
        #expect(BuiltInMicrophone.choose([usb, builtInOut], defaultInput: 10) == nil)
        // The built-in device with input streams, whatever the default input is.
        #expect(BuiltInMicrophone.choose([usb, builtInOut, builtInMic], defaultInput: 10) == 12)
        // The default input when it qualifies.
        #expect(BuiltInMicrophone.choose([builtInMic, builtInMic2], defaultInput: 13) == 13)
        #expect(BuiltInMicrophone.choose([builtInMic, builtInMic2], defaultInput: nil) == 12)
    }
    #endif
}
