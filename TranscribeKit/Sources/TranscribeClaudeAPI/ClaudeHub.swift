import Foundation
import TranscribeCore

/// Claude on this device (`claude-summaries.md`): the user's key from the iCloud Keychain, the models it can use, and
/// one provider per chosen model. It talks to api.anthropic.com only when a key is saved (to check it), when it
/// refreshes (Anthropic's model list), and for the summaries and chats the user's list sends it.
@MainActor public final class ClaudeHub: HostedModelSource {
    public let account: ClaudeAccount
    private let transport: any ClaudeTransport
    private let store: any ClaudeKeyStore
    private var onChange: (@MainActor () -> Void)?
    private var providers: [String: ClaudeProvider] = [:]
    /// Anthropic's list as last read: id and context.
    private var listed: [ClaudeWire.ModelInfo] = []
    private var refreshing: Task<Void, Never>?
    private let observerID = UUID()

    public init(transport: any ClaudeTransport = URLSessionClaudeTransport(), store: any ClaudeKeyStore,
                account: ClaudeAccount = ClaudeAccount()) {
        self.transport = transport
        self.store = store
        self.account = account
        account.setKey(store.read())
        account.addObserver(observerID) { [weak self] in
            Task { @MainActor in self?.onChange?() }
        }
        // Anthropic's model list, once, when a key is already here.
        refresh()
    }

    // MARK: HostedModelSource

    public var keyState: HostedKeyState { account.keyState }

    public var keyHint: String? { account.key.map { "…" + String($0.suffix(4)) } }

    public var chosen: Set<ModelKey> = [] {
        didSet { if chosen != oldValue { onChange?() } }
    }

    public var offered: [HostedModelOption] {
        let ids = listed.map(\.id).filter(ClaudeWire.offerable)
        return (ids.isEmpty ? ClaudeModels.known : ids).map { HostedModelOption(model: $0) }
    }

    public var rows: [LocalRow] {
        let order = offered.map(\.key)
        let keys = chosen.filter(ClaudeModels.isClaude).sorted { a, b in
            let ia = order.firstIndex(of: a) ?? Int.max, ib = order.firstIndex(of: b) ?? Int.max
            return ia != ib ? ia < ib : a.raw < b.raw
        }
        let status: RowStatus = account.availability() == .available ? .ready : .unavailable
        return keys.compactMap { key in
            guard case .hosted(_, let model) = key else { return nil }
            return LocalRow(key: key, status: status, displayName: ClaudeModels.displayName(model),
                            contextSize: context(of: model), supportsTools: true)
        }
    }

    public func provider(for key: ModelKey) -> (any LanguageProviding)? {
        guard chosen.contains(key), case .hosted(let company, let model) = key, company == ClaudeModels.company
        else { return nil }
        return anyModelProvider(model: model)
    }

    public func anyModelProvider(model: String) -> (any LanguageProviding)? {
        guard account.key != nil else { return nil }
        if let made = providers[model] { return made }
        let made = ClaudeProvider(account: account, model: model, transport: transport,
                                  maxInputTokens: context(of: model))
        providers[model] = made
        return made
    }

    public func setOnChange(_ handler: @escaping @MainActor () -> Void) { onChange = handler }

    public func saveKey(_ typed: String) async throws(HostedKeyError) {
        let key = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.looksLikeKey(key) else { throw .malformed }
        let before = account.key
        let restore = { [account] in account.setKey(before, state: before == nil ? HostedKeyState.none : .valid) }
        account.setState(.checking)
        let models: [ClaudeWire.ModelInfo]
        do {
            models = try await Self.fetchModels(key: key, transport: transport)
        } catch {
            restore()
            throw error
        }
        do { try store.save(key) } catch { restore(); throw .couldNotSave }
        listed = models
        providers = [:]
        account.setKey(key, state: .valid)
        onChange?()
    }

    public func removeKey() {
        store.delete()
        providers = [:]
        listed = []
        account.setKey(nil)
        onChange?()
    }

    public func refresh() {
        let stored = store.read()
        if stored != account.key {
            providers = [:]
            account.setKey(stored, state: stored == nil ? HostedKeyState.none : .valid)
            onChange?()
        }
        guard let key = stored, refreshing == nil else { return }
        let transport = transport
        refreshing = Task { [weak self] in
            let models = try? await Self.fetchModels(key: key, transport: transport)
            guard let self else { return }
            self.refreshing = nil
            if let models, models != self.listed {
                self.listed = models
                self.onChange?()
            }
        }
    }

    // MARK: Helpers

    private func context(of model: String) -> Int? { listed.first { $0.id == model }?.maxInputTokens }

    /// An Anthropic key: "sk-ant-" and at least 20 more characters, no spaces.
    nonisolated static func looksLikeKey(_ key: String) -> Bool {
        key.hasPrefix("sk-ant-") && key.count >= 27 && !key.contains(where: \.isWhitespace)
    }

    /// Reads the key's model list (also how a key is checked). Throws `HostedKeyError` for a refused key, a plan with no
    /// credit is still a key that works, so it is accepted.
    nonisolated static func fetchModels(key: String, transport: any ClaudeTransport) async throws(HostedKeyError)
    -> [ClaudeWire.ModelInfo] {
        var all: [ClaudeWire.ModelInfo] = []
        var after: String?
        for _ in 0..<5 {
            let path = "/v1/models?limit=100" + (after.map { "&after_id=\($0)" } ?? "")
            let (head, data): (ClaudeResponseHead, Data)
            do { (head, data) = try await transport.send(ClaudeRequest(method: .get, path: path, apiKey: key)) }
            catch { throw HostedKeyError.offline }
            switch head.status {
            case 200: break
            case 401, 403: throw HostedKeyError.rejected
            default: throw HostedKeyError.offline
            }
            guard let page = ClaudeWire.models(from: data) else { throw HostedKeyError.offline }
            all += page.models
            guard page.hasMore, let last = page.lastID else { break }
            after = last
        }
        return all
    }
}
