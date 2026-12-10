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
        let stubs: [any LanguageProviding] = [NoLocalServerProvider(), RemoteAPIProvider()]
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

    /// The stubs have no network code: nothing in their file, or in any other file under `Summaries/`, can open a
    /// connection (the product rule on network use; a real provider needs Liam's decision first). A text scan, so
    /// `everyStubCallMakesNoRequest` checks the same rule by behaviour.
    @Test func theStubsFileOpensNoConnection() throws {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/TranscribeKit/Summaries")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(files.contains { $0.lastPathComponent == "LanguageProviders.swift" })
        let network = ["import Network", "URLSession", "URLRequest", "NWConnection", "Socket", "socket(", "CFStream",
                       "CFReadStream", "CFWriteStream", "CFHTTP", "NSURLConnection", "NSStream", "InputStream(url",
                       "import FoundationNetworking", "SecItem"]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for forbidden in network {
                #expect(!text.contains(forbidden), "\(forbidden) in \(file.lastPathComponent)")
            }
            // Reading a URL's contents (`Data(contentsOf:)`, `String(contentsOf:)`) fetches http URLs too.
            if file.lastPathComponent == "LanguageProviders.swift" {
                #expect(!text.contains("contentsOf:"), "contentsOf: in \(file.lastPathComponent)")
            }
        }
    }

    /// Every stub call, through `LanguageProviders` with model URLs set, makes no URL-loading request: a recording
    /// `URLProtocol` sees any request to those URLs (and answers it with an error, so nothing reaches the network).
    @Test func everyStubCallMakesNoRequest() async throws {
        let token = UUID().uuidString.lowercased()
        URLProtocol.registerClass(RequestRecorder.self)
        defer { URLProtocol.unregisterClass(RequestRecorder.self) }
        RequestRecorder.watch(token)
        defer { RequestRecorder.stop(token) }

        let settings = Self.settings()
        settings.localModelURL = "http://127.0.0.1:11434/\(token)"
        settings.localModelName = "local-\(token)"
        settings.remoteModelURL = "https://\(token).example/v1"
        settings.remoteModelName = "remote-\(token)"
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), settings: settings, platform: .mac,
                                          showsChoice: true)
        providers.remoteAPIKey = "sk-\(token)"
        for kind in [LanguageProviderKind.localServer, .remoteAPI] {
            settings.languageProvider = kind
            let stub = providers.current
            #expect(stub.kind == kind)
            _ = stub.availability()
            _ = stub.supports(languageCode: "en")
            stub.setOnAvailabilityChange {}
            _ = try? stub.generator()
            _ = try? stub.chatSession(instructions: "Answer from the transcript.", toolbox: nil)
            _ = try? stub.chatSession(instructions: "Answer from the transcript.", toolbox: nil, history: [])
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(RequestRecorder.seen(token).isEmpty)

        // The recorder works: a request to one of those URLs is seen (and fails without reaching the network).
        _ = try? await URLSession.shared.data(from: URL(string: settings.remoteModelURL)!)
        #expect(RequestRecorder.seen(token) == [settings.remoteModelURL])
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

    // MARK: The local server's provider (`model-providers.md`)

    /// Waits on the main actor until `condition` holds (the providers follow the settings through a main-actor task).
    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func theLocalServerIsMadeFromTheSettingsAndMadeAgainWhenTheyChange() async {
        let settings = Self.settings()
        settings.localModelURL = "http://127.0.0.1:11434"
        settings.localModelName = "qwen3:14b"
        let made = LocalServerFactoryLog()
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), settings: settings, platform: .mac,
                                          showsChoice: true, localServer: made.factory)
        #expect(made.calls.map(\.address) == ["http://127.0.0.1:11434"])
        #expect(made.calls.map(\.model) == ["qwen3:14b"])
        #expect(providers.localServer === made.calls[0].provider)
        settings.languageProvider = .localServer
        #expect(providers.current === made.calls[0].provider)
        var told = 0
        providers.addAvailabilityObserver { told += 1 }

        settings.localModelName = "llama3.2"
        await settle { made.calls.count == 2 }
        #expect(made.calls.count == 2)
        #expect(made.calls.last?.address == "http://127.0.0.1:11434")
        #expect(made.calls.last?.model == "llama3.2")
        #expect(providers.localServer === made.calls.last?.provider)
        #expect(providers.current === made.calls.last?.provider)
        #expect(told == 1)
        #expect(providers.availabilityRevision == 1)

        settings.localModelURL = "http://localhost:1234"
        await settle { made.calls.count == 3 }
        #expect(made.calls.map(\.address).last == "http://localhost:1234")
        #expect(made.calls.map(\.model).last == "llama3.2")
        #expect(told == 2)
        #expect(providers.availabilityRevision == 2)

        // An unrelated setting makes nothing again.
        settings.remoteModelName = "something"
        settings.localModelURL = "http://localhost:1234"
        try? await Task.sleep(for: .milliseconds(50))
        #expect(made.calls.count == 3)
    }

    @Test func theLocalServersAvailabilityReachesTheObserversAndAReplacedOneIsIgnored() async {
        let settings = Self.settings()
        settings.localModelURL = "http://127.0.0.1:11434"
        settings.localModelName = "qwen3"
        let made = LocalServerFactoryLog(availability: .unavailable(.serverNotRunning))
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), settings: settings, platform: .mac,
                                          showsChoice: true, localServer: made.factory)
        var told = 0
        providers.addAvailabilityObserver { told += 1 }
        let first = made.calls[0].provider
        first.setAvailability(.available)
        await settle { told == 1 }
        #expect(told == 1)
        #expect(providers.availabilityRevision == 1)
        #expect(providers.localServer.availability() == .available)

        settings.localModelName = "qwen3:14b"
        await settle { made.calls.count == 2 && told == 2 }
        #expect(told == 2, "the replacement is announced")
        let second = made.calls[1].provider
        // The replaced provider's late change says nothing.
        first.setAvailability(.unavailable(.modelNotDownloaded))
        try? await Task.sleep(for: .milliseconds(50))
        await Task.yield()
        #expect(told == 2)
        #expect(providers.availabilityRevision == 2)
        second.setAvailability(.available)
        await settle { told == 3 }
        #expect(told == 3)
        #expect(providers.availabilityRevision == 3)
    }

    @Test func theLocalServerFactoryIsNeverCalledWithoutTheChoiceOrOffTheMac() async {
        let settings = Self.settings()
        settings.localModelURL = "http://127.0.0.1:11434"
        settings.localModelName = "qwen3"
        settings.languageProvider = .localServer
        let made = LocalServerFactoryLog()
        let plain = LanguageProviders(onDevice: FakeLanguageProvider(), settings: settings, platform: .mac,
                                      showsChoice: false, localServer: made.factory)
        #expect(plain.localServer is NoLocalServerProvider)
        var others: [LanguageProviders] = []
        for platform in [DevicePlatform.iPhone, .iPad] {
            let phone = LanguageProviders(onDevice: FakeLanguageProvider(), settings: settings, platform: platform,
                                          showsChoice: true, localServer: made.factory)
            #expect(phone.localServer is NoLocalServerProvider, "\(platform)")
            #expect(phone.current.kind == .fake, "\(platform)")
            others.append(phone)
        }
        settings.localModelName = "llama3.2"
        settings.localModelURL = "http://127.0.0.1:1234"
        try? await Task.sleep(for: .milliseconds(50))
        #expect(made.calls.isEmpty)
        // A Mac with the choice but no factory has the placeholder, which never looks for a server.
        let noFactory = LanguageProviders(onDevice: FakeLanguageProvider(), settings: settings, platform: .mac,
                                          showsChoice: true)
        #expect(noFactory.localServer is NoLocalServerProvider)
        #expect(noFactory.current.availability() == .unavailable(.notSetUp))
        _ = others
    }
}

