import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Always-on's pure rules: the status (`AlwaysOnStatus.resolve`, 13 ordered rules), the plan (`AlwaysOnPlan.next`),
/// the retry backoff and the conditions gate's hysteresis.
@Suite struct AlwaysOnPolicyTests {
    /// Listening on the iPhone, in front: every rule below changes one fact of this.
    static let base = AlwaysOnFacts(platform: .iPhone, capture: .live)

    /// One way a rule matches: what it changes and the status it gives.
    struct Variant: Sendable, CustomTestStringConvertible {
        var name: String
        var apply: @Sendable (inout AlwaysOnFacts) -> Void
        var expected: AlwaysOnStatus
        var testDescription: String { name }
    }

    /// The 13 rules in order, each with every way it can match; the first variant of each is the one used in pairs.
    static let rules: [[Variant]] = [
        [Variant(name: "1 off", apply: { $0.enabled = false }, expected: .off)],
        [Variant(name: "2 debug", apply: { $0.inThisBuild = false }, expected: .unavailable(.debugBuild))],
        [Variant(name: "3 other copy", apply: { $0.otherCopyRunning = true }, expected: .unavailable(.otherCopy))],
        [Variant(name: "4 denied", apply: { $0.micPermission = .denied }, expected: .unavailable(.micDenied)),
         Variant(name: "4 denied failure", apply: { $0.lastFailure = .micDenied }, expected: .unavailable(.micDenied))],
        [Variant(name: "5 no built-in mic", apply: { $0.lastFailure = .noBuiltInMic }, expected: .unavailable(.noBuiltInMic)),
         Variant(name: "5 cannot mix", apply: { $0.lastFailure = .cannotMix }, expected: .unavailable(.cannotMix))],
        [Variant(name: "6 not launched", apply: { $0.launched = false }, expected: .starting)],
        [Variant(name: "7 meeting", apply: { $0.gateOwner = .meeting }, expected: .paused(.recording)),
         Variant(name: "7 dictation", apply: { $0.gateOwner = .dictation }, expected: .paused(.dictating))],
        [Variant(name: "8 asleep", apply: { $0.asleep = true }, expected: .paused(.asleep)),
         Variant(name: "8 user switched", apply: { $0.userSwitched = true }, expected: .paused(.userSwitched))],
        [Variant(name: "9 low power", apply: { $0.lowPower = true }, expected: .paused(.lowPower)),
         Variant(name: "9 hot", apply: { $0.hot = true }, expected: .paused(.hot)),
         Variant(name: "9 storage", apply: { $0.storageLow = true }, expected: .paused(.storage))],
        [Variant(name: "10 interrupted", apply: { $0.capture = .interrupted }, expected: .paused(.call)),
         Variant(name: "10 call failure", apply: { $0.lastFailure = .callInProgress }, expected: .paused(.call))],
        [Variant(name: "11 needs you (call)", apply: { $0.needsYou = .call }, expected: .needsYou(.call)),
         Variant(name: "11 needs you (stopped)", apply: { $0.needsYou = .stopped }, expected: .needsYou(.stopped)),
         Variant(name: "11 needs you (condition)", apply: { $0.needsYou = .condition }, expected: .needsYou(.condition)),
         Variant(name: "11 needs you (relaunched)", apply: { $0.needsYou = .relaunched }, expected: .needsYou(.relaunched))],
        [Variant(name: "12 silent", apply: { $0.micSilent = true }, expected: .paused(.micSilent)),
         Variant(name: "12 needs foreground", apply: { $0.lastFailure = .needsForeground }, expected: .paused(.retrying)),
         Variant(name: "12 not built-in", apply: { $0.lastFailure = .notBuiltIn }, expected: .paused(.retrying)),
         Variant(name: "12 low storage", apply: { $0.lastFailure = .lowStorage }, expected: .paused(.retrying)),
         Variant(name: "12 other", apply: { $0.lastFailure = .other }, expected: .paused(.retrying))],
        [Variant(name: "13 no capture", apply: { $0.capture = .none }, expected: .starting),
         Variant(name: "13 starting", apply: { $0.capture = .starting }, expected: .starting)],
    ]

    static func facts(_ variants: Variant...) -> AlwaysOnFacts {
        var f = base
        for v in variants { v.apply(&f) }
        return f
    }

    // MARK: Resolve

