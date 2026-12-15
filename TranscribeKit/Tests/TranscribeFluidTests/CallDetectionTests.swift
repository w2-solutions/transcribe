#if os(macOS)
import Foundation
import Testing
@testable import TranscribeFluid

/// The call rule over scripted snapshots of the Mac's audio processes: the start and end dwells, gaps that are too
/// short, Transcribe itself, a process that quits, processes tracked one by one, and when the watcher must read again.
@Suite("Call detection (pure rule)")
struct CallDetectionTests {
    static let ownPID: pid_t = 100
    static let ownBundleID = "ai.w2solutions.transcribe.mac"

    func rule() -> CallRule { CallRule(ownPID: Self.ownPID, ownBundleIDs: [Self.ownBundleID]) }

    func process(_ pid: pid_t, _ bundleID: String?, input: Bool, output: Bool) -> AudioProcessState {
        AudioProcessState(pid: pid, bundleID: bundleID, runsInput: input, runsOutput: output)
    }

    func zoom(input: Bool = true, output: Bool = true) -> AudioProcessState {
        process(200, "us.zoom.xos", input: input, output: output)
    }

    /// Feeds each snapshot at its time and returns every event with the time it came.
    func run(_ rule: inout CallRule, _ steps: [(TimeInterval, [AudioProcessState])]) -> [(TimeInterval, CallEvent)] {
        steps.flatMap { time, processes in rule.observe(processes, at: time).map { (time, $0) } }
    }

    @Test func aCallStartsOnceInputAndOutputHaveRunTogetherForTheDwell() {
        var r = rule()
        #expect(r.observe([zoom()], at: 10).isEmpty)
        #expect(r.nextCheck == 10 + CallRule.startDwell, "the watcher reads again when the dwell is up")
        #expect(r.observe([zoom()], at: 12.9).isEmpty)
        #expect(r.observe([zoom()], at: 13) == [.started(bundleID: "us.zoom.xos", pid: 200)])
        #expect(r.observe([zoom()], at: 30).isEmpty, "started once, not on every snapshot")
        #expect(CallRule.startDwell == 3)
    }

    @Test func aCallEndsOnlyOnceItsInputHasStoppedForTheDwell() {
        var r = rule()
        let events = run(&r, [(0, [zoom()]), (3, [zoom()]),
                              (8, [zoom(input: true, output: false)]),    // the far side's sound stops: still a call
                              (10, [zoom(input: false, output: true)]),   // the microphone stops
                              (14.9, [zoom(input: false, output: true)])])
        #expect(events.map(\.1) == [.started(bundleID: "us.zoom.xos", pid: 200)])
        #expect(r.nextCheck == 10 + CallRule.endDwell)
        #expect(r.observe([zoom(input: false, output: true)], at: 15) == [.ended(bundleID: "us.zoom.xos", pid: 200)])
        #expect(r.nextCheck == nil, "nothing is pending once the call has ended")
        #expect(CallRule.endDwell == 5)
    }

    @Test func gapsShorterThanTheDwellsCountForNothing() {
        var r = rule()
        // Playing and recording together for 2.5 s (a voice memo app's playback, say) is not a call.
        let short = run(&r, [(0, [zoom()]), (2.5, [zoom(output: false)]), (4, [zoom(output: false)])])
        #expect(short.isEmpty)
        // Together again from 5 s: the dwell starts over, so the call starts at 8 s, not at 5.5 s.
        let call = run(&r, [(5, [zoom()]), (7.9, [zoom()]), (8, [zoom()])])
        #expect(call.map(\.0) == [8])
        // A muted microphone that comes back within the dwell (here after 4 s) does not end it.
        let mute = run(&r, [(20, [zoom(input: false)]), (24, [zoom()]), (30, [zoom()])])
        #expect(mute.isEmpty)
    }

    @Test func transcribeItselfNeverCounts() {
        var r = rule()
        let own = process(Self.ownPID, Self.ownBundleID, input: true, output: true)        // always-on and playback
        let otherCopy = process(300, Self.ownBundleID, input: true, output: true)          // a Debug copy beside it
        let byPID = process(Self.ownPID, nil, input: true, output: true)                   // no bundle id read
        let events = run(&r, [(0, [own, otherCopy, byPID]), (10, [own, otherCopy, byPID]), (60, [own, otherCopy, byPID])])
        #expect(events.isEmpty)
        #expect(r.nextCheck == nil)
    }

