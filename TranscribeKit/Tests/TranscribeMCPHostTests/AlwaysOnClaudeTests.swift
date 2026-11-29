import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit
import TranscribeMCP
@testable import TranscribeMCPHost

/// Claude reads the library, never the always-on buffer: while only the buffer exists, it sees no recording.
@Suite("MCP: always-on")
@MainActor
struct AlwaysOnClaudeTests {
    @Test func claudeSeesNothingWhileOnlyTheBufferExists() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mcp-alwayson-\(UUID().uuidString)",
                                                                                 isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let now = Mutex(Seeds.Dates.d)
        let clock = AppClock { now.withLock { $0 } }
        let store = LibraryStore(context: container.mainContext, paths: paths, deviceIdentity: FixedDeviceIdentity("mcp"),
                                 clock: clock, localChannel: CaptureChannel.mac)
        let suite = "mcp-alwayson-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        let made = Mutex<[ScriptedAlwaysOnCapture]>([])
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting],
                                  environment: [LaunchConfig.envSpeed: FakeSpeed.instant.rawValue])
        let engine = FakeSpeechEngine(config: config, script: FakeScript.named(config.script), alwaysOnFactory: { request in
            let capture = ScriptedAlwaysOnCapture(request: request)
            made.withLock { $0.append(capture) }
            return capture
        })
        let coordinator = ProcessingCoordinator(engine: engine, store: store, monitor: ProcessingMonitor(),
                                                settings: settings, paths: paths, background: NoopBackgroundTaskBridge())
        let controller = AlwaysOnController(engine: engine, store: store, coordinator: coordinator, paths: paths,
                                            settings: settings, clock: clock, gate: CaptureGate(),
                                            background: NoopBackgroundTaskBridge(), conditions: FakeAlwaysOnConditions(),
                                            timers: ManualAlwaysOnTimers(), platform: .mac, inThisBuild: true)
        controller.prepareOnLaunch(otherCopyRunning: false)
        await controller.launched(inBackground: false)
        await controller.enable()
        #expect(await wp3Wait { made.withLock { $0.count } == 1 && controller.status == .listening })
        let capture = try #require(made.withLock { $0.first })
        for _ in 0..<3 {
            await capture.push(seconds: 60)
            now.withLock { $0 = $0.addingTimeInterval(60) }
        }
        #expect(!BufferIndex.scan(paths.alwaysOnDirectory).segments.isEmpty)

        let reader = LibraryReader(container: container)
        let page = try await reader.recordings(MCPRecordingQuery())
        #expect(page.total == 0 && page.items.isEmpty)
        _ = await controller.disable()
    }

    /// Polls `condition` until it holds (10 s at most).
    func wp3Wait(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<1_000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}
