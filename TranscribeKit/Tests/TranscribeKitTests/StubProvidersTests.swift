import Foundation
import Testing
import TranscribeCore
import TranscribeFakes
@testable import TranscribeKit

/// The two stub providers and the choice between providers (`summaries-engine.md` "Stub providers", "Choosing a
/// provider"; Liam, 2026-12-03: the stubs stay hidden until they work, reachable by launch argument only).
@Suite("Stub providers")
@MainActor
struct StubProvidersTests {
    static func settings() -> AppSettings {
        let name = "stub-providers-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return AppSettings(defaults: defaults)
    }

    @Test func stubsAreNeverAvailableAndNeverGenerate() {
        let stubs: [any LanguageProviding] = [LocalServerProvider(), RemoteAPIProvider()]
        #expect(stubs.map(\.kind) == [.localServer, .remoteAPI])
        for stub in stubs {
            #expect(stub.availability() == .unavailable(.notSetUp), "\(stub.kind)")
            #expect(!stub.supports(languageCode: "en"))
            #expect(throws: LanguageError.unavailable(.notSetUp)) { _ = try stub.generator() }
            #expect(throws: LanguageError.unavailable(.notSetUp)) {
                _ = try stub.chatSession(instructions: "Answer from the transcript.", toolbox: nil)
            }
            // Availability never changes, so the handler is never called.
            let fired = StubFlag()
            stub.setOnAvailabilityChange { fired.set() }
            #expect(!fired.value)
        }
    }

    /// The stubs have no network code: nothing in their file can open a connection (the product rule on network
    /// use; a real provider needs Liam's decision first).
    @Test func theStubsFileOpensNoConnection() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/TranscribeKit/Summaries/LanguageProviders.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        for forbidden in ["import Network", "URLSession", "URLRequest", "NWConnection", "Socket", "CFStream",
                          "import FoundationNetworking", "SecItem"] {
            #expect(!text.contains(forbidden), "\(forbidden)")
        }
    }

    @Test func providerSettingIgnoredWithoutLaunchArgument() {
        let settings = Self.settings()
        settings.languageProvider = .localServer
        let onDevice = FakeLanguageProvider(kind: .apple)

        // A Mac without `-showModelProviders`: always the on-device model, whatever was saved.
        let plain = LanguageProviders(onDevice: onDevice, settings: settings, platform: .mac, showsChoice: false)
        #expect(!plain.showsChoice)
        #expect(plain.chosenKind == .apple && plain.current === onDevice)
        // The iPhone and iPad never show or honour the choice, even with the argument.
        for platform in [DevicePlatform.iPhone, .iPad] {
            let phone = LanguageProviders(onDevice: onDevice, settings: settings, platform: platform, showsChoice: true)
            #expect(!phone.showsChoice && phone.current === onDevice, "\(platform)")
        }
        // The Mac with the argument honours it.
        let shown = LanguageProviders(onDevice: onDevice, settings: settings, platform: .mac, showsChoice: true)
        #expect(shown.showsChoice)
        #expect(shown.chosenKind == .localServer && shown.current === shown.localServer)
        settings.remoteModelURL = "https://models.example"
        settings.languageProvider = .remoteAPI
        #expect(shown.current === shown.remoteAPI && shown.current.availability() == .unavailable(.notSetUp))
        settings.languageProvider = .apple
        #expect(shown.current === onDevice)
        // In a fake run the on-device provider is the fake: a saved `apple` means it.
        let fake = FakeLanguageProvider()
        let fakeRun = LanguageProviders(onDevice: fake, settings: settings, platform: .mac, showsChoice: true)
        #expect(fakeRun.chosenKind == .fake && fakeRun.current === fake)
    }

    /// The argument is read in DEBUG test runs only; the environment builds the providers from it.
    @Test func theEnvironmentHonoursTheArgumentOnTheMacOnly() throws {
        func environment(_ arguments: [String], platform: DevicePlatform) throws -> AppEnvironment {
            let config = LaunchConfig(arguments: arguments + [LaunchConfig.argUITesting], environment: [:])
            return try AppEnvironment(config: config, engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                      background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("providers"),
                                      seeder: nil, platform: platform, languageProvider: FakeLanguageProvider())
        }
        #expect(!LaunchConfig(arguments: [LaunchConfig.argShowModelProviders], environment: [:]).showModelProviders)
        #expect(try environment([LaunchConfig.argShowModelProviders], platform: .mac).providers?.showsChoice == true)
        #expect(try environment([], platform: .mac).providers?.showsChoice == false)
        #expect(try environment([LaunchConfig.argShowModelProviders], platform: .iPhone).providers?.showsChoice == false)
        let none = try AppEnvironment(config: LaunchConfig(arguments: [LaunchConfig.argUITesting], environment: [:]),
                                      engine: FakeSpeechEngine(config: LaunchConfig(arguments: [], environment: [:]),
                                                               script: FakeScript.named(.newVoices)),
                                      background: NoopBackgroundTaskBridge(),
                                      deviceIdentity: FixedDeviceIdentity("providers"), seeder: nil)
        #expect(none.providers == nil)
    }

    @Test func availabilityChangesReachEveryObserver() async {
        let fake = FakeLanguageProvider(availability: .unavailable(.modelNotReady))
        let providers = LanguageProviders(onDevice: fake, settings: Self.settings(), platform: .mac, showsChoice: false)
        var seen = 0
        providers.addAvailabilityObserver { seen += 1 }
        providers.addAvailabilityObserver { seen += 10 }
        fake.setAvailability(.available)
        for _ in 0..<100 where seen < 11 { await Task.yield() }
        #expect(seen == 11)
        #expect(providers.availabilityRevision == 1)
        #expect(providers.current.availability() == .available)
    }

    @Test func theAPIKeyIsNeverWrittenToTheDefaults() {
        let name = "stub-key-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), settings: settings, platform: .mac,
                                          showsChoice: true)
        providers.remoteAPIKey = "sk-test-not-a-real-key"
        settings.remoteModelName = "a-model"
        let stored = defaults.dictionaryRepresentation().values.compactMap { $0 as? String }
        #expect(!stored.contains { $0.contains("sk-test") })
        #expect(stored.contains("a-model"))
    }
}

/// A flag a `@Sendable` handler can set.
final class StubFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false
    func set() { lock.withLock { isSet = true } }
    var value: Bool { lock.withLock { isSet } }
}
