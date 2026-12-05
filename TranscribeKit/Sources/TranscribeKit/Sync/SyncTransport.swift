import Foundation

/// The sync core's view of the server (§8.3). `CloudKitTransport` (TranscribeCloudKit) wraps `CKSyncEngine`;
/// `FakeTransport` (TranscribeFakes) runs over an in-memory `FakeCloud`. Nothing in `Sync/` imports CloudKit.
///
/// Events arrive on `events`, in order, and the coordinator handles them one at a time. After handling each event
/// (its writes saved) the coordinator calls `eventHandled()`, so a transport can wait for that before it moves on,
/// as `CKSyncEngine` awaits its delegate's `handleEvent`.
public protocol SyncTransport: AnyObject, Sendable {
    var events: AsyncStream<SyncEvent> { get }
    /// `provider` is called for each pending save when a batch is built; nil = skip (entity gone / not syncable).
    func start(state: Data?, provider: @escaping @MainActor @Sendable (SyncRecordID) -> SyncRecord?) async
    func stop() async
    func enqueue(saves: [SyncRecordID], deletes: [SyncRecordID]) async
    func ensureZone() async
    func deleteZone() async throws
    func fetchChanges() async throws
    func sendChanges() async throws
    func accountHash() async -> String?          // nil = no account / restricted
    /// A one-off fetch of every `type` record the zone holds, from no change token, delivered as `.fetched` events
    /// (modifications only) like any fetch. Read-only: the engine's state, its pending changes and every stored change
    /// token stay as they were, and it sends no `.stateUpdate` or `.fetchFinished`. Throws (a `SyncTransportError`)
    /// unless every page was read and delivered. For records an older build skipped (`dictationWordsReplayed`).
    func refetchAll(_ type: SyncRecordType) async throws
    /// A one-off read of only `keys` of the records `ids`, by id, straight from the server (never through the engine),
    /// returned to the caller and never delivered as an event. Each returned record holds only `keys` (a key the record
    /// lacks reads as its absent value) and no system fields. Records the server no longer has are left out (the next
    /// fetch reports their delete). Read-only: the engine's state, its pending changes and every stored change token
    /// stay as they were. Throws (a `SyncTransportError`) unless every batch was read. For fields an older build
    /// skipped on records it fetched (the V8 late-upgrade backfill, `RecordingFieldsBackfill`).
    func fetchFields(_ ids: [SyncRecordID], keys: [String]) async throws -> [SyncRecord]
    /// The coordinator has finished (and saved) the oldest event it was given. Default: nothing to wait for.
    func eventHandled() async
}

public extension SyncTransport {
    func eventHandled() async {}
}

public enum SyncEvent: Sendable {
    case stateUpdate(Data)
    case accountChange(AccountChange)            // .signIn(hash), .signOut, .switchAccounts(hash)
    case fetched(modifications: [SyncRecord], deletions: [SyncRecordID])
    case fetchFinished
    case sent(saved: [SyncRecord], deleted: [SyncRecordID], failures: [SendFailure])
    case zoneDeleted(ZoneDeletionReason)         // .deleted, .purged, .encryptedDataReset
    /// The engine saw these share zones (`Share-<person id>`) of the private database change: the share owner reads
    /// their participants sooner (`ShareOwnerCoordinator.shareZonesChanged`).
    case shareZonesChanged([String])
}

public enum SendFailure: Sendable, Equatable {
    case serverRecordChanged(SyncRecord)         // the server copy, with its system fields
    case unknownItem(SyncRecordID)
    case zoneNotFound(SyncRecordID)
    case quotaExceeded(SyncRecordID)
    case retryable(SyncRecordID)
    case permanent(SyncRecordID, String)

    public var recordID: SyncRecordID {
        switch self {
        case .serverRecordChanged(let r): r.id
        case .unknownItem(let id), .zoneNotFound(let id), .quotaExceeded(let id), .retryable(let id), .permanent(let id, _): id
        }
    }
}

public enum SyncTransportError: Error, Sendable, Equatable {
    case networkUnavailable
    case notStarted
    case noAccount
    /// `refetchAll` or `fetchFields` could not read every page, batch or record (the transport logs why).
    case incomplete
}
