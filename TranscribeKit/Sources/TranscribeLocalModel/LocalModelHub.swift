import Foundation
import TranscribeCore

/// The models on the model servers on this Mac (`model-providers.md`, blueprint §5, D20 to D22): the real
/// `LocalModelSource`, built only for a Mac run that is neither fake-engine nor UI-test (`Composition`).
///
/// It watches the three usual addresses on IPv4 (Ollama 11434, LM Studio 1234, and 8080 for llama.cpp or
/// `mlx_lm.server`) and each address the user typed, with one `LocalServerMonitor` and so one loopback client per
/// address. Every model a server lists that may be used (D21) becomes a row, in the order the models were found; the
/// rows' keys carry the server's kind, never the address (D4), so a port change or one failed look never makes a
/// second row:
/// - the kind of 11434 and 1234 is fixed by the port; that of 8080 and of a typed address is told by the first look
///   that can, then remembered per address in `memory` (saved by the app in `settings.serverKinds`);
/// - a model whose server stops answering keeps its row, read "Server not running", for as long as the hub lives
///   (`known` carries them over a relaunch); a running server that no longer lists a model drops its row. Until its
///   address has been looked at once, and while its server answers but its models can't be told, the row is
///   `preparing` instead;
/// - `mlx_lm.server` lists every model in its cache, so its models are only offered (`offered`), and become rows once
///   the user chose them (`chosenOffered`);
/// - when two addresses list the same key (two servers of one kind, accepted in D22), the first ready one serves it.
///
/// Every request goes to this Mac's loopback only (`LoopbackEndpoint`, `LoopbackHTTPClient`). Nothing here logs an
/// address or a model's name.
@MainActor
public final class LocalModelHub: LocalModelSource {
    /// A usual address: a port on `127.0.0.1`, with the kind it fixes (nil for 8080, D22).
    public struct UsualPort: Sendable, Equatable {
        public var port: Int
        public var kind: ServerKind?
        public init(port: Int, kind: ServerKind?) { self.port = port; self.kind = kind }
    }

    /// Ollama, LM Studio, and 8080 for llama.cpp or `mlx_lm.server` (D20, D22).
    public static let usualPorts = [UsualPort(port: 11_434, kind: .ollama), UsualPort(port: 1_234, kind: .lmstudio),
                                    UsualPort(port: 8_080, kind: nil)]

    /// What the hub keeps per Mac between launches (never synced): the addresses the user typed
    /// (`settings.localServerAddresses`) and the kind found at each address (`settings.serverKinds`, keyed by
    /// `addressID`).
    public struct Memory: Sendable, Equatable {
        public var addresses: [String]
        public var kinds: [String: String]
        public init(addresses: [String] = [], kinds: [String: String] = [:]) {
            self.addresses = addresses; self.kinds = kinds
        }
    }

    private struct Entry {
        let id: String
        let monitor: LocalServerMonitor
        /// The address as the user typed it; nil for a usual one.
        let typed: String?
        /// The port fixes the kind, so it is not remembered.
        let fixedByPort: Bool
    }

    public private(set) var rows: [LocalRow] = []
    public private(set) var offered: [ModelKey] = []
    public private(set) var memory: Memory
    /// Typed addresses that are not on this Mac's loopback: never looked at (`addressStatus` reads `addressRefused`).
    public private(set) var refusedAddresses: [String] = []
    /// Models offered (`mlx_lm.server`) that the user chose: they are rows from then on.
    public var chosenOffered: Set<ModelKey> = [] {
        didSet { if chosenOffered != oldValue { recompute() } }
    }

    private var entries: [Entry] = []
    /// Every key in the order it was first found (`known` first).
    private var found: [ModelKey] = []
    /// The address that last listed each key (or that a `known` key belongs to).
    private var seen: [ModelKey: String] = [:]
    /// One provider per model and address, kept so that what requests taught about a model stays.
    private var providers: [String: LocalModelProvider] = [:]
    private var onChange: (@MainActor () -> Void)?
    private let onMemoryChange: @MainActor (Memory) -> Void
    private let pace: LocalServerMonitor.Pace
    private let typedPace: LocalServerMonitor.Pace
    private let polls: Bool
    private let observerID = UUID()

    /// - Parameters:
    ///   - memory: the typed addresses and remembered kinds, as saved.
    ///   - known: this Mac's local rows as last reported (its stored `DeviceReport`): each keeps its place, reads
    ///     `preparing` until its server's first look ends and "Server not running" after it if nothing answers, so a
    ///     server that is not running at launch still has rows (D23's "Open Ollama" needs one).
    ///   - onMemoryChange: called when a typed address is added or removed, or a kind is learnt; the app saves it.
    public convenience init(memory: Memory = Memory(), known: [ModelKey] = [],
                            onMemoryChange: @escaping @MainActor (Memory) -> Void = { _ in }) {
        self.init(memory: memory, known: known, usualPorts: Self.usualPorts, onMemoryChange: onMemoryChange)
    }