    @Test func theBaseIsListening() {
        #expect(AlwaysOnStatus.resolve(Self.base) == .listening)
        for platform in DevicePlatform.allCases {
            var f = Self.base
            f.platform = platform
            #expect(AlwaysOnStatus.resolve(f) == .listening)
        }
    }

    @Test(arguments: rules.flatMap { $0 })
    func everyRuleAlone(_ v: Variant) {
        #expect(AlwaysOnStatus.resolve(Self.facts(v)) == v.expected)
    }

    /// Each rule beats the one after it, and every later one: with two rules matching, the earlier wins.
    @Test func everyPairKeepsThePrecedence() {
        for i in Self.rules.indices {
            for j in Self.rules.indices where j > i {
                for a in Self.rules[i] {
                    for b in Self.rules[j] where !Self.conflict(a, b) {
                        #expect(AlwaysOnStatus.resolve(Self.facts(a, b)) == a.expected, "\(a.name) + \(b.name)")
                        #expect(AlwaysOnStatus.resolve(Self.facts(b, a)) == a.expected, "\(b.name) + \(a.name)")
                    }
                }
            }
        }
    }

    /// Adjacent rules, spelled out (each with its first variant).
    @Test func adjacentPairs() {
        for i in Self.rules.indices.dropLast() {
            let a = Self.rules[i][0], b = Self.rules[i + 1][0]
            guard !Self.conflict(a, b) else { continue }
            #expect(AlwaysOnStatus.resolve(Self.facts(a, b)) == a.expected, "\(a.name) before \(b.name)")
        }
    }

    /// Two variants that set the same fact cannot both hold.
    static func conflict(_ a: Variant, _ b: Variant) -> Bool {
        !changedFields(a).isDisjoint(with: changedFields(b))
    }

    /// The names of the facts a variant changes.
    static func changedFields(_ v: Variant) -> Set<String> {
        var f = base
        v.apply(&f)
        let before = Mirror(reflecting: base).children, after = Mirror(reflecting: f).children
        var names: Set<String> = []
        for (old, new) in zip(before, after) where String(describing: old.value) != String(describing: new.value) {
            names.insert(old.label ?? "?")
        }
        return names
    }

    /// Inside one rule, the cause named first wins when two hold at once (asleep before a user switch; Low Power Mode
    /// before heat before storage; a silent microphone before a failure).
    @Test func withinARuleTheFirstCauseWins() {
        let cases: [(String, (inout AlwaysOnFacts) -> Void, AlwaysOnStatus)] = [
            ("asleep + user switched", { $0.asleep = true; $0.userSwitched = true }, .paused(.asleep)),
            ("low power + hot", { $0.lowPower = true; $0.hot = true }, .paused(.lowPower)),
            ("low power + storage", { $0.lowPower = true; $0.storageLow = true }, .paused(.lowPower)),
            ("hot + storage", { $0.hot = true; $0.storageLow = true }, .paused(.hot)),
            ("all three", { $0.lowPower = true; $0.hot = true; $0.storageLow = true }, .paused(.lowPower)),
            ("silent + failure", { $0.micSilent = true; $0.lastFailure = .other }, .paused(.micSilent)),
            ("denied + no built-in mic", { $0.micPermission = .denied; $0.lastFailure = .noBuiltInMic },
             .unavailable(.micDenied)),
            ("interrupted + call failure", { $0.capture = .interrupted; $0.lastFailure = .callInProgress }, .paused(.call)),
        ]
        for (name, apply, expected) in cases {
            var f = Self.base
            apply(&f)
            #expect(AlwaysOnStatus.resolve(f) == expected, "\(name)")
        }
    }

    /// The iPhone in the background stops for a condition the same way as in front (voluntary), and that stop is final
    /// until the app is in front; a system cause stops involuntarily.
    @Test func theIPhoneStopsInTheBackgroundLikeInFront() {
        for platform in [DevicePlatform.iPhone, .iPad] {
            for (apply, voluntary) in [({ (f: inout AlwaysOnFacts) in f.lowPower = true }, true),
                                       ({ $0.hot = true }, true), ({ $0.storageLow = true }, true),
                                       ({ $0.gateOwner = .meeting }, true), ({ $0.needsYou = .stopped }, false),
                                       ({ $0.lastFailure = .other }, false)] {
                var f = AlwaysOnFacts(platform: platform, inFront: false, capture: .live)
                apply(&f)
                #expect(AlwaysOnPlan.next(f, trigger: .factChange) == .stop(voluntary: voluntary), "\(platform) \(f)")
                #expect(AlwaysOnPlan.backgroundStopIsFinal(f))
            }
        }
    }

