import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// When the Mac asks whether to record a call (`CallPromptRules`): until it is answered or ends, never while recording
/// or dictating, not again for the same call after a short break, and never for a process with no app to name.
@Suite("Call prompt rules")
struct CallPromptRulesTests {
    static let teams = "com.microsoft.teams2"
    static let zoom = "us.zoom.xos"
    static let free = CallPromptConditions(enabled: true, launched: true, recording: false, dictating: false)

    static func rules() -> CallPromptRules {
        var rules = CallPromptRules()
        rules.update(free)
        return rules
    }

    func prompt(_ pid: Int32, _ bundleID: String) -> CallPromptRules.Prompt {
        CallPromptRules.Prompt(pid: pid, bundleID: bundleID)
    }

    @Test func aCallIsAskedAboutUntilItIsAnswered() throws {
        var rules = Self.rules()
        #expect(rules.prompt == nil, "no call, no prompt")
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 10)
        let asked = try #require(rules.prompt)
        #expect(asked == prompt(200, Self.teams))
        #expect(rules.prompt == asked, "asking changes nothing by itself")
        rules.answer(asked)
        #expect(rules.prompt == nil)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 30)
        #expect(rules.prompt == nil, "a second start report of the call going on is the same call")
    }

    @Test func thePromptGoesWhenTheCallEnds() {
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 10)
        #expect(rules.prompt != nil)
        rules.callEnded(pid: 200, at: 40)
        #expect(rules.prompt == nil)
    }

    @Test func aDismissedCallStaysDismissedThroughAShortBreak() throws {
        // A mute that stops the call app's microphone for 5 s or more ends the call, and unmuting starts it again.
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        rules.answer(try #require(rules.prompt))
        rules.callEnded(pid: 200, at: 60)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 60 + CallPromptRules.sameCallGap)
        #expect(rules.prompt == nil, "the same call, so it is not asked about again")
        rules.callEnded(pid: 200, at: 300)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 300 + CallPromptRules.sameCallGap + 1)
        #expect(rules.prompt == prompt(200, Self.teams), "a call after a longer gap is a new call")
        #expect(CallPromptRules.sameCallGap == 30)
    }

    @Test func theNextMeetingInTheSameAppIsAskedAbout() throws {
        // Teams keeps one process for every meeting: leaving one and joining the next a minute later is a new call.
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        rules.answer(try #require(rules.prompt))
        rules.callEnded(pid: 200, at: 1_800)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 1_860)
        #expect(rules.prompt == prompt(200, Self.teams))
    }

    @Test func eachNewCallHasItsOwnNumberSoTheNameFieldStartsEmpty() {
        // The same process gives an equal `Prompt` for its next call: the number is what tells the two apart.
        var rules = Self.rules()
        #expect(rules.promptCall == nil)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        let first = rules.promptCall
        #expect(first != nil)
        rules.callEnded(pid: 200, at: 10)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 500)
        #expect(rules.promptCall != nil && rules.promptCall != first)
    }

    @Test func choosingRecordAnswersEveryCallGoingOn() throws {
        // Before the recorder says it is starting, or if the start stops at the explainer, no other call's prompt
        // may come up in the chosen one's place.
        var rules = Self.rules()
        rules.callStarted(pid: 300, bundleID: Self.zoom, at: 0)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 5)
        rules.recordChosen(try #require(rules.prompt))
        #expect(rules.prompt == nil)
    }

    @Test func anAnswerJustAfterTheCallEndedStillHolds() throws {
        // Not Now clicked in the moment the call ended: a call that comes back is still answered.
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        let asked = try #require(rules.prompt)
        rules.callEnded(pid: 200, at: 20)
        rules.answer(asked)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 30)
        #expect(rules.prompt == nil)
    }

    @Test func anUnansweredCallThatStopsBrieflyIsAskedAboutAgain() {
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        rules.callEnded(pid: 200, at: 8)
        #expect(rules.prompt == nil)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 11)
        #expect(rules.prompt == prompt(200, Self.teams))
    }

    @Test func anotherAppOnTheSamePidIsANewCall() throws {
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        rules.answer(try #require(rules.prompt))
        rules.callEnded(pid: 200, at: 10)
        rules.callStarted(pid: 200, bundleID: Self.zoom, at: 20)
        #expect(rules.prompt == prompt(200, Self.zoom))
    }

    @Test func noPromptWhileDictatingAndItComesBackAfter() {
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        var dictating = Self.free
        dictating.dictating = true
        rules.update(dictating)
        #expect(rules.prompt == nil)
        rules.update(Self.free)
        #expect(rules.prompt == prompt(200, Self.teams), "a dictation answers nothing")
    }

    @Test func aRecordingAnswersEveryCallGoingOn() {
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        var recording = Self.free
        recording.recording = true
        rules.update(recording)
        #expect(rules.prompt == nil)
        rules.callStarted(pid: 300, bundleID: Self.zoom, at: 5)
        #expect(rules.prompt == nil)
        rules.update(Self.free)
        #expect(rules.prompt == nil, "a call recorded, or begun while recording, is not asked about after")
        rules.callStarted(pid: 400, bundleID: "com.apple.FaceTime", at: 50)
        #expect(rules.prompt == prompt(400, "com.apple.FaceTime"), "a call after the recording is asked about")
    }

    @Test func nothingIsAskedWithTheSettingOffOrBeforeLaunch() {
        var rules = CallPromptRules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        #expect(rules.prompt == nil, "nothing is asked before the first conditions arrive")
        var off = Self.free
        off.enabled = false
        rules.update(off)
        #expect(rules.prompt == nil)
        var starting = Self.free
        starting.launched = false
        rules.update(starting)
        #expect(rules.prompt == nil)
        rules.update(Self.free)
        #expect(rules.prompt == prompt(200, Self.teams), "turning it on during a call asks about that call")
    }

    @Test func aCallWithNoBundleIDIsNeverAskedAbout() {
        // System daemons that record and play, and tools with no bundle of their own, have no app to name.
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: nil, at: 0)
        #expect(rules.prompt == nil)
    }

    // MARK: Stop recording when a recorded call ends (decided 2026-12-15 by Liam)

    static var recording: CallPromptConditions {
        var conditions = free
        conditions.recording = true
        return conditions
    }

    @Test func aRecordedCallThatEndsAsksWhetherToStopAfterTheGap() throws {
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        rules.recordChosen(try #require(rules.prompt))
        rules.update(Self.recording)
        #expect(rules.stopPrompt(at: 100) == nil, "no question while the call goes on")
        rules.callEnded(pid: 200, at: 600)
        #expect(rules.stopPromptDue == 600 + CallPromptRules.sameCallGap)
        #expect(rules.stopPrompt(at: 600 + CallPromptRules.sameCallGap - 1) == nil, "not before the gap: it may be a mute")
        let stop = try #require(rules.stopPrompt(at: 600 + CallPromptRules.sameCallGap))
        #expect(stop.bundleID == Self.teams)
        #expect(rules.prompt == nil, "never a start prompt while recording")
    }

    @Test func aMuteThatComesBackAsksNothing() {
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        rules.update(Self.recording)
        rules.callEnded(pid: 200, at: 100)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 110)
        #expect(rules.stopPromptDue == nil)
        #expect(rules.stopPrompt(at: 500) == nil)
        rules.callEnded(pid: 200, at: 900)
        #expect(rules.stopPrompt(at: 900 + CallPromptRules.sameCallGap) != nil, "the call that came back is still covered")
    }

    @Test func aCallBegunDuringTheRecordingAsksWhenItEnds() {
        var rules = Self.rules()
        rules.update(Self.recording)
        rules.callStarted(pid: 300, bundleID: Self.zoom, at: 10)
        rules.callEnded(pid: 300, at: 70)
        #expect(rules.stopPrompt(at: 70 + CallPromptRules.sameCallGap)?.bundleID == Self.zoom)
    }

    @Test func noQuestionWhileAnotherCoveredCallGoesOn() {
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        rules.callStarted(pid: 300, bundleID: Self.zoom, at: 0)
        rules.update(Self.recording)
        rules.callEnded(pid: 200, at: 60)
        #expect(rules.stopPrompt(at: 200) == nil, "Zoom's call is still being recorded")
        rules.callEnded(pid: 300, at: 300)
        #expect(rules.stopPrompt(at: 300 + CallPromptRules.sameCallGap)?.bundleID == Self.zoom)
    }

    @Test func keepRecordingAnswersThatEndOnly() throws {
        var rules = Self.rules()
        rules.update(Self.recording)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        rules.callEnded(pid: 200, at: 60)
        rules.answerStop(try #require(rules.stopPrompt(at: 100)))
        #expect(rules.stopPrompt(at: 200) == nil)
        rules.callStarted(pid: 300, bundleID: Self.zoom, at: 300)
        rules.callEnded(pid: 300, at: 400)
        #expect(rules.stopPrompt(at: 400 + CallPromptRules.sameCallGap)?.bundleID == Self.zoom, "a later call asks again")
    }

    @Test func noStopQuestionAfterTheRecordingOrWithTheSettingOff() {
        var rules = Self.rules()
        rules.update(Self.recording)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        rules.callEnded(pid: 200, at: 60)
        var off = Self.recording
        off.enabled = false
        rules.update(off)
        #expect(rules.stopPrompt(at: 200) == nil)
        rules.update(Self.recording)
        #expect(rules.stopPrompt(at: 200) != nil)
        rules.update(Self.free)
        rules.update(Self.recording)
        #expect(rules.stopPrompt(at: 300) == nil, "a recording that stopped takes its question with it")
        #expect(rules.stopPromptDue == nil)
    }

    @Test func aCallThatEndedBeforeTheRecordingAsksNothing() {
        var rules = Self.rules()
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 0)
        rules.callEnded(pid: 200, at: 30)
        rules.update(Self.recording)
        #expect(rules.stopPrompt(at: 500) == nil)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 40)
        rules.update(Self.free)
        rules.callEnded(pid: 200, at: 100)
        #expect(rules.stopPromptDue == nil, "a call that ends after the recording stopped asks nothing")
    }

    @Test func theNewestCallIsAskedAboutFirst() throws {
        var rules = Self.rules()
        rules.callStarted(pid: 300, bundleID: Self.zoom, at: 0)
        rules.callStarted(pid: 200, bundleID: Self.teams, at: 5)
        let first = try #require(rules.prompt)
        #expect(first == prompt(200, Self.teams))
        rules.answer(first)
        #expect(rules.prompt == prompt(300, Self.zoom))
    }
}