    /// Tests pass their own ports (never the real ones), short paces, or `polls: false` and `lookAll()`.
    init(memory: Memory = Memory(), known: [ModelKey] = [], usualPorts: [UsualPort],
         pace: LocalServerMonitor.Pace = .usual, typedPace: LocalServerMonitor.Pace = .typed, polls: Bool = true,
         onMemoryChange: @escaping @MainActor (Memory) -> Void = { _ in }) {
        self.memory = memory
        self.onMemoryChange = onMemoryChange
        self.pace = pace
        self.typedPace = typedPace
        self.polls = polls
        for usual in usualPorts {
            let endpoint = LoopbackEndpoint(host: .ipv4, port: usual.port)
            let id = Self.addressID(endpoint)
            let rule: KindRule = usual.kind.map(KindRule.known)
                ?? memory.kinds[id].flatMap(ServerKind.init(rawValue:)).map(KindRule.known) ?? .llamaCppOrMLX
            addEntry(id: id, endpoint: endpoint, rule: rule, typed: nil, fixedByPort: usual.kind != nil)
        }
        for typed in memory.addresses { addTyped(typed) }
        for key in known { adoptKnown(key) }
        recompute()
    }

    /// The id of an address: what a request connects to (`localhost` is `127.0.0.1`).
    nonisolated static func addressID(_ endpoint: LoopbackEndpoint) -> String {
        endpoint.url(path: "").absoluteString
    }

    // MARK: LocalModelSource

    public func setOnChange(_ handler: @escaping @MainActor () -> Void) { onChange = handler }

    public func provider(for key: ModelKey) -> (any LanguageProviding)? {
        guard case .local(let kind, let model) = key else { return nil }
        let candidates = entries.filter { $0.monitor.kind == kind || seen[key] == $0.id }
        let pick = candidates.first { LocalModelStatus($0.monitor.snapshot, model: model).isReady }
            ?? candidates.first { $0.id == seen[key] }
            ?? candidates.first
        guard let pick else { return nil }
        let cacheKey = "\(pick.id)|\(model)"
        // A provider made on a monitor that has gone (its address removed, then added again) would answer from that
        // monitor's last look for good.
        if let provider = providers[cacheKey], provider.monitor === pick.monitor { return provider }
        let provider = LocalModelProvider(monitor: pick.monitor, model: model)
        providers[cacheKey] = provider
        return provider
    }

    public func serverKind(of key: ModelKey) -> ServerKind? {
        guard case .local(let kind, _) = key,
              seen[key] != nil || rows.contains(where: { $0.key == key }) || offered.contains(key) else { return nil }
        return kind
    }

    /// Looks at every address of that kind now, and at the addresses whose kind is not known yet (after its app was
    /// opened, D23).
    public func lookNow(_ kind: ServerKind) {
        for entry in entries where entry.monitor.kind == kind || entry.monitor.kind == nil {
            entry.monitor.lookNow()
        }
    }

    // MARK: Typed addresses

    /// Watches a typed address from now on. Throws `LanguageError.unavailable(.addressRefused)` for an address that is
    /// not this Mac's loopback (`LoopbackEndpoint`): nothing is ever sent there. An address already watched (a usual
    /// one, or the same address written another way) adds nothing.
    public func addAddress(_ typed: String) throws {
        guard let endpoint = LoopbackEndpoint(typed) else { throw LanguageError.unavailable(.addressRefused) }
        guard !entries.contains(where: { $0.id == Self.addressID(endpoint) }) else { return }
        memory.addresses.append(typed)
        addTyped(typed)
        onMemoryChange(memory)
        recompute()
    }

    /// Stops watching a typed address. Its remembered kind is kept, so adding it again makes no second row.
    public func removeAddress(_ typed: String) {
        guard memory.addresses.contains(typed) else { return }
        memory.addresses.removeAll { $0 == typed }
        refusedAddresses.removeAll { $0 == typed }
        if let i = entries.firstIndex(where: { $0.typed == typed }) {
            let id = entries[i].id
            entries[i].monitor.stop()
            entries[i].monitor.removeObserver(observerID)
            entries.remove(at: i)
            // Its models' providers go with it, so the stopped monitor is freed and never serves again.
            providers = providers.filter { !$0.key.hasPrefix("\(id)|") }
        }
        onMemoryChange(memory)
        recompute()
    }

    /// What a typed address is now: `addressRefused` when it is not on this Mac, `serverNotRunning` while nothing
    /// that answers is a model server there, `available` once one is.
    public func addressStatus(_ typed: String) -> LanguageAvailability {
        guard let endpoint = LoopbackEndpoint(typed) else { return .unavailable(.addressRefused) }
        guard let entry = entries.first(where: { $0.id == Self.addressID(endpoint) }) else {
            return .unavailable(.notSetUp)
        }
        return entry.monitor.snapshot.state == .running ? .available : .unavailable(.serverNotRunning)
    }

    // MARK: Tests

    /// Looks at every address once and rebuilds the rows (tests that do not poll).
    func lookAll() async {
        for entry in entries { await entry.monitor.look() }
        recompute()
    }

    /// The monitor of an address, by its id (tests).
    func monitor(_ id: String) -> LocalServerMonitor? { entries.first { $0.id == id }?.monitor }
    var monitorCount: Int { entries.count }

