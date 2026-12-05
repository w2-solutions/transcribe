import CryptoKit
import Foundation
import TranscribeKit

/// One device's sharing connection to a `FakeCloud` (`FakeCloud+Sharing.swift`), behaving as `CloudKitShareTransport`
/// does: the owner's zones in its account's private database, other people's zones through its account's shared
/// database. It counts what it writes, deletes, uploads and downloads, and logs the `desiredKeys` it sends the fake
/// cloud for each fetch (`ShareFetchKeys`; the cloud returns only those keys). That log shows which kinds of fetch a
/// coordinator made (no audio outside an audio download); what the real transport asks is pinned separately
/// (`CloudKitShareTransport.desiredKeys(for:)` and its test).
///
/// Its account hash is the raw account string, as `FakeTransport`'s is, so a device's two fake transports agree. With
/// CloudKit the hash is SHA-256 of the user record name, which equals `SharedZoneID.ownerKey` of that account's zones;
/// here a zone's `ownerKey` is SHA-256 of the account string instead. A test that compares an owner key with an
/// account hash must use `SharedZoneID.ownerKey(ownerName:)` of the account, never `accountHash()` itself.
public actor FakeShareTransport: ShareTransport {
    /// The most saves and deletes one write may carry (the owner writes at most 200 per request; more is
    /// `.tooLarge`, as CloudKit's `limitExceeded`).
    public static let requestLimit = 200

    public struct FetchLog: Sendable, Equatable {
        public var op: FakeCloud.ShareOp
        public var keys: [String]
    }

    public let cloud: FakeCloud
    public let installID: String
    private var account: String?

    public private(set) var writeRequests = 0
    public private(set) var recordsWritten = 0
    public private(set) var recordsDeleted = 0
    public private(set) var uploads = 0
    public private(set) var downloads = 0
    /// The recordings whose shared audio downloaded, in order.
    public private(set) var downloadedRecordingIDs: [UUID] = []
    public private(set) var fetches: [FetchLog] = []
    /// How many times `accountHash()` was asked (with CloudKit it asks iCloud for the user record).
    public private(set) var accountReads = 0
    /// Record-level audio share requests that reached the cloud, by kind.
    public private(set) var audioShareFetches = 0
    public private(set) var audioShareEnsures = 0
    public private(set) var audioShareParticipantSaves = 0
    public private(set) var audioShareDeletes = 0
    public private(set) var audioShareAccepts = 0
    public private(set) var audioShareLeaves = 0
    /// Downloads of `af.` from an owner's `Audio` zone that completed.
    public private(set) var ownerAudioDownloads = 0

    public init(cloud: FakeCloud, account: String? = "account-1", installID: String = "install-1") {
        self.cloud = cloud
        self.account = account
        self.installID = installID
    }

    // MARK: Test controls

    public var signedInAccount: String? { account }
    public func signIn(_ account: String) { self.account = account }
    public func signOut() { account = nil }
    /// Runs inside `accountHash()` before the account is read, so a test can hold a fetch there (or switch account).
    public private(set) var accountReadHook: (@Sendable () async -> Void)?
    public func setAccountReadHook(_ hook: (@Sendable () async -> Void)?) { accountReadHook = hook }
    /// Every `desiredKeys` asked so far, all ops together.
    public var allFetchedKeys: Set<String> { Set(fetches.flatMap(\.keys)) }

    // MARK: ShareTransport

    public func accountHash() async -> String? {
        accountReads += 1
        if let accountReadHook { await accountReadHook() }
        return account
    }

    public func ensureZone(_ zoneName: String) async throws {
        let owner = try reach()
        try await call(.ensureZone, zoneName) { try await $0.ownedEnsureZone(owner: owner, zoneName: zoneName) }
    }

    public func ensureZoneShare(_ zoneName: String) async throws -> ShareStatus {
        let owner = try reach()
        return try await call(.ensureShare, zoneName) { try await $0.ownedEnsureShare(owner: owner, zoneName: zoneName) }
    }

    public func shareStatus(_ zoneName: String) async throws -> ShareStatus? {
        let owner = try reach()
        return try await call(.shareStatus, zoneName) { try await $0.ownedShareStatus(owner: owner, zoneName: zoneName) }
    }

    public func setParticipantsReadOnly(_ zoneName: String) async throws -> ShareStatus {
        let owner = try reach()
        return try await call(.setReadOnly, zoneName) { try await $0.ownedSetReadOnly(owner: owner, zoneName: zoneName) }
    }

    public func systemShareHandle(_ zoneName: String) async throws -> SystemShareHandle? {
        let owner = try reach()
        let has = try await call(.systemHandle, zoneName) { try await $0.ownedHasShare(owner: owner, zoneName: zoneName) }
        return has ? SystemShareHandle(zoneName: zoneName, platformHandle: nil) : nil
    }

    public func fetchOwned(_ zoneName: String, since token: ShareChangeToken?) async throws -> OwnedFetchResult {
        let owner = try reach()
        fetches.append(FetchLog(op: .fetchOwned, keys: ShareFetchKeys.owner))
        return try await call(.fetchOwned, zoneName) {
            try await $0.ownedFetch(owner: owner, zoneName: zoneName, token: token, keys: ShareFetchKeys.owner)
        }
    }

    public func write(_ zoneName: String, saves: [ShareCopyRecord], deletes: [ShareRecordName]) async throws
        -> [ShareRecordName: ShareWriteResult] {
        let owner = try reach()
        writeRequests += 1
        let raw = saves.map { (name: $0.name.name, type: $0.type.rawValue, fields: $0.fields) }
        let results = try await call(.write, zoneName) {
            try await $0.ownedWrite(owner: owner, zoneName: zoneName, saves: raw, deletes: deletes.map(\.name))
        }
        var out: [ShareRecordName: ShareWriteResult] = [:]
        for (name, result) in results {
            guard let parsed = ShareRecordName(name) else { continue }
            out[parsed] = result
            if result == .saved { recordsWritten += 1 }
            if result == .deleted { recordsDeleted += 1 }
        }
        return out
    }

    public func uploadAudio(_ zoneName: String, record: ShareCopyRecord, options: AudioTransferOptions,
                            progress: @escaping @Sendable (Double) -> Void) async throws -> ShareAudioUploadOutcome {
        let owner = try reach()
        guard record.type == .audio else { throw ShareTransportError.other(code: 0) }
        if case .file(let url)? = record.fields[ShareKey.audio], !FileManager.default.fileExists(atPath: url.path) {
            throw ShareTransportError.other(code: 0)
        }
        let outcome = try await call(.uploadAudio, zoneName) {
            try await $0.ownedUploadAudio(owner: owner, zoneName: zoneName, name: record.name.name, fields: record.fields)
        }
        if outcome == .uploaded { uploads += 1 }
        progress(1)
        return outcome
    }

    public func deleteShareZone(_ zoneName: String) async throws {
        let owner = try reach()
        try await call(.deleteZone, zoneName) { try await $0.ownedDeleteZone(owner: owner, zoneName: zoneName) }
    }

    public func listOwnedShareZones() async throws -> [OwnedShareZone] {
        let owner = try reach()
        return try await call(.listZones, "") { try await $0.ownedListZones(owner: owner) }
    }

    public func personExists(_ id: UUID) async throws -> Bool {
        let owner = try reach()
        return try await call(.personExists, "") { try await $0.libraryPersonExists(account: owner, id: id) }
    }

    // MARK: Owner: record-level audio shares

    public func fetchAudioShares(since token: ShareChangeToken?) async throws -> AudioSharesChanges {
        let owner = try reach()
        audioShareFetches += 1
        return try await call(.fetchAudioShares, AudioZoneName.zoneName) {
            try await $0.ownedFetchAudioShares(owner: owner, token: token)
        }
    }

    public func ensureAudioShare(_ recordingID: UUID) async throws -> AudioShareState {
        let owner = try reach()
        audioShareEnsures += 1
        return try await call(.ensureAudioShare, AudioZoneName.zoneName) {
            try await $0.ownedEnsureAudioShare(owner: owner, recordingID: recordingID)
        }
    }

    public func setAudioShareParticipants(_ recordingID: UUID, add: [ShareParticipantIdentity],
                                          remove: [ShareParticipantIdentity]) async throws -> AudioShareState {
        let owner = try reach()
        audioShareParticipantSaves += 1
        return try await call(.setAudioParticipants, AudioZoneName.zoneName) {
            try await $0.ownedSetAudioParticipants(owner: owner, recordingID: recordingID, add: add, remove: remove)
        }
    }

    public func deleteAudioShare(_ recordingID: UUID) async throws {
        let owner = try reach()
        audioShareDeletes += 1
        try await call(.deleteAudioShare, AudioZoneName.zoneName) {
            try await $0.ownedDeleteAudioShare(owner: owner, recordingID: recordingID)
        }
    }

    public func invitation(forLink url: URL) async throws -> ShareInvitation {
        let me = try reachForAccept()
        return try await accepting(.invitation, "") { try await $0.shareInvitation(account: me, url: url) }
    }

    public func accept(_ invitation: ShareInvitation) async throws -> AcceptedShare {
        let me = try reachForAccept()
        guard let owner = invitation.fakeOwnerAccount, let zone = invitation.zone else { throw ShareAcceptError.notAShare }
        return try await accepting(.accept, zone.zoneName) {
            try await $0.shareAccept(account: me, owner: owner, zoneName: zone.zoneName)
        }
    }

    public func fetchSharedDatabase(since token: ShareChangeToken?) async throws -> SharedDatabaseFetchResult {
        let me = try reach()
        return try await call(.fetchSharedDatabase, "") { try await $0.sharedDatabaseChanges(account: me, token: token) }
    }

    public func fetchSharedZone(_ zone: SharedZoneID, since token: ShareChangeToken?) async throws -> SharedZoneFetchResult {
        let me = try reach()
        fetches.append(FetchLog(op: .fetchSharedZone, keys: ShareFetchKeys.recipient))
        return try await call(.fetchSharedZone, zone.zoneName) {
            try await $0.sharedZonePage(account: me, zone: zone, token: token, keys: ShareFetchKeys.recipient)
        }
    }

    public func probeSharedZone(_ zone: SharedZoneID) async -> SharedZoneProbe {
        guard let me = account else { return .unknown }
        let probe = await cloud.sharedProbe(account: me, zone: zone)
        await cloud.currentShareHook?(.probe, zone.zoneName)
        return probe
    }

    public func downloadSharedAudio(_ zone: SharedZoneID, recordingID: UUID, to destination: URL,
                                    options: AudioTransferOptions,
                                    progress: @escaping @Sendable (Double) -> Void) async throws -> SharedAudioDownload {
        let me = try reach()
        fetches.append(FetchLog(op: .downloadAudio, keys: ShareFetchKeys.audioDownload))
        let (data, fields) = try await call(.downloadAudio, zone.zoneName) {
            try await $0.sharedAudio(account: me, zone: zone, recordingID: recordingID)
        }
        let download = SharedAudioDownload(bytes: fields[ShareKey.bytes]?.int ?? -1,
                                           sha256: fields[ShareKey.sha256]?.string ?? "",
                                           format: fields[ShareKey.format]?.string ?? "",
                                           duration: { if case .double(let d)? = fields[ShareKey.duration] { d } else { 0 } }())
        guard Int64(data.count) == download.bytes, Self.sha256(data) == download.sha256 else {
            throw ShareTransportError.corrupt
        }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
        } catch {
            throw ShareTransportError.other(code: (error as NSError).code)
        }
        downloads += 1
        downloadedRecordingIDs.append(recordingID)
        progress(1)
        return download
    }

    public func fetchSharedAudioScalars(_ zone: SharedZoneID, recordingIDs: [UUID]) async throws
        -> [UUID: ShareFetchedRecord] {
        let me = try reach()
        fetches.append(FetchLog(op: .fetchAudioScalars, keys: ShareFetchKeys.recipient))
        return try await call(.fetchAudioScalars, zone.zoneName) {
            try await $0.sharedAudioScalars(account: me, zone: zone, recordingIDs: recordingIDs,
                                            keys: ShareFetchKeys.recipient)
        }
    }

    public func acceptAudioShare(url: URL, owner: SharedZoneID) async throws {
        let me = try reachForAccept()
        audioShareAccepts += 1
        try await accepting(.acceptAudioShare, AudioZoneName.zoneName) {
            try await $0.recipientAcceptAudioShare(account: me, url: url, owner: owner)
        }
    }

    public func downloadAudioFromOwner(_ zone: SharedZoneID, recordingID: UUID, to destination: URL,
                                       options: AudioTransferOptions,
                                       progress: @escaping @Sendable (Double) -> Void) async throws -> SharedAudioDownload {
        let me = try reach()
        let (data, d) = try await call(.downloadOwnerAudio, AudioZoneName.zoneName) {
            try await $0.recipientOwnerAudio(account: me, zone: zone, recordingID: recordingID)
        }
        let download = SharedAudioDownload(bytes: d.bytes, sha256: d.sha256, format: d.format.rawValue, duration: d.duration)
        guard Int64(data.count) == download.bytes, Self.sha256(data) == download.sha256 else {
            throw ShareTransportError.corrupt
        }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
        } catch {
            throw ShareTransportError.other(code: (error as NSError).code)
        }
        ownerAudioDownloads += 1
        progress(1)
        return download
    }

    public func leaveAudioShares(owner: SharedZoneID) async throws {
        let me = try reach()
        audioShareLeaves += 1
        try await call(.leaveAudioShares, AudioZoneName.zoneName) {
            try await $0.recipientLeaveAudioShares(account: me, owner: owner.ownerName)
        }
    }

    public func leaveShare(_ zone: SharedZoneID) async throws {
        let me = try reach()
        try await call(.leave, zone.zoneName) { try await $0.sharedLeave(account: me, zone: zone) }
    }

    @discardableResult
    public func ensureSharedSubscription() async -> Bool {
        guard let me = account else { return false }
        return (try? await call(.subscribe, "") { try await $0.sharedSubscribe(account: me) }) != nil
    }

    // MARK: Helpers

    private func reach() throws -> String {
        guard let account else { throw ShareTransportError.noAccount }
        return account
    }

    private func reachForAccept() throws -> String {
        guard let account else { throw ShareAcceptError.notSignedIn }
        return account
    }

    /// Runs one cloud request, then the cloud's hook. A task cancelled by then throws `.cancelled` (its effect stays,
    /// as with a reply lost to a cancelled operation).
    private func call<T: Sendable>(_ op: FakeCloud.ShareOp, _ zoneName: String,
                                   _ body: (FakeCloud) async throws -> T) async throws -> T {
        if Task.isCancelled { throw ShareTransportError.cancelled }
        let value = try await body(cloud)
        await cloud.currentShareHook?(op, zoneName)
        if Task.isCancelled { throw ShareTransportError.cancelled }
        return value
    }

    /// As `call`, with the cloud's errors mapped the way accepting reports them.
    private func accepting<T: Sendable>(_ op: FakeCloud.ShareOp, _ zoneName: String,
                                        _ body: (FakeCloud) async throws -> T) async throws -> T {
        do {
            return try await call(op, zoneName, body)
        } catch let error as ShareTransportError {
            switch error {
            case .networkUnavailable, .retryable, .cancelled: throw ShareAcceptError.offline
            case .noAccount: throw ShareAcceptError.notSignedIn
            default: throw ShareAcceptError.unavailable
            }
        }
    }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
