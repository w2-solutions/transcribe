import Testing
@testable import TranscribeKit

/// When the Mac app keeps the Mac awake (`CaptureActivity`).
@Suite struct KeepAwakeTests {
    @Test(arguments: [false, true])
    func nothingLetsTheMacSleep(alwaysOnHolds: Bool) {
        #expect(KeepAwake.reason(recording: false, dictating: false, playing: false, alwaysOnHolds: alwaysOnHolds) == nil)
    }

    @Test(arguments: [false, true])
    func aRecordingOrADictationKeepsItAwake(alwaysOnHolds: Bool) {
        #expect(KeepAwake.reason(recording: true, dictating: false, playing: false, alwaysOnHolds: alwaysOnHolds)
                == KeepAwake.recordingReason)
        #expect(KeepAwake.reason(recording: false, dictating: true, playing: false, alwaysOnHolds: alwaysOnHolds)
                == KeepAwake.recordingReason)
        #expect(KeepAwake.reason(recording: true, dictating: false, playing: true, alwaysOnHolds: alwaysOnHolds)
                == KeepAwake.recordingReason)
    }

    /// Always-on's SleepingIsAllowed covers the player's output IO too, so playback while it listens needs an activity
    /// of its own.
    @Test func playbackWhileAlwaysOnListensKeepsItAwake() {
        #expect(KeepAwake.reason(recording: false, dictating: false, playing: true, alwaysOnHolds: true)
                == KeepAwake.playingReason)
    }

    /// With always-on not listening, playback adds no activity: coreaudiod's IO assertion keeps the Mac awake, as
    /// before always-on.
    @Test func playbackWithoutAlwaysOnAddsNothing() {
        #expect(KeepAwake.reason(recording: false, dictating: false, playing: true, alwaysOnHolds: false) == nil)
    }
}
