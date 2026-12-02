import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Dismissed "Is this Karan?" questions (redesign §5.7): per recording and speaker, capped at 500, kept per device.
@Suite("Ask dismissals")
@MainActor
struct AskDismissalsTests {
    static func freshDefaults() -> UserDefaults {
        let name = "ask-dismissals-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func listContainsWhatWasAddedPerRecordingAndSpeaker() {
        let a = UUID(), b = UUID()
        var list = AskDismissalList()
        list.add(recordingID: a, speaker: "S2")
        #expect(list.contains(recordingID: a, speaker: "S2"))
        #expect(!list.contains(recordingID: a, speaker: "S3"))
        #expect(!list.contains(recordingID: b, speaker: "S2"))
        #expect(list.entries == ["\(a.uuidString)/S2"])
    }

    @Test func listAddsNoDuplicates() {
        let a = UUID()
        var list = AskDismissalList()
        list.add(recordingID: a, speaker: "S2")
        list.add(recordingID: a, speaker: "S2")
        #expect(list.entries.count == 1)
        #expect(AskDismissalList(entries: ["x/S1", "x/S1", "y/S2"]).entries == ["x/S1", "y/S2"])
    }

    @Test func listDropsTheOldestPast500() {
        #expect(AskDismissalList.cap == 500)
        var list = AskDismissalList()
        let ids = (0..<501).map { _ in UUID() }
        for id in ids { list.add(recordingID: id, speaker: "S1") }
        #expect(list.entries.count == 500)
        #expect(!list.contains(recordingID: ids[0], speaker: "S1"), "the oldest went")
        #expect(list.contains(recordingID: ids[1], speaker: "S1") && list.contains(recordingID: ids[500], speaker: "S1"))
        #expect(list.entries.last == "\(ids[500].uuidString)/S1", "oldest first")
    }

    @Test func dismissalsPersistInTheDefaultsSuite() {
        let defaults = Self.freshDefaults()
        let id = UUID()
        let store = AskDismissals(defaults: defaults)
        #expect(!store.isDismissed(recordingID: id, speaker: "S2"))
        store.dismiss(recordingID: id, speaker: "S2")
        #expect(store.isDismissed(recordingID: id, speaker: "S2"))
        #expect(defaults.stringArray(forKey: "transcript.dismissedAsks") == ["\(id.uuidString)/S2"])
        #expect(AskDismissals(defaults: defaults).isDismissed(recordingID: id, speaker: "S2"), "survives a relaunch")
        #expect(!AskDismissals(defaults: Self.freshDefaults()).isDismissed(recordingID: id, speaker: "S2"), "per suite")
    }

    @Test func environmentOwnsDismissalsInTheSettingsSuite() throws {
        let defaults = Self.freshDefaults()
        let id = UUID()
        AskDismissals(defaults: defaults).dismiss(recordingID: id, speaker: "S2")
        let config = LaunchConfig(arguments: ["-useFakeEngine", "-uiTesting"], environment: [:])
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("askdismissals-\(UUID().uuidString)", isDirectory: true))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let env = try AppEnvironment(config: config, engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                     background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("ask-dismissals"),
                                     seeder: nil, paths: paths, defaults: defaults)
        #expect(env.askDismissals.isDismissed(recordingID: id, speaker: "S2"))
    }
}