    @Test func everyVariantChangesOneFact() {
        for v in Self.rules.flatMap({ $0 }) {
            #expect(Self.changedFields(v).count == 1, "\(v.name): \(Self.changedFields(v))")
        }
    }

    @Test func theMacListensWithTheSameRules() {
        var f = Self.base
        f.platform = .mac
        f.asleep = true
        #expect(AlwaysOnStatus.resolve(f) == .paused(.asleep))
        f.asleep = false
        f.micSilent = true
        #expect(AlwaysOnStatus.resolve(f) == .paused(.micSilent))
    }

    @Test func statusHelpers() {
        #expect(AlwaysOnStatus.unavailable(.cannotMix).isUnavailable)
        #expect(!AlwaysOnStatus.paused(.lowPower).isUnavailable)
        // Saving needs only that the buffer is this copy's.
        #expect(AlwaysOnStatus.unavailable(.cannotMix).allowsSaving)
        #expect(AlwaysOnStatus.unavailable(.micDenied).allowsSaving)
        #expect(AlwaysOnStatus.unavailable(.noBuiltInMic).allowsSaving)
        #expect(!AlwaysOnStatus.unavailable(.otherCopy).allowsSaving)
        #expect(!AlwaysOnStatus.unavailable(.debugBuild).allowsSaving)
        #expect(!AlwaysOnStatus.off.allowsSaving)
        #expect(AlwaysOnStatus.paused(.recording).allowsSaving && AlwaysOnStatus.listening.allowsSaving)
        for kind in AlwaysOnStatus.PauseKind.allCases {
            #expect(AlwaysOnStatus.paused(kind).isConditionPause == [.lowPower, .hot, .storage].contains(kind), "\(kind)")
        }
        #expect(!AlwaysOnStatus.listening.isConditionPause)
    }

    // MARK: Plan

    /// Wanted, with nothing capturing.
    static func ready(_ platform: DevicePlatform, inFront: Bool = true) -> AlwaysOnFacts {
        AlwaysOnFacts(platform: platform, inFront: platform == .mac ? true : inFront, capture: .none)
    }

    @Test func theMacStartsWheneverWanted() {
        for trigger in AlwaysOnTrigger.allCases {
            #expect(AlwaysOnPlan.next(Self.ready(.mac), trigger: trigger) == .start, "\(trigger)")
        }
    }

    @Test func theIPhoneStartsInFrontOnAnyTrigger() {
        for platform in [DevicePlatform.iPhone, .iPad] {
            for trigger in AlwaysOnTrigger.allCases {
                #expect(AlwaysOnPlan.next(Self.ready(platform), trigger: trigger) == .start, "\(platform) \(trigger)")
            }
        }
    }

    /// In the background the iPhone starts only after an interruption ends, the gate is freed or media services reset:
    /// never from a background launch, a timer, the heartbeat or a condition clearing.
    @Test func theIPhoneStartsInTheBackgroundOnlyForThreeTriggers() {
        let allowed: Set<AlwaysOnTrigger> = [.interruptionEnded, .gateFreed, .mediaServicesReset]
        for platform in [DevicePlatform.iPhone, .iPad] {
            for trigger in AlwaysOnTrigger.allCases {
                let action = AlwaysOnPlan.next(Self.ready(platform, inFront: false), trigger: trigger)
                #expect(action == (allowed.contains(trigger) ? .start : .none), "\(platform) \(trigger)")
                #expect(AlwaysOnPlan.mayStartInBackground(trigger) == allowed.contains(trigger))
            }
        }
    }

    /// A retry pause starts again on a retry trigger (the retry timer, the heartbeat, coming to the front) or at a
    /// moment the microphone may have come back (an interruption ended, the gate freed, media services reset); never
    /// on a plain fact change or a launch.
    @Test func aRetryPauseStartsOnlyOnARetryTrigger() {
        let retryTriggers: Set<AlwaysOnTrigger> = [.retryTimer, .heartbeat, .front, .interruptionEnded, .gateFreed,
                                                    .mediaServicesReset]
        for platform in [DevicePlatform.mac, .iPhone] {
            var failed = Self.ready(platform)
            failed.lastFailure = .other
            var silent = Self.ready(platform)
            silent.micSilent = true
            var refused = Self.ready(platform)
            refused.lastFailure = .callInProgress
            #expect(AlwaysOnStatus.resolve(failed) == .paused(.retrying))
            #expect(AlwaysOnStatus.resolve(silent) == .paused(.micSilent))
            #expect(AlwaysOnStatus.resolve(refused) == .paused(.call))
            for trigger in AlwaysOnTrigger.allCases {
                let retry = retryTriggers.contains(trigger)
                #expect(AlwaysOnPlan.next(failed, trigger: trigger) == (retry ? .start : .none), "\(platform) failed \(trigger)")
                #expect(AlwaysOnPlan.next(silent, trigger: trigger) == (retry ? .start : .none), "\(platform) silent \(trigger)")
                #expect(AlwaysOnPlan.next(refused, trigger: trigger) == (retry ? .start : .none), "\(platform) call \(trigger)")
            }
        }
    }

