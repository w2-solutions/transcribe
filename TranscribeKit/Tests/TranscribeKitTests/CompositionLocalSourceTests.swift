import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Which model-server source and app opener a run gets (`LocalSourcePlan`, which `Composition` follows; blueprint §5):
/// a fake-engine or UI-test run never builds the real detector (`LocalModelHub`) or the real app opener; a fake run
/// shows the servers `TRANSCRIBE_LOCAL_SERVERS` names, with no network.
@Suite("Composition: the model-server source")
@MainActor
struct CompositionLocalSourceTests {
    static func config(_ arguments: [String], _ environment: [String: String] = [:]) -> LaunchConfig {
        LaunchConfig(arguments: arguments, environment: environment)
    }

    static let servers = "ollama:qwen3:14b=ready,gemma3:12b=ready;lmstudio:qwen/qwen3-8b=notLoaded"

    @Test func aFakeOrUITestRunNeverBuildsTheRealOnes() {
        let runs: [[String]] = [[LaunchConfig.argUseFakeEngine], [LaunchConfig.argUITesting],
                                [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting]]
        for arguments in runs {
            for environment in [[:], [LaunchConfig.envLocalServers: Self.servers]] {
                let config = Self.config(arguments, environment)
                for platform in [DevicePlatform.mac, .iPhone, .iPad] {
                    for debug in [true, false] {
                        let plan = LocalSourcePlan.choose(config: config, platform: platform, debugBuild: debug)
                        #expect(!plan.isReal, "\(arguments) \(platform) debug=\(debug)")
                        #expect(plan != .real)
                    }
                }
                // DEBUG on the Mac: the fakes, with the servers named (none without the variable).
                let expected = environment.isEmpty ? [] : LaunchConfig.parseLocalServers(Self.servers)!
                #expect(LocalSourcePlan.choose(config: config, platform: .mac, debugBuild: true) == .fake(expected))
                // A Release build has no fakes.
                #expect(LocalSourcePlan.choose(config: config, platform: .mac, debugBuild: false) == .none)
            }
        }
    }

    @Test func onlyARealMacRunGetsTheHub() {
        let real = Self.config([], [LaunchConfig.envLocalServers: Self.servers])
        #expect(real.localServers == nil, "read only in fake-engine and UI-test runs")
        #expect(LocalSourcePlan.choose(config: real, platform: .mac, debugBuild: true) == .real)
        #expect(LocalSourcePlan.choose(config: real, platform: .mac, debugBuild: false) == .real)
        for platform in [DevicePlatform.iPhone, .iPad] {
            #expect(LocalSourcePlan.choose(config: real, platform: platform, debugBuild: false) == .none)
        }
    }

    // MARK: TRANSCRIBE_LOCAL_SERVERS

