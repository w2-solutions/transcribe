import Foundation
import TranscribeKit

/// One device's connection to a `FakeCloud`, behaving like `CKSyncEngine` as the sync core uses it (§8.3):
/// a pending list of saves and deletes kept in its serialised state, batches of at most 250 records built through the
/// coordinator's provider, a change token, and events delivered in order. Each event waits until the coordinator has
/// handled it (`eventHandled()`), as `CKSyncEngine` awaits its delegate.
public actor FakeTransport: SyncTransport {
    public nonisolated let events: AsyncStream<SyncEvent>
    private let continuation: AsyncStream<SyncEvent>.Continuation
    public let cloud: FakeCloud

    private var account: String?
    private var started = false
    private var provider: (@MainActor @Sendable (SyncRecordID) -> SyncRecord?)?
    private var token: FakeToken?
    private var pendingSaves: [SyncRecordID] = []
    private var pendingDeletes: [SyncRecordID] = []
    /// One entry per event yielded and not yet handled; nil for events nobody waits on.
    private var ackWaiters: [CheckedContinuation<Void, Never>?] = []
    /// Records per fetched event (the real engine also delivers a large fetch in several events).
    public var fetchPageSize = 400
    public private(set) var fetchCount = 0
    public private(set) var sendCount = 0
    public private(set) var refetchCount = 0
    /// Record types a fetch skips, records and deletions alike, while its token moves past them: a build that does
    /// not know them (its codec decodes them as nothing).
    private var droppedTypes: Set<SyncRecordType> = []
    /// Fields a fetch leaves out of every record it delivers (a fetched modification or a conflict's server copy): a
    /// build that does not know them (its codec decodes only the fields it knows), such as 0.4.3 and the V8 `summary`.
    private var droppedFields: Set<String> = []
    private var refetchFails = false
    private var refetchFailsFor: SyncRecordType?
    public private(set) var fetchFieldsCount = 0
    /// How many ids each `fetchFields` call asked for, in order.
    public private(set) var fetchFieldsAsked: [Int] = []
    /// How many ids each batch of every `fetchFields` call read, in order (batches of 200).
    public private(set) var fetchFieldsBatches: [Int] = []
    private var fetchFieldsFails = false
    private var fetchFieldsHook: (@MainActor @Sendable () async -> Void)?
    private var fetchFails = false
    private var fetchHook: (@MainActor @Sendable () async -> Void)?
    private var sendHook: (@MainActor @Sendable () async -> Void)?
    private var pageHook: (@MainActor @Sendable (Int) async -> Void)?
    /// How often one `sendChanges` tries a record. 3 by default; 1 behaves like `CKSyncEngine`, which does not send a
    /// record queued again after a merged conflict until a later send.
    public private(set) var maxAttemptsPerSend = 3

    struct EngineState: Codable {
        var token: FakeToken?
        var saves: [String]
        var deletes: [String]
    }

    public init(cloud: FakeCloud, account: String? = "account-1") {
        self.cloud = cloud
        self.account = account
        (events, continuation) = AsyncStream<SyncEvent>.makeStream()
    }

    // MARK: Test controls

    public var signedInAccount: String? { account }
    public var pendingCount: Int { pendingSaves.count + pendingDeletes.count }
    public var isStarted: Bool { started }
    public func setMaxAttemptsPerSend(_ n: Int) { maxAttemptsPerSend = max(1, n) }
    /// Fetches behave like an older build that does not know `types` (see `droppedTypes`).
    public func dropRecordTypes(_ types: Set<SyncRecordType>) { droppedTypes = types }
    /// Fetches and conflicts deliver records without `fields` (see `droppedFields`); an empty set stops it.
    public func dropFields(_ fields: Set<String>) { droppedFields = fields }
    /// The next `refetchAll` fails before it reads anything.
    public func failNextRefetch() { refetchFails = true }
    /// The next `refetchAll` of `type` fails before it reads anything; refetches of other types go through.
    public func failNextRefetch(of type: SyncRecordType) { refetchFailsFor = type }
    /// The next `fetchFields` fails before it reads anything.
    public func failNextFetchFields() { fetchFieldsFails = true }
    /// Runs once, inside the next `fetchFields`, after it read the server and before it returns.
    public func setFetchFieldsHook(_ hook: (@MainActor @Sendable () async -> Void)?) { fetchFieldsHook = hook }
    /// The next `fetchChanges` fails (no network) before it reads anything.
    public func failNextFetch() { fetchFails = true }
    /// Runs once, inside the next `fetchChanges`, before it reads the server (work that lands while a fetch is in
    /// flight, such as a local send during the Mac's check round).
    public func setFetchHook(_ hook: (@MainActor @Sendable () async -> Void)?) { fetchHook = hook }
    /// Runs once, inside the next `sendChanges` that has records to send, before they reach the server (a local edit
    /// made while a send is in flight).
    public func setSendHook(_ hook: (@MainActor @Sendable () async -> Void)?) { sendHook = hook }
    /// Runs inside every `fetchChanges` after each page of modifications was handled and before the next page (or the
    /// deletions and the end of the fetch) is delivered, with the page's index from 0, until set to nil: work that
    /// lands between two pages of one fetch, such as the summary jobs between a recording and its speakers.
    public func setPageHook(_ hook: (@MainActor @Sendable (Int) async -> Void)?) { pageHook = hook }

    public func signOut() async {
        account = nil
        await deliver(.accountChange(.signOut))
    }

    public func signIn(_ hash: String) async {
        let previous = account
        account = hash
        await deliver(.accountChange(previous == nil ? .signIn(hash) : .switchAccounts(hash)))
    }

    // MARK: SyncTransport

    public func start(state: Data?, provider: @escaping @MainActor @Sendable (SyncRecordID) -> SyncRecord?) async {
        self.provider = provider
        let decoded = state.flatMap { try? JSONDecoder().decode(EngineState.self, from: $0) }
        token = decoded?.token
        pendingSaves = (decoded?.saves ?? []).compactMap(SyncRecordID.init(recordName:))
        pendingDeletes = (decoded?.deletes ?? []).compactMap(SyncRecordID.init(recordName:))
        started = true
    }

    public func stop() async {
        started = false
    }

    public func enqueue(saves: [SyncRecordID], deletes: [SyncRecordID]) async {
        guard started else { return }
        for id in saves {
            pendingDeletes.removeAll { $0 == id }
            if !pendingSaves.contains(id) { pendingSaves.append(id) }
        }
        for id in deletes {
            pendingSaves.removeAll { $0 == id }
            if !pendingDeletes.contains(id) { pendingDeletes.append(id) }
        }
        post(.stateUpdate(serialized()))
    }

    public func ensureZone() async {
        guard let account else { return }
        await cloud.ensureZone(account: account)
    }

    public func deleteZone() async throws {
        guard let account else { throw SyncTransportError.noAccount }
        try await cloud.deleteZone(account: account)
        token = nil
        pendingSaves = []
        pendingDeletes = []
    }

    public func fetchChanges() async throws {
        guard started else { throw SyncTransportError.notStarted }
        guard let account else { throw SyncTransportError.noAccount }
        fetchCount += 1
        if fetchFails {
            fetchFails = false
            throw SyncTransportError.networkUnavailable
        }
        if let hook = fetchHook {
            fetchHook = nil
            await hook()
            guard started else { throw SyncTransportError.notStarted }
        }
        switch try await cloud.fetch(account: account, token: token) {
        case .zoneDeleted(let reason):
            token = nil
            pendingSaves = []
            pendingDeletes = []
            await deliver(.zoneDeleted(reason))
        case .changes(let allMods, let allDels, let newToken):
            let mods = allMods.filter { !droppedTypes.contains($0.id.type) }.map(stripped)
            let dels = allDels.filter { !droppedTypes.contains($0.type) }
            var start = 0
            while start < mods.count {
                let page = Array(mods[start..<min(start + fetchPageSize, mods.count)])
                await deliver(.fetched(modifications: page, deletions: []))
                guard started else { return }
                if let pageHook {
                    await pageHook(start / max(1, fetchPageSize))
                    guard started else { return }
                }
                start += fetchPageSize
            }
            if !dels.isEmpty { await deliver(.fetched(modifications: [], deletions: dels)) }
            guard started else { return }
            token = newToken
            await deliver(.stateUpdate(serialized()))
            await deliver(.fetchFinished)
        }
    }

    public func refetchAll(_ type: SyncRecordType) async throws {
        guard started else { throw SyncTransportError.notStarted }
        guard let account else { throw SyncTransportError.noAccount }
        refetchCount += 1
        if refetchFails || refetchFailsFor == type {
            if refetchFails { refetchFails = false } else { refetchFailsFor = nil }
            throw SyncTransportError.networkUnavailable
        }
        // From no token the fake lists what the zone holds now; it reports a deleted zone only against a token.
        guard case .changes(let all, _, _) = try await cloud.fetch(account: account, token: nil) else { return }
        let mods = all.filter { $0.id.type == type }.map(stripped)
        var start = 0
        while start < mods.count {
            await deliver(.fetched(modifications: Array(mods[start..<min(start + fetchPageSize, mods.count)]), deletions: []))
            guard started else { throw SyncTransportError.notStarted }
            start += fetchPageSize
        }
    }

    /// `SyncTransport.fetchFields`: the server's current copies of `ids`, holding only `keys` (less `droppedFields`, so
    /// a read that does not return a key can be tested), without system fields. Nothing else moves: no token, no
    /// pending change, no event. `fetchFieldsHook` runs after the read and before the result returns (a full fetch
    /// that lands between the backfill's read and its apply).
    public func fetchFields(_ ids: [SyncRecordID], keys: [String]) async throws -> [SyncRecord] {
        guard started else { throw SyncTransportError.notStarted }
        guard let account else { throw SyncTransportError.noAccount }
        fetchFieldsCount += 1
        fetchFieldsAsked.append(ids.count)
        if fetchFieldsFails {
            fetchFieldsFails = false
            throw SyncTransportError.incomplete
        }
        let wanted = Set(keys).subtracting(droppedFields)
        var out: [SyncRecord] = []
        var start = 0
        while start < ids.count {   // batches of 200, as `CloudKitTransport`
            let batch = ids[start..<min(start + 200, ids.count)]
            fetchFieldsBatches.append(batch.count)
            for record in try await cloud.records(account: account, names: batch.map(\.recordName)) {
                out.append(SyncRecord(id: record.id, fields: record.fields.filter { wanted.contains($0.key) }))
            }
            start += 200
        }
        if let hook = fetchFieldsHook {
            fetchFieldsHook = nil
            await hook()
        }
        guard started else { throw SyncTransportError.notStarted }
        return out
    }

    public func sendChanges() async throws {
        guard started else { throw SyncTransportError.notStarted }
        guard let account else { throw SyncTransportError.noAccount }
        sendCount += 1
        // Keep sending while changes are pending (a record queued again after a merge goes out in a later batch of the
        // same send), but try one record at most `maxAttemptsPerSend` times per call.
        var batches = 0
        var attempts: [SyncRecordID: Int] = [:]
        while started, batches < 40 {
            var deletes: [SyncRecordID] = []
            for id in pendingDeletes where deletes.count < FakeCloud.batchLimit && attempts[id, default: 0] < maxAttemptsPerSend { deletes.append(id) }
            let room = FakeCloud.batchLimit - deletes.count
            var saveIDs: [SyncRecordID] = []
            for id in pendingSaves where saveIDs.count < room && attempts[id, default: 0] < maxAttemptsPerSend { saveIDs.append(id) }
            guard !deletes.isEmpty || !saveIDs.isEmpty else { break }
            batches += 1
            var saves: [SyncRecord] = []
            for id in saveIDs {
                attempts[id, default: 0] += 1
                if let provider, let record = await provider(id) {
                    saves.append(record)
                } else {
                    pendingSaves.removeAll { $0 == id }   // nil = skip: gone or not syncable
                }
            }
            for id in deletes { attempts[id, default: 0] += 1 }
            guard !saves.isEmpty || !deletes.isEmpty else { continue }
            if let hook = sendHook {
                sendHook = nil
                await hook()
            }
            var result = try await cloud.modify(account: account, saves: saves, deletes: deletes)
            if !droppedFields.isEmpty {
                result.failures = result.failures.map { failure in
                    if case .serverRecordChanged(let server) = failure { return .serverRecordChanged(stripped(server)) }
                    return failure
                }
            }
            let sentSaves = Set(saves.map(\.id)), sentDeletes = Set(deletes)
            var keep: Set<SyncRecordID> = []
            for failure in result.failures {
                switch failure {
                case .retryable(let id), .quotaExceeded(let id): keep.insert(id)
                default: break
                }
            }
            // Handled records leave the pending list unless they failed in a way the engine retries; the coordinator
            // queues them again if it needs to (after a merge, for example).
            pendingSaves.removeAll { sentSaves.contains($0) && !keep.contains($0) }
            pendingDeletes.removeAll { sentDeletes.contains($0) && !keep.contains($0) }
            await deliver(.sent(saved: result.saved, deleted: result.deleted, failures: result.failures))
            await deliver(.stateUpdate(serialized()))
            if result.failures.contains(where: { if case .zoneNotFound = $0 { true } else { false } }) { break }
        }
    }

    public func accountHash() async -> String? { account }

    public func eventHandled() async {
        guard !ackWaiters.isEmpty else { return }
        ackWaiters.removeFirst()?.resume()
    }

    /// A record as a build that does not know `droppedFields` decodes it.
    private func stripped(_ record: SyncRecord) -> SyncRecord {
        guard !droppedFields.isEmpty else { return record }
        var out = record
        for name in droppedFields { out.fields.removeValue(forKey: name) }
        return out
    }

    // MARK: Delivery

    /// Yields an event and waits until the coordinator has handled it.
    private func deliver(_ event: SyncEvent) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            ackWaiters.append(c)
            continuation.yield(event)
        }
    }

    /// Yields an event without waiting (used from inside the coordinator's own handling, where waiting would deadlock).
    private func post(_ event: SyncEvent) {
        ackWaiters.append(nil)
        continuation.yield(event)
    }

    private func serialized() -> Data {
        let state = EngineState(token: token, saves: pendingSaves.map(\.recordName), deletes: pendingDeletes.map(\.recordName))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(state)) ?? Data()
    }
}