    // MARK: Building the rows

    private func addTyped(_ typed: String) {
        guard let endpoint = LoopbackEndpoint(typed) else {
            if !refusedAddresses.contains(typed) { refusedAddresses.append(typed) }
            return
        }
        let id = Self.addressID(endpoint)
        guard !entries.contains(where: { $0.id == id }) else { return }
        let rule = memory.kinds[id].flatMap(ServerKind.init(rawValue:)).map(KindRule.known) ?? .typed
        addEntry(id: id, endpoint: endpoint, rule: rule, typed: typed, fixedByPort: false)
    }

    private func addEntry(id: String, endpoint: LoopbackEndpoint, rule: KindRule, typed: String?, fixedByPort: Bool) {
        let monitor = LocalServerMonitor(endpoint: endpoint, rule: rule, pace: typed == nil ? pace : typedPace,
                                         polls: polls)
        monitor.addObserver(observerID) { [weak self] in
            Task { @MainActor in self?.recompute() }
        }
        entries.append(Entry(id: id, monitor: monitor, typed: typed, fixedByPort: fixedByPort))
    }

    /// A key reported before this launch: it belongs to the first address of its kind, or to one whose kind is not
    /// known yet and could be it (8080 for llama.cpp and `mlx_lm.server`, a typed address for any).
    private func adoptKnown(_ key: ModelKey) {
        guard case .local(let kind, _) = key, seen[key] == nil else { return }
        let entry = entries.first { $0.monitor.kind == kind } ?? entries.first { entry in
            switch entry.monitor.rule {
            case .known: false
            case .llamaCppOrMLX: kind == .llamacpp || kind == .mlx
            case .typed: true
            }
        }
        guard let entry else { return }
        seen[key] = entry.id
        if !found.contains(key) { found.append(key) }
    }

    /// Builds `rows` and `offered` from every monitor's last look, learns kinds, and tells the change handler when
    /// either changed.
    private func recompute() {
        var best: [ModelKey: (row: LocalRow, rank: Int)] = [:]
        var listedBy: [ModelKey: String] = [:]
        var offeredNow: [ModelKey] = []
        var memoryChanged = false

        func consider(_ key: ModelKey, _ status: RowStatus, _ facts: ModelFacts?, by id: String) {
            let rank = switch status { case .ready: 0; case .notLoaded: 1; default: 2 }
            // Monitors are walked in order, so of two equal ones the first serves the key.
            if best[key].map({ rank < $0.rank }) ?? true {
                best[key] = (LocalRow(key: key, status: status, displayName: facts?.name ?? key.model ?? key.raw,
                                      contextSize: facts?.context, supportsTools: facts?.tools), rank)
            }
            if !found.contains(key) { found.append(key) }
        }

        for entry in entries {
            let snapshot = entry.monitor.snapshot
            if !entry.fixedByPort, let kind = entry.monitor.kind, memory.kinds[entry.id] != kind.rawValue {
                memory.kinds[entry.id] = kind.rawValue
                memoryChanged = true
            }
            guard snapshot.state == .running, let kind = entry.monitor.kind else { continue }
            for facts in snapshot.models {
                let key = ModelKey.local(kind, facts.name)
                if listedBy[key] == nil { listedBy[key] = entry.id }
                consider(key, facts.loaded == false ? .notLoaded : .ready, facts, by: entry.id)
            }
            for name in snapshot.offered {
                let key = ModelKey.local(kind, name)
                if chosenOffered.contains(key) {
                    if listedBy[key] == nil { listedBy[key] = entry.id }
                    consider(key, .ready, ModelFacts(name: name, context: snapshot.offeredContext[name]), by: entry.id)
                } else if !offeredNow.contains(key) {
                    offeredNow.append(key)
                }
            }
        }
        // A key whose address does not answer now keeps its row as "Server not running"; one that a running server
        // no longer lists, and no other address lists, is gone. Until its address has been looked at once (`known`
        // rows at launch), or while its server answers but its models could not be told this time (`unverified`), it
        // is `preparing`: not ready, and never read as a server that isn't running, so no job passes it over for that
        // and its app is not opened for nothing (D23).
        var states: [String: (state: ServerSnapshot.State, looked: Bool)] = [:]
        for entry in entries { states[entry.id] = (entry.monitor.snapshot.state, entry.monitor.hasLooked) }
        var nextSeen = listedBy
        for (key, id) in seen where listedBy[key] == nil {
            guard let at = states[id], at.state != .running else { continue }
            nextSeen[key] = id
            consider(key, !at.looked || at.state == .unverified ? .preparing : .notRunning, nil, by: id)
        }
        seen = nextSeen

        let nextRows = found.compactMap { best[$0]?.row }
        let changed = nextRows != rows || offeredNow != offered
        rows = nextRows
        offered = offeredNow
        if memoryChanged { onMemoryChange(memory) }
        if changed { onChange?() }
    }
}

/// Settings' "Add a Server Address…" (the Mac only) adds through `addAddress`.
extension LocalModelHub: LocalServerAddressBook {}