/// A `LocalServerFactory` that makes a `FakeLanguageProvider` of the local server's kind and records each call.
@MainActor
final class LocalServerFactoryLog {
    struct Call {
        var address: String
        var model: String
        var provider: FakeLanguageProvider
    }

    private(set) var calls: [Call] = []
    private let availability: LanguageAvailability

    init(availability: LanguageAvailability = .available) { self.availability = availability }

    var factory: LocalServerFactory {
        { [self] address, model in
            let provider = FakeLanguageProvider(kind: .localServer, availability: availability)
            calls.append(Call(address: address, model: model, provider: provider))
            return provider
        }
    }
}

/// A flag a `@Sendable` handler can set.
final class StubFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false
    func set() { lock.withLock { isSet = true } }
    var value: Bool { lock.withLock { isSet } }
}

/// Records URL-loading requests whose URL holds a watched token and fails them at once, so a test can see whether
/// code made a request without anything reaching the network. Other requests (other suites' loopback calls) are
/// left alone.
final class RequestRecorder: URLProtocol, @unchecked Sendable {
    private static let state = NSLock()
    nonisolated(unsafe) private static var tokens: [String: [String]] = [:]

    static func watch(_ token: String) { state.withLock { tokens[token] = [] } }
    static func stop(_ token: String) { _ = state.withLock { tokens.removeValue(forKey: token) } }
    static func seen(_ token: String) -> [String] { state.withLock { tokens[token] ?? [] } }

    private static func token(for request: URLRequest) -> String? {
        guard let url = request.url?.absoluteString.lowercased() else { return nil }
        return state.withLock { tokens.keys.first { url.contains($0) } }
    }

    override class func canInit(with request: URLRequest) -> Bool { token(for: request) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let token = Self.token(for: request), let url = request.url?.absoluteString {
            Self.state.withLock { Self.tokens[token]?.append(url) }
        }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}