    /// The iPhone in the background: a failed start is retried only with the trigger that allowed the first attempt
    /// (design §5: one attempt plus one retry 1 s later), never by the retry timer or the heartbeat (a restart there
    /// would fail with `!rec`).
    @Test func aBackgroundRetryUsesTheFirstAttemptsTrigger() {
        for platform in [DevicePlatform.iPhone, .iPad] {
            for failure in [AlwaysOnFailureKind.other, .callInProgress, .notBuiltIn] {
                var f = Self.ready(platform, inFront: false)
                f.lastFailure = failure
                for trigger in AlwaysOnTrigger.allCases {
                    let expected: AlwaysOnAction = AlwaysOnPlan.mayStartInBackground(trigger) ? .start : .none
                    #expect(AlwaysOnPlan.next(f, trigger: trigger) == expected, "\(platform) \(failure) \(trigger)")
                }
            }
        }
    }

    @Test func anInterruptedCaptureResumes() {
        for inFront in [true, false] {
            var f = AlwaysOnFacts(platform: .iPhone, inFront: inFront, capture: .interrupted)
            #expect(AlwaysOnPlan.next(f, trigger: .interruptionEnded) == .resume, "front \(inFront)")
            #expect(AlwaysOnPlan.next(f, trigger: .factChange) == .none, "front \(inFront)")
            #expect(AlwaysOnPlan.next(f, trigger: .launch) == .none, "front \(inFront)")
            #expect(AlwaysOnPlan.next(f, trigger: .front) == (inFront ? .resume : .none), "front \(inFront)")
            #expect(AlwaysOnPlan.next(f, trigger: .retryTimer) == (inFront ? .resume : .none), "front \(inFront)")
            // A resume refused for a call is retried the same way.
            f.lastFailure = .callInProgress
            #expect(AlwaysOnPlan.next(f, trigger: .interruptionEnded) == .resume)
            #expect(AlwaysOnPlan.next(f, trigger: .retryTimer) == (inFront ? .resume : .none))
        }
    }

    @Test func anInterruptedCaptureThatIsNoLongerWantedStops() {
        var f = AlwaysOnFacts(platform: .iPhone, inFront: false, capture: .interrupted)
        f.gateOwner = .meeting
        #expect(AlwaysOnPlan.next(f, trigger: .interruptionEnded) == .stop(voluntary: true))
        f.gateOwner = nil
        f.enabled = false
        #expect(AlwaysOnPlan.next(f, trigger: .factChange) == .stop(voluntary: true))
    }

    @Test func notWantedWhileCapturingStops() {
        let cases: [(String, (inout AlwaysOnFacts) -> Void, Bool)] = [
            ("off", { $0.enabled = false }, true),
            ("debug", { $0.inThisBuild = false }, true),
            ("other copy", { $0.otherCopyRunning = true }, true),
            ("denied", { $0.micPermission = .denied }, true),
            ("meeting", { $0.gateOwner = .meeting }, true),
            ("dictation", { $0.gateOwner = .dictation }, true),
            ("low power", { $0.lowPower = true }, true),
            ("hot", { $0.hot = true }, true),
            ("storage", { $0.storageLow = true }, true),
            ("asleep", { $0.asleep = true }, false),
            ("user switched", { $0.userSwitched = true }, false),
            ("needs you", { $0.needsYou = .stopped }, false),
            ("silent", { $0.micSilent = true }, false),
            ("failed", { $0.lastFailure = .other }, false),
        ]
        for (name, apply, voluntary) in cases {
            for capture: AlwaysOnFacts.CaptureFact in [.live, .starting] {
                var f = AlwaysOnFacts(platform: .mac, capture: capture)
                apply(&f)
                let expected: AlwaysOnAction
                // A retry already in flight (silent or failed, starting) is left to finish.
                if capture == .starting && (name == "silent" || name == "failed") { expected = .none }
                else { expected = .stop(voluntary: voluntary) }
                #expect(AlwaysOnPlan.next(f, trigger: .factChange) == expected, "\(name) \(capture)")
            }
        }
    }