    @Test func theVariableIsParsedInOrder() throws {
        let servers = try #require(LaunchConfig.parseLocalServers(Self.servers))
        #expect(servers == [
            FakeLocalServer(kind: .ollama, models: [.init(name: "qwen3:14b", status: .ready),
                                                    .init(name: "gemma3:12b", status: .ready)]),
            FakeLocalServer(kind: .lmstudio, models: [.init(name: "qwen/qwen3-8b", status: .notLoaded)]),
        ])
        let config = Self.config([LaunchConfig.argUseFakeEngine], [LaunchConfig.envLocalServers: Self.servers])
        #expect(config.localServers == servers)
        // Spaces, a left-out status, an unknown kind or status, and empty parts.
        #expect(LaunchConfig.parseLocalServers(" Ollama : llama3 , phi4 = notRunning ; cloud:x=ready ; mlx:a=weird,b ;")
            == [FakeLocalServer(kind: .ollama, models: [.init(name: "llama3", status: .ready),
                                                        .init(name: "phi4", status: .notRunning)]),
                FakeLocalServer(kind: .mlx, models: [.init(name: "b", status: .ready)])])
        for raw in [nil, "", ";", "ollama", "ollama:", "nothing:qwen=ready", "ollama:=ready"] {
            #expect(LaunchConfig.parseLocalServers(raw) == nil, "\(raw ?? "nil")")
        }
    }

    @Test func theFakeSourceShowsTheRowsInTheOrderFound() throws {
        let servers = try #require(LaunchConfig.parseLocalServers(Self.servers + ";mlx:mlx-community/Qwen3-8B-4bit;ollama:qwen3:14b=notRunning,llama3"))
        let source = FakeLocalModelSource(servers: servers)
        #expect(source.rows.map(\.key) == [.local(.ollama, "qwen3:14b"), .local(.ollama, "gemma3:12b"),
                                           .local(.lmstudio, "qwen/qwen3-8b"), .local(.ollama, "llama3:latest")])
        #expect(source.rows.map(\.status) == [.ready, .ready, .notLoaded, .ready])
        #expect(source.rows[3].displayName == "llama3")
        #expect(source.offered == [.local(.mlx, "mlx-community/Qwen3-8B-4bit")])
        #expect(source.provider(for: .local(.ollama, "qwen3:14b"))?.availability() == .available)
        #expect(source.provider(for: .local(.lmstudio, "qwen/qwen3-8b"))?.availability() == .unavailable(.notLoaded))
        // In the list, below Apple's row, in that order.
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), local: source, platform: .mac)
        #expect(providers.ownRows().map(\.key) == [.apple] + source.rows.map(\.key))
    }

    // MARK: The factory

    /// The real source is built by `AppEnvironment` from the factory, with this Mac's settings and its local rows as
    /// last reported; a source handed in directly wins, and nothing is built on the iPhone's path (no factory).
    @Test func theFactoryGetsTheSettingsAndTheKnownRows() async throws {
        let suite = "composition-local-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("composition-local-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting], environment: [:])
        let paths = AppPaths(root: root)
        let identity = FixedDeviceIdentity("composition-local")
        func make(_ factory: (@MainActor (LocalSourceSetup) -> any LocalModelSource)?,
                  source: (any LocalModelSource)? = nil) throws -> AppEnvironment {
            try AppEnvironment(config: config, engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                               background: SummaryTaskBridge(),
                               deviceIdentity: identity, seeder: nil, alwaysOnInThisBuild: false, paths: paths,
                               defaults: defaults, platform: .mac, languageProvider: FakeLanguageProvider(),
                               localModelSource: source, localModelSourceFactory: factory)
        }
        var setups: [LocalSourceSetup] = []
        let built = FakeLocalModelSource(rows: [LocalRow(key: .local(.ollama, "qwen3:14b"), status: .notRunning,
                                                         displayName: "qwen3:14b")])
        let env = try make { setup in
            setups.append(setup)
            return built
        }
        #expect(setups.count == 1 && setups.first?.known == [] && setups.first?.settings === env.settings)
        #expect(env.providers?.local === built)
        // This Mac's stored report: its local rows, in order, are the next build's known rows.
        let report = DeviceReport(auto: true, rows: [
            .init(k: "apple", s: "r", f: 1),
            .init(k: ModelKey.local(.lmstudio, "qwen/qwen3-8b").raw, s: "l", f: 2),
            .init(k: ModelKey.local(.ollama, "qwen3:14b").raw, s: "n", f: 3),
        ])
        let store = try #require(env.summaries).store
        let id = try #require(store.deviceRecordID)
        try store.writeDeviceRow(id: id, kind: "mac", appVersion: "0", summarizer: .ready, summaryModel: nil,
                                     models: ModelRowCodec.encode(report), now: Date())
        #expect(store.ownReportedLocalKeys() == [.local(.lmstudio, "qwen/qwen3-8b"), .local(.ollama, "qwen3:14b")])
        // A source handed in is used as it is; the factory is not called.
        let handed = FakeLocalModelSource()
        let other = try make({ setup in
            setups.append(setup)
            return built
        }, source: handed)
        #expect(other.providers?.local === handed && setups.count == 1)
    }
}
