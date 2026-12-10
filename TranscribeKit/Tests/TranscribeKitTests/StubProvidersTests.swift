import Foundation
import Testing
import TranscribeCore
import TranscribeFakes
@testable import TranscribeKit

/// The hosted-model stub and the providers' rows (`summaries-engine.md` "Stub providers"; `model-providers.md`):
/// the stub stays hidden, unreferenced by the model list, and has no network code; the model list's providers come
/// from `LanguageProviders` per row. Milestone 1's single provider choice (the saved provider, the local server's
/// address and model name, the in-memory API key) is gone (`ModelSettingsMigration` moves its settings).
@Suite("Stub providers")
@MainActor
struct StubProvidersTests {
    @Test func theStubIsNeverAvailableAndNeverGenerates() {
        let stub: any LanguageProviding = RemoteAPIProvider()
        #expect(stub.kind == .remoteAPI)
        #expect(stub.availability() == .unavailable(.notSetUp))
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

    /// The stub has no network code: nothing in its file, or in any other file under `Summaries/`, can open a
    /// connection (the product rule on network use; model servers are reached only from `TranscribeLocalModel`). A
    /// text scan, so `everyStubCallMakesNoRequest` checks the same rule by behaviour.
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

    /// Every stub call makes no URL-loading request, and the model list has no provider for a hosted key: a recording
    /// `URLProtocol` sees any request to the watched URLs (and answers it with an error, so nothing reaches the
    /// network).
    @Test func everyStubCallMakesNoRequest() async throws {
        let token = UUID().uuidString.lowercased()
        URLProtocol.registerClass(RequestRecorder.self)
        defer { URLProtocol.unregisterClass(RequestRecorder.self) }
        RequestRecorder.watch(token)
        defer { RequestRecorder.stop(token) }

        let stub = RemoteAPIProvider()
        _ = stub.availability()
        _ = stub.supports(languageCode: "en")
        stub.setOnAvailabilityChange {}
        _ = try? stub.generator()
        _ = try? stub.chatSession(instructions: "Answer from the transcript.", toolbox: nil)
        _ = try? stub.chatSession(instructions: "Answer from the transcript.", toolbox: nil, history: [])
        // The list has no provider for a hosted model, nor for a key of a newer build.
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), platform: .mac)
        #expect(providers.provider(for: ModelKey.hosted(company: token, model: "remote-\(token)")) == nil)
        #expect(providers.provider(for: ModelKey("future|\(token)|x")) == nil)
        #expect(providers.ownRows().map(\.key) == [.apple])
        try await Task.sleep(for: .milliseconds(200))
        #expect(RequestRecorder.seen(token).isEmpty)

        // The recorder works: a request to a watched URL is seen (and fails without reaching the network).
        let url = "https://\(token).example/v1"
        _ = try? await URLSession.shared.data(from: URL(string: url)!)
        #expect(RequestRecorder.seen(token) == [url])
    }

    /// The argument is read in DEBUG test runs only, and the environment passes it to the providers on the Mac only
    /// (Settings keeps it until the model list's own UI, M5).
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
        #expect(none.providers == nil && none.ranking == nil && none.reporter == nil && none.summaries == nil)
    }

    @Test func availabilityChangesReachEveryObserver() async {
        let fake = FakeLanguageProvider(availability: .unavailable(.modelNotReady))
        let providers = LanguageProviders(onDevice: fake, platform: .mac)
        var seen = 0
        providers.addAvailabilityObserver { seen += 1 }
        providers.addAvailabilityObserver { seen += 10 }
        fake.setAvailability(.available)
        for _ in 0..<100 where seen < 11 { await Task.yield() }
        #expect(seen == 11)
        #expect(providers.availabilityRevision == 1)
        #expect(providers.provider(for: ModelKey.apple)?.availability() == .available)
        #expect(providers.ownRows().first?.status == .ready)
    }

    /// No API key, server address or model choice is kept in the defaults any more: a fresh settings object writes
    /// none of milestone 1's keys.
    @Test func noneOfMilestoneOnesKeysIsWritten() {
        let name = "stub-key-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.autoSummaries = false
        settings.serverApps = ["ollama": "open"]
        for key in ModelSettingsMigration.oldKeys { #expect(defaults.object(forKey: key) == nil, "\(key)") }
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
