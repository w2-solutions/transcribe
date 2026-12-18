import Foundation
import TranscribeCore

/// The scripted `HostedModelSource` (`claude-summaries.md`): Claude's models with no network. A key "saved" here is
/// kept in memory; a key ending in "bad" is refused, one ending in "offline" cannot be checked. Each chosen model gets a
/// `FakeLanguageProvider` of kind `remoteAPI` whose generator names the model, so a summary it makes records
/// `remoteAPI` and the model as the real one does. Every change calls the change handler at once, on the main actor.
@MainActor
public final class FakeHostedModelSource: HostedModelSource {
    public private(set) var keyState: HostedKeyState
    private var key: String?
    public var offered: [HostedModelOption] = ClaudeModels.known.map { HostedModelOption(model: $0) }
    public var chosen: Set<ModelKey> = [] {
        didSet { if chosen != oldValue { onChange?() } }
    }
    private var providers: [String: FakeLanguageProvider] = [:]
    private var onChange: (@MainActor () -> Void)?

    /// `key`: a key already here (a UI-test run's `TRANSCRIBE_CLAUDE_KEY`), nil for none.
    public init(key: String? = nil, state: HostedKeyState? = nil) {
        self.key = key
        keyState = key == nil ? .none : (state ?? .valid)
    }

    public var keyHint: String? { key.map { "…" + String($0.suffix(4)) } }

    public var rows: [LocalRow] {
        let order = offered.map(\.key)
        return chosen.filter(ClaudeModels.isClaude).sorted {
            (order.firstIndex(of: $0) ?? .max, $0.raw) < (order.firstIndex(of: $1) ?? .max, $1.raw)
        }.map { key in
            LocalRow(key: key, status: keyState == .valid ? .ready : .unavailable,
                     displayName: ClaudeModels.displayName(key.model ?? ""), contextSize: 200_000, supportsTools: true)
        }
    }

    public func provider(for key: ModelKey) -> (any LanguageProviding)? {
        guard chosen.contains(key), let model = key.model else { return nil }
        return anyModelProvider(model: model)
    }

    public func anyModelProvider(model: String) -> (any LanguageProviding)? {
        guard key != nil else { return nil }
        let provider = providers[model] ?? FakeLanguageProvider(
            kind: .remoteAPI, availability: availability,
            generator: ScriptedTextGenerator(contextSize: 200_000, supportsGuidedGeneration: false, modelID: model))
        providers[model] = provider
        return provider
    }

    /// The fake provider of a model, to script its replies or read its requests.
    public func fakeProvider(model: String) -> FakeLanguageProvider? { providers[model] }

    public func setOnChange(_ handler: @escaping @MainActor () -> Void) { onChange = handler }

    public func saveKey(_ typed: String) async throws(HostedKeyError) {
        let key = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-ant-"), key.count >= 27 else { throw .malformed }
        if key.hasSuffix("bad") { throw .rejected }
        if key.hasSuffix("offline") { throw .offline }
        self.key = key
        setState(.valid)
    }

    public func removeKey() {
        key = nil
        providers = [:]
        setState(.none)
    }

    public func refresh() {}

    /// Sets the key's state (a test's "Anthropic refused it", "out of credit").
    public func setState(_ state: HostedKeyState) {
        keyState = state
        for provider in providers.values { provider.setAvailability(availability) }
        onChange?()
    }

    private var availability: LanguageAvailability {
        switch keyState {
        case .valid, .checking: .available
        case .none: .unavailable(.notSetUp)
        case .rejected: .unavailable(.keyRejected)
        case .outOfCredit: .unavailable(.outOfCredit)
        }
    }
}
