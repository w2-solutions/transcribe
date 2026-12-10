import Foundation
import TranscribeCore

/// The scripted `LocalModelSource` (`model-providers.md`, blueprint §5): the models of model servers on this Mac, set
/// by the test, with no network. Each row has a `FakeLanguageProvider` of kind `localServer` whose availability follows
/// the row's status and whose generator names the row's model, so a summary it makes records `localServer` and the
/// model as a real server's would. A test may hand in its own provider for a key (to script replies).
///
/// Every change (`setRows`, `setStatus`, `setOffered`) calls the change handler at once, on the main actor.
@MainActor
public final class FakeLocalModelSource: LocalModelSource {
    public private(set) var rows: [LocalRow]
    public private(set) var offered: [ModelKey]
    /// Every `lookNow` call, in order.
    public private(set) var looks: [ServerKind] = []
    /// The offered models the model list says the user added. As the real source does, each one that is offered becomes
    /// a ready row (at the bottom) and leaves `offered`; one taken out of the set is offered again.
    public var chosenOffered: Set<ModelKey> = [] {
        didSet { if chosenOffered != oldValue { applyChosen(from: oldValue) } }
    }
    /// The typed server addresses added (`addAddress`), in order.
    public private(set) var addresses: [String] = []
    private var providers: [ModelKey: FakeLanguageProvider] = [:]
    private var onChange: (@MainActor () -> Void)?

    public init(rows: [LocalRow] = [], offered: [ModelKey] = [], providers: [ModelKey: FakeLanguageProvider] = [:]) {
        self.rows = rows
        self.offered = offered
        self.providers = providers
        syncProviders()
    }

    /// A fake run's servers (`TRANSCRIBE_LOCAL_SERVERS`, `LaunchConfig.localServers`): every model a row in the order
    /// given, except `mlx_lm.server`'s, which are only offered (D21). Keys are made as the real source makes them (a
    /// bare Ollama name gets `:latest`); a key given twice keeps its first place.
    public convenience init(servers: [FakeLocalServer]) {
        var rows: [LocalRow] = []
        var offered: [ModelKey] = []
        for server in servers {
            for model in server.models {
                let key = ModelKey.local(server.kind, model.name)
                if server.kind == .mlx {
                    if !offered.contains(key) { offered.append(key) }
                } else if !rows.contains(where: { $0.key == key }) {
                    rows.append(LocalRow(key: key, status: model.status, displayName: model.name))
                }
            }
        }
        self.init(rows: rows, offered: offered)
    }

    public func provider(for key: ModelKey) -> (any LanguageProviding)? {
        guard rows.contains(where: { $0.key == key }) else { return nil }
        return providers[key]
    }

    /// The fake provider behind a row, to script its replies or read its requests.
    public func fakeProvider(for key: ModelKey) -> FakeLanguageProvider? { providers[key] }

    public func setOnChange(_ handler: @escaping @MainActor () -> Void) { onChange = handler }

    public func serverKind(of key: ModelKey) -> ServerKind? {
        guard case .local(let server, _) = key,
              rows.contains(where: { $0.key == key }) || offered.contains(key) else { return nil }
        return server
    }

    public func lookNow(_ kind: ServerKind) { looks.append(kind) }

    /// Replaces the rows (a row's provider is kept while its key stays).
    public func setRows(_ rows: [LocalRow]) {
        self.rows = rows
        syncProviders()
        onChange?()
    }

    /// Sets one row's status (and its provider's availability).
    public func setStatus(_ status: RowStatus, of key: ModelKey) {
        guard let i = rows.firstIndex(where: { $0.key == key }) else { return }
        rows[i].status = status
        syncProviders()
        onChange?()
    }

    public func setOffered(_ keys: [ModelKey]) {
        offered = keys
        onChange?()
    }

    private func applyChosen(from old: Set<ModelKey>) {
        for key in offered where chosenOffered.contains(key) && !rows.contains(where: { $0.key == key }) {
            rows.append(LocalRow(key: key, status: .ready, displayName: key.model ?? key.raw))
        }
        offered.removeAll { chosenOffered.contains($0) }
        for key in old.subtracting(chosenOffered) where rows.contains(where: { $0.key == key }) {
            rows.removeAll { $0.key == key }
            if !offered.contains(key) { offered.append(key) }
        }
        syncProviders()
        onChange?()
    }

    /// What a provider says for a row's status.
    public nonisolated static func availability(for status: RowStatus) -> LanguageAvailability {
        switch status {
        case .ready: .available
        case .notRunning: .unavailable(.serverNotRunning)
        case .notDownloaded: .unavailable(.modelNotDownloaded)
        case .notLoaded: .unavailable(.notLoaded)
        case .preparing: .unavailable(.modelNotReady)
        case .aiOff: .unavailable(.appleIntelligenceOff)
        case .unavailable: .unavailable(.notSetUp)
        }
    }

    /// Makes a provider for every row that has none, and sets each row's provider's availability from its status.
    private func syncProviders() {
        for row in rows {
            let provider = providers[row.key] ?? FakeLanguageProvider(
                kind: .localServer, availability: Self.availability(for: row.status),
                generator: ScriptedTextGenerator(contextSize: row.contextSize ?? 8192,
                                                 modelID: row.key.model ?? row.displayName))
            providers[row.key] = provider
            provider.setAvailability(Self.availability(for: row.status))
        }
    }
}

/// Settings' "Add a Server Address…" in a fake run: an address is taken when it is `http` on this Mac's loopback
/// (`localhost`, `127.0.0.1`, `[::1]`), as the real source's check reads it in short; nothing is looked at.
extension FakeLocalModelSource: LocalServerAddressBook {
    public func addAddress(_ typed: String) throws {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), url.scheme?.lowercased() == "http",
              let host = url.host(percentEncoded: false)?.lowercased(),
              ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) else {
            throw LanguageError.unavailable(.addressRefused)
        }
        if !addresses.contains(text) { addresses.append(text) }
    }
}