    @Test func nothingHappensWhenThereIsNothingToDo() {
        // Listening, or a start in flight, while wanted.
        for capture: AlwaysOnFacts.CaptureFact in [.live, .starting] {
            for trigger in AlwaysOnTrigger.allCases {
                #expect(AlwaysOnPlan.next(AlwaysOnFacts(platform: .iPhone, capture: capture), trigger: trigger) == .none)
            }
        }
        // Not wanted and not capturing.
        #expect(AlwaysOnPlan.next(AlwaysOnFacts(enabled: false, platform: .mac), trigger: .launch) == .none)
        #expect(AlwaysOnPlan.next(AlwaysOnFacts(platform: .mac, gateOwner: .meeting), trigger: .gateFreed) == .none)
        // Nothing starts before launch has finished.
        for trigger in AlwaysOnTrigger.allCases {
            #expect(AlwaysOnPlan.next(AlwaysOnFacts(platform: .mac, launched: false), trigger: trigger) == .none)
        }
        // Waiting for the user starts nothing until the controller clears it in front.
        #expect(AlwaysOnPlan.next(AlwaysOnFacts(platform: .iPhone, inFront: false, needsYou: .call),
                                  trigger: .interruptionEnded) == .none)
    }

    @Test func aBackgroundStopIsFinalOnTheIPhoneOnly() {
        #expect(AlwaysOnPlan.backgroundStopIsFinal(AlwaysOnFacts(platform: .iPhone, inFront: false)))
        #expect(AlwaysOnPlan.backgroundStopIsFinal(AlwaysOnFacts(platform: .iPad, inFront: false)))
        #expect(!AlwaysOnPlan.backgroundStopIsFinal(AlwaysOnFacts(platform: .iPhone, inFront: true)))
        #expect(!AlwaysOnPlan.backgroundStopIsFinal(AlwaysOnFacts(platform: .mac, inFront: false)))
        #expect(!AlwaysOnPlan.backgroundStopIsFinal(AlwaysOnFacts(platform: .mac, inFront: true)))
    }

    // MARK: Retry

    @Test func retryDelays() {
        #expect((0..<5).map(AlwaysOnRetry.delay) == [1, 2, 5, 10, 30])
        #expect(AlwaysOnRetry.delay(5) == 60)
        #expect(AlwaysOnRetry.delay(6) == 60)
        #expect(AlwaysOnRetry.delay(1_000) == 60)
        #expect(AlwaysOnRetry.delay(-1) == 1)
    }

    // MARK: Conditions gate

    @Test func heatSetsAtSeriousAndClearsAtFair() {
        var gate = AlwaysOnConditionsGate()
        #expect(gate.update(lowPower: false, thermal: .nominal, freeBytes: nil).hot == false)
        #expect(gate.update(lowPower: false, thermal: .fair, freeBytes: nil).hot == false)
        #expect(gate.update(lowPower: false, thermal: .serious, freeBytes: nil).hot == true)
        #expect(gate.update(lowPower: false, thermal: .critical, freeBytes: nil).hot == true)
        #expect(gate.update(lowPower: false, thermal: .serious, freeBytes: nil).hot == true)
        #expect(gate.update(lowPower: false, thermal: .fair, freeBytes: nil).hot == false)
        #expect(gate.update(lowPower: false, thermal: .critical, freeBytes: nil).hot == true)
        #expect(gate.update(lowPower: false, thermal: .nominal, freeBytes: nil).hot == false)
    }

    @Test func storageSetsUnderOneGBAndClearsAtOnePointTwo() {
        var gate = AlwaysOnConditionsGate()
        func low(_ bytes: Int64?) -> Bool { gate.update(lowPower: false, thermal: .nominal, freeBytes: bytes).storageLow }
        #expect(low(1_190_000_000) == false)   // between the thresholds, from clear: stays clear
        #expect(low(1_000_000_000) == false)   // exactly 1.0 GB is not under it
        #expect(low(999_000_000) == true)      // 0.999 GB: under
        #expect(low(1_000_000_000) == true)    // 1.0 GB: still under the clearing threshold
        #expect(low(1_190_000_000) == true)    // 1.19 GB: still under it
        #expect(low(nil) == true)              // unknown: keeps the last answer
        #expect(low(1_200_000_000) == false)   // 1.2 GB clears
        #expect(low(nil) == false)
        #expect(low(1_000_000_000) == false)
        #expect(low(0) == true)
        #expect(gate.storageLow)
    }

    @Test func lowPowerPassesStraightThrough() {
        var gate = AlwaysOnConditionsGate()
        let on = gate.update(lowPower: true, thermal: .nominal, freeBytes: 5_000_000_000)
        #expect(on.lowPower && !on.hot && !on.storageLow)
        #expect(gate.update(lowPower: false, thermal: .nominal, freeBytes: nil).lowPower == false)
        #expect(ThermalLevel.serious > .fair && ThermalLevel.nominal < .critical)
    }

    // MARK: The typed save ("Last N min")

    @Test func aTypedSaveGoesUpToWhatTheBufferHolds() {
        let twenty: [SaveChoiceValue] = [.last(5), .last(15), .all(20)]
        #expect(CustomSave.maxMinutes(twenty) == 20)
        #expect(CustomSave.resolve("7", choices: twenty) == .valid(.last(7)))
        #expect(CustomSave.resolve(" 19 ", choices: twenty) == .valid(.last(19)))
        #expect(CustomSave.resolve("1", choices: twenty) == .valid(.last(1)))
        // The whole reach is the All save: All's 20 is rounded up, so "the last 20 min" would start before the sound.
        #expect(CustomSave.resolve("20", choices: twenty) == .valid(.all(20)))
        #expect(CustomSave.resolve("21", choices: twenty) == .tooLong(max: 20))
        #expect(CustomSave.resolve("999", choices: twenty) == .tooLong(max: 20))
        #expect(CustomSave.resolve("12345", choices: twenty) == .tooLong(max: 20))
    }

    @Test func aFullHourTakesUpToSixtyMinutes() {
        let hour: [SaveChoiceValue] = [.last(5), .last(15), .last(60)]
        #expect(CustomSave.maxMinutes(hour) == 60)
        #expect(CustomSave.resolve("45", choices: hour) == .valid(.last(45)))
        #expect(CustomSave.resolve("60", choices: hour) == .valid(.last(60)))
        #expect(CustomSave.resolve("61", choices: hour) == .tooLong(max: 60))
    }

    @Test func aTypedSaveRefusesWhatIsNotAWholeNumberOfMinutes() {
        let seven: [SaveChoiceValue] = [.last(5), .all(7)]
        #expect(CustomSave.resolve("", choices: seven) == .empty)
        #expect(CustomSave.resolve("   ", choices: seven) == .empty)
        #expect(CustomSave.resolve("0", choices: seven) == .notANumber(max: 7))
        #expect(CustomSave.resolve("00", choices: seven) == .notANumber(max: 7))
        #expect(CustomSave.resolve("-3", choices: seven) == .notANumber(max: 7))
        #expect(CustomSave.resolve("2.5", choices: seven) == .notANumber(max: 7))
        #expect(CustomSave.resolve("five", choices: seven) == .notANumber(max: 7))
        #expect(CustomSave.resolve("abcdef", choices: seven) == .notANumber(max: 7))
        #expect(CustomSave.resolve("06", choices: seven) == .valid(.last(6)))
        // A number pad in another script.
        #expect(CustomSave.resolve("\u{0665}", choices: seven) == .valid(.last(5)))
        // With nothing to save there is no field, and nothing typed counts.
        #expect(CustomSave.resolve("5", choices: []) == .empty)
        #expect(CustomSave.maxMinutes([]) == nil)
    }

    @Test func theTypedSaveIsOfferedFromTwoMinutes() {
        #expect(!CustomSave.isOffered([]))
        #expect(!CustomSave.isOffered([.all(1)]))
        #expect(CustomSave.isOffered([.all(2)]))
        #expect(CustomSave.isOffered([.last(5), .last(15), .last(60)]))
        #expect(CustomSave.sanitised("1a2 b3") == "123")
        // Five digits since issue #109: a week holds 10,080 minutes.
        #expect(CustomSave.sanitised("12345") == "12345")
        #expect(CustomSave.sanitised("1234567") == "12345")
        #expect(CustomSave.sanitised("-4.5") == "45")
        #expect(CustomSave.sanitised("") == "")
    }
}