/// What the prompt and its setting say (`CallPromptCopy`), verbatim.
@Suite("Call prompt wording")
struct CallPromptCopyTests {
    @Test func theTitleNamesTheApp() {
        #expect(CallPromptCopy.title(appName: "Microsoft Teams") == "Microsoft Teams is in a call")
        #expect(CallPromptCopy.title(appName: nil) == "A call started")
        #expect(CallPromptCopy.title(appName: " ") == "A call started")
        #expect(CallPromptCopy.endedTitle(appName: "Microsoft Teams") == "The Microsoft Teams call ended")
        #expect(CallPromptCopy.endedTitle(appName: nil) == "The call ended")
    }

    @Test func theLineSaysWhatTheRecordingWillHold() {
        let both = "Records your microphone and Mac audio. Let everyone know you're recording."
        let microphone = "Records your microphone. Let everyone know you're recording."
        #expect(CallPromptCopy.body(.start(.both)) == both)
        #expect(CallPromptCopy.body(.explainFirst(.both)) == both)
        #expect(CallPromptCopy.body(.start(.microphone)) == microphone)
        #expect(CallPromptCopy.body(.startMicrophoneFallback) == microphone, "before Mac audio's one-time OK")
        #expect(CallPromptCopy.body(.start(.macAudio)) == "Records Mac audio. Let everyone know you're recording.")
    }

