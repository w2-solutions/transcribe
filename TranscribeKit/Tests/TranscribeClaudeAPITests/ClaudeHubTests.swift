import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeClaudeAPI

/// The user's key on this device, the models it offers and one provider per chosen model.
@MainActor
@Suite("Claude hub")
struct ClaudeHubTests {
    static let key = ClaudeGeneratorTests.key
    static let models = #"""
        {"data":[{"id":"claude-fable-5-2","max_input_tokens":1000000},{"id":"claude-opus-5-5","max_input_tokens":150000},
                 {"id":"claude-sonnet-5-5"},{"id":"claude-haiku-5-5"},{"id":"claude-opus-4-8"}],"has_more":false}
        """#

    /// Waits (up to 2 s) for the hub's background refresh to have offered Anthropic's list.
    static func settle(_ hub: ClaudeHub) async {
        for _ in 0..<200 where hub.offered.map(\.model) != ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5",
                                                               "claude-haiku-5-5"] {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func aMalformedKeyIsRefusedWithoutAsking() async {
        let transport = ScriptedClaudeTransport()
        let hub = ClaudeHub(transport: transport, store: MemoryClaudeKeyStore())
        await #expect(throws: HostedKeyError.malformed) { try await hub.saveKey("not a key") }
        await #expect(throws: HostedKeyError.malformed) { try await hub.saveKey("sk-ant-short") }
        #expect(transport.requests.isEmpty)
        #expect(hub.keyState == .none)
    }

    @Test func aGoodKeyIsCheckedSavedAndOffersAnthropicsList() async throws {
        let transport = ScriptedClaudeTransport([.json(Self.models)])
        let store = MemoryClaudeKeyStore()
        let hub = ClaudeHub(transport: transport, store: store)
        var changes = 0
        hub.setOnChange { changes += 1 }
        try await hub.saveKey("  \(Self.key)\n")
        #expect(store.read() == Self.key)
        #expect(hub.keyState == .valid)
        #expect(hub.keyHint == "…ghij")
        #expect(changes >= 1)
        let request = try #require(transport.requests.first)
        #expect(request.method == .get && request.path == "/v1/models?limit=100" && request.apiKey == Self.key)
        // Only current, undated models, in Anthropic's order; Opus 4.8 is left out.
        #expect(hub.offered.map(\.model) == ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5",
                                             "claude-haiku-5-5"])
    }

    @Test func aRefusedKeyLeavesTheOldOne() async throws {
        let store = MemoryClaudeKeyStore(Self.key)
        let transport = ScriptedClaudeTransport([.json(Self.models), .status(401, "{}")])
        let hub = ClaudeHub(transport: transport, store: store)
        await Self.settle(hub)
        await #expect(throws: HostedKeyError.rejected) { try await hub.saveKey("sk-ant-api03-another-key-0000000000") }
        #expect(store.read() == Self.key)
        #expect(hub.keyState == .valid)
        #expect(hub.keyHint == "…ghij")
    }

    @Test func noConnectionIsOfflineAndSavesNothing() async {
        let store = MemoryClaudeKeyStore()
        let hub = ClaudeHub(transport: ScriptedClaudeTransport([.failure(.notConnectedToInternet)]), store: store)
        await #expect(throws: HostedKeyError.offline) { try await hub.saveKey(Self.key) }
        #expect(store.read() == nil)
        #expect(hub.keyState == .none)
    }

    @Test func theModelListPages() async throws {
        let transport = ScriptedClaudeTransport([
            .json(#"{"data":[{"id":"claude-opus-5-5"}],"has_more":true,"last_id":"claude-opus-5-5"}"#),
            .json(#"{"data":[{"id":"claude-haiku-5-5"}],"has_more":false}"#),
        ])
        let models = try await ClaudeHub.fetchModels(key: Self.key, transport: transport)
        #expect(models.map(\.id) == ["claude-opus-5-5", "claude-haiku-5-5"])
        #expect(transport.requests.last?.path == "/v1/models?limit=100&after_id=claude-opus-5-5")
    }

    @Test func rowsAndProvidersAreOnlyForChosenModels() async throws {
        let transport = ScriptedClaudeTransport([.json(Self.models)])
        let hub = ClaudeHub(transport: transport, store: MemoryClaudeKeyStore(Self.key))
        await Self.settle(hub)
        let opus = ClaudeModels.key("claude-opus-5-5"), haiku = ClaudeModels.key("claude-haiku-5-5")
        #expect(hub.rows.isEmpty)
        #expect(hub.provider(for: opus) == nil)
        hub.chosen = [haiku, opus]
        // In the offered order, ready while the key works, with Anthropic's context.
        #expect(hub.rows.map(\.key) == [opus, haiku])
        #expect(hub.rows.allSatisfy { $0.status == .ready })
        #expect(hub.rows.first?.contextSize == 150_000)
        let provider = try #require(hub.provider(for: opus))
        #expect(provider.kind == .remoteAPI)
        #expect(provider.availability() == .available)
        // The tags model runs without a row.
        #expect(hub.anyModelProvider(model: "claude-sonnet-5-5") != nil)
    }

    @Test func removingTheKeyEndsEveryProvider() async throws {
        let store = MemoryClaudeKeyStore(Self.key)
        let hub = ClaudeHub(transport: ScriptedClaudeTransport([.json(Self.models)]), store: store)
        await Self.settle(hub)
        hub.chosen = [ClaudeModels.key("claude-opus-5-5")]
        let provider = try #require(hub.provider(for: ClaudeModels.key("claude-opus-5-5")))
        hub.removeKey()
        #expect(store.read() == nil)
        #expect(hub.keyState == .none)
        #expect(provider.availability() == .unavailable(.notSetUp))
        #expect(throws: LanguageError.unavailable(.notSetUp)) { _ = try provider.generator() }
        #expect(hub.anyModelProvider(model: "claude-opus-5-5") == nil)
        #expect(hub.rows.allSatisfy { $0.status == .unavailable })
    }

    @Test func aKeyFromAnotherDeviceIsPickedUpOnRefresh() async {
        let store = MemoryClaudeKeyStore()
        let hub = ClaudeHub(transport: ScriptedClaudeTransport(), store: store)
        #expect(hub.keyState == .none)
        try? store.save(Self.key)
        hub.refresh()
        #expect(hub.keyState == .valid)
    }
}

/// What Anthropic last said about the key decides whether Claude's rows can run.
@Suite("Claude account")
struct ClaudeAccountTests {
    final class Clock: Sendable {
        let now = Mutex(Date(timeIntervalSince1970: 0))
        func advance(_ s: TimeInterval) { now.withLock { $0 += s } }
        var read: @Sendable () -> Date { { [self] in now.withLock { $0 } } }
    }

    @Test func outOfCreditIsTriedAgainAfterAnHour() {
        let clock = Clock()
        let account = ClaudeAccount(clock: clock.read)
        #expect(account.availability() == .unavailable(.notSetUp))
        account.setKey("sk-ant-x")
        #expect(account.availability() == .available)
        account.noteFailure(.unavailable(.outOfCredit))
        #expect(account.availability() == .unavailable(.outOfCredit))
        clock.advance(ClaudeAccount.creditRecheck - 1)
        #expect(account.availability() == .unavailable(.outOfCredit))
        clock.advance(1)
        #expect(account.availability() == .available)
        account.noteSuccess()
        #expect(account.keyState == .valid)
    }

    @Test func aRejectedKeyStaysRejectedUntilANewKey() {
        let account = ClaudeAccount()
        account.setKey("sk-ant-x")
        account.noteFailure(.unavailable(.keyRejected))
        #expect(account.availability() == .unavailable(.keyRejected))
        // Other failures say nothing about the key.
        account.noteFailure(.timeout)
        #expect(account.keyState == .rejected)
        account.setKey("sk-ant-y", state: .valid)
        #expect(account.availability() == .available)
    }

    @Test func providersAnnounceAChange() {
        let account = ClaudeAccount()
        account.setKey("sk-ant-x")
        let provider = ClaudeProvider(account: account, model: "claude-opus-5-5", transport: ScriptedClaudeTransport())
        let log = ClaudeFailureLog()
        let tick = log.success
        provider.setOnAvailabilityChange { tick() }
        account.noteFailure(.unavailable(.keyRejected))
        account.noteFailure(.unavailable(.keyRejected))
        #expect(log.succeeded == 1)
    }
}