    @Test func theInstalledAppNeverCountsBesideACopyUnderAnotherBundleID() {
        // A Debug copy under its own bundle id runs beside the installed app, whose always-on listening and playback
        // record and play at once.
        var r = CallRule(ownPID: Self.ownPID, ownBundleIDs: ["ai.w2solutions.transcribe.mac.preview", Self.ownBundleID])
        let installed = process(300, Self.ownBundleID, input: true, output: true)
        let events = run(&r, [(0, [installed, zoom()]), (10, [installed, zoom()])])
        #expect(events.map(\.1) == [.started(bundleID: "us.zoom.xos", pid: 200)])
    }

    @Test func theInstalledAppNeverCountsATestCopyOfItself() {
        var r = rule()
        let copy = process(300, Self.ownBundleID + ".preview", input: true, output: true)
        let lookalike = process(400, Self.ownBundleID + "hine", input: true, output: true)
        let events = run(&r, [(0, [copy, lookalike]), (10, [copy, lookalike])])
        #expect(events.map(\.1) == [.started(bundleID: Self.ownBundleID + "hine", pid: 400)])
    }

    @Test func aProcessThatQuitsDuringACallEndsAfterTheDwellUnderItsBundleID() {
        var r = rule()
        let events = run(&r, [(0, [zoom()]), (3, [zoom()]), (10, []), (14, []), (15, [])])
        #expect(events.map(\.1) == [.started(bundleID: "us.zoom.xos", pid: 200), .ended(bundleID: "us.zoom.xos", pid: 200)])
        #expect(events.map(\.0) == [3, 15])
    }

    @Test func eachProcessIsTrackedOnItsOwn() {
        var r = rule()
        // A browser helper holding the speakers open and Siri's listener holding the microphone are two processes,
        // so together they are not a call.
        let browser = process(301, "com.google.Chrome.helper", input: false, output: true)
        let siri = process(302, "com.apple.CoreSpeech", input: true, output: false)
        let daemon = process(303, nil, input: true, output: true)
        let events = run(&r, [(0, [browser, siri]), (10, [browser, siri, zoom(), daemon]), (13, [browser, siri, zoom(), daemon]),
                              (20, [browser, siri, daemon]), (25, [browser, siri, daemon])])
        #expect(events.map(\.1) == [.started(bundleID: "us.zoom.xos", pid: 200), .started(bundleID: nil, pid: 303),
                                    .ended(bundleID: "us.zoom.xos", pid: 200)])
        #expect(events.map(\.0) == [13, 13, 25])
    }

    @Test func theWatcherReadsAgainForEveryPendingDwellAndDuringACall() {
        var r = rule()
        #expect(r.nextCheck == nil)
        _ = r.observe([], at: 0)
        #expect(r.nextCheck == nil, "nothing to wait for")
        _ = r.observe([zoom(output: false)], at: 1)
        #expect(r.nextCheck == nil, "input alone starts no dwell")
        _ = r.observe([zoom(), process(400, "com.example.app", input: true, output: false)], at: 2)
        #expect(r.nextCheck == 2 + CallRule.startDwell)
        _ = r.observe([zoom(), process(400, "com.example.app", input: true, output: true)], at: 4)
        #expect(r.nextCheck == 2 + CallRule.startDwell, "the earliest dwell")
        _ = r.observe([zoom(), process(400, "com.example.app", input: true, output: true)], at: 5)
        #expect(r.nextCheck == 4 + CallRule.startDwell)
        _ = r.observe([zoom(), process(400, "com.example.app", input: true, output: true)], at: 7)
        #expect(r.nextCheck == 7 + CallRule.inCallRecheck, "during a call it reads again in case no notice comes")
        _ = r.observe([zoom(input: false), process(400, "com.example.app", input: true, output: true)], at: 8)
        #expect(r.nextCheck == 8 + CallRule.endDwell)
        #expect(CallRule.inCallRecheck == 5)
    }
}
#endif