    @Test func everyOtherString() {
        #expect(CallPromptCopy.namePlaceholder == "Recording name (optional)")
        #expect(CallPromptCopy.notNow == "Not Now")
        #expect(CallPromptCopy.record == "Record")
        #expect(CallPromptCopy.settingsHeader == "Calls")
        #expect(CallPromptCopy.settingTitle == "Ask to record calls")
        #expect(CallPromptCopy.keepRecording == "Keep Recording")
        #expect(CallPromptCopy.stopRecording == "Stop Recording")
        #expect(CallPromptCopy.endedBody == "Transcribe is still recording.")
        #expect(CallPromptCopy.settingsFootnote == "When another app on this Mac starts a call, Transcribe asks at the top "
                + "right of the screen whether to record it, and when a call it is recording ends, whether to stop. "
                + "Nothing is recorded unless you choose Record. It notices a call only from which apps are using the "
                + "microphone and speakers, without listening to the call or reading your screen or calendar.")
    }
}

/// Which app a call's process stands for (`CallApp.appBundleID`): a browser or Electron helper is named after its app.
@Suite("Call app")
struct CallAppTests {
    @Test(arguments: [
        ("com.google.Chrome.helper", "com.google.Chrome"),
        ("com.google.Chrome.helper.renderer", "com.google.Chrome"),
        ("com.microsoft.edgemac.helper", "com.microsoft.edgemac"),
        ("com.tinyspeck.slackmacgap.helper", "com.tinyspeck.slackmacgap"),
        ("com.Google.Chrome.Helper", "com.Google.Chrome"),
        ("com.microsoft.teams2", "com.microsoft.teams2"),
        // What a real Teams call reports.
        ("com.microsoft.teams2.modulehost", "com.microsoft.teams2"),
        ("us.zoom.xos", "us.zoom.xos"),
        ("com.example.helperapp", "com.example.helperapp"),
        ("helper", "helper"),
    ])
    func aHelperIsNamedAfterItsApp(_ bundleID: String, _ app: String) {
        #expect(CallApp.appBundleID(bundleID) == app)
    }
}
