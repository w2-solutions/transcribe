import CloudKit
import CryptoKit
import Foundation
import os
import TranscribeKit

/// The real `ShareTransport` (`sharing.md` "Decisions: transport, pushes, wiring"): share zones `Share-<UUID>` in the
/// owner's private database of `iCloud.ai.w2solutions.transcribe`, read by participants through their shared database.
///
/// - Hand-written operations only, never `CKSyncEngine`: zone saves and deletes, `.changedKeys` record saves with no
///   system fields, create-only audio uploads, change fetches and record fetches always with `desiredKeys`
///   (`ShareFetchKeys`), database changes, share metadata and accepting. So no engine ever fetches a share zone, and
///   no fetch outside `downloadSharedAudio` asks for `audio`.
/// - Each request carries a `CKOperationGroup` with a fixed name (`share-zone`, `share-write`, `share-audio-upload`,
///   `share-owned-fetch`, `shared-db`, `shared-zone`, `shared-audio`, `share-accept`, `share-leave`, `share-probe`,
///   and for record-level audio shares `audio-share` and `audio-share-accept`; `CloudKitShareTransport+Audio.swift`)
///   and a configuration: `.userInitiated` on any network for metadata, accepting and Download Now; automatic audio at
///   `.utility` and only on networks `AudioTransferOptions` allow.
/// - Without the container entitlement (a Mac build signed to run locally, `swift test`) every call reads as no
///   account (`.noAccount`, accepting `.notSignedIn`) and nothing touches CloudKit.
/// - Nothing here depends on `CKSyncEngine` reporting a `Library` zone deletion: a share zone that is gone is a
///   `zoneNotFound` on the request that meets it, the shared database's own feed reports zone deletions with their
///   reason (deleted, purged, encrypted data reset), and the owner's by-id `personExists` check reads the `Library`
///   zone directly (`sharing.md`, the M05 carry-over).
/// - Logs (category `cloudkit`, public): zone names, record names, counts, sizes rounded to 0.1 MB, times and CKError
///   codes; the owner of a shared zone as `owner#<8 hex>`. Never titles, names, share links, participants,
///   `contentHash`, `writer` or a sha256.
public actor CloudKitShareTransport: ShareTransport {
    public nonisolated let identifier: String
    public nonisolated let codec: CKShareCodec
    /// The `Library` zone (`personExists`).
    public nonisolated let libraryZoneID: CKRecordZone.ID

    static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "cloudkit")
    private var container: CKContainer?
    private var noEntitlement = false

    public init(containerIdentifier: String = CloudKitTransport.containerIdentifier, codec: CKShareCodec = CKShareCodec(),
                libraryZoneID: CKRecordZone.ID = CKRecordCodec.zoneID) {
        identifier = containerIdentifier
        self.codec = codec
        self.libraryZoneID = libraryZoneID
    }

    // MARK: Account

    /// nil unless the account is available and its user record id can be read now. There is no fallback to a hash
    /// cached earlier (the `Library` transport's is written only while sync runs, and receiving needs no sync switch):
    /// a cached hash can belong to an account signed out since, and sharing state is scoped by it. nil reads as
    /// signed out, which fetches nothing and removes nothing; the next fetch asks again.
    public func accountHash() async -> String? {
        guard let container = try? openContainer() else { return nil }
        let available = (try? await container.accountStatus()) == .available
        let id = available ? try? await container.userRecordID() : nil
        return Self.accountHash(available: available, userRecordID: id)
    }

    static func accountHash(available: Bool, userRecordID: CKRecord.ID?) -> String? {
        guard available, let userRecordID else { return nil }
        return AccountObserver.hash(userRecordID)
    }

    // MARK: Desired keys

    /// The kinds of request that fetch share-zone records.
    enum FetchKind: CaseIterable {
        /// The owner's diff of their own zone.
        case ownedZone
        /// The recipient's zone pages.
        case sharedZone
        /// The scalars of an `xa.` already there (a create-only upload that met one, or the recipient's look-up after
        /// an `xr.` raised a copy back to audio).
        case audioScalars
        /// The recipient's audio download by id.
        case audioDownload
    }

    /// The `desiredKeys` of every request of `kind`: every fetch here takes its keys from this function, so no fetch
    /// but an audio download asks for `audio` (`sharing.md`, the written exception to "no asset in a custom zone").
    static func desiredKeys(for kind: FetchKind) -> [String] {
        switch kind {
        case .ownedZone: ShareFetchKeys.owner
        case .sharedZone: ShareFetchKeys.recipient
        case .audioScalars: ShareFetchKeys.recipient
        case .audioDownload: ShareFetchKeys.audioDownload
        }
    }

    // MARK: Owner

    public func ensureZone(_ zoneName: String) async throws {
        let database = try openContainer().privateCloudDatabase
        let zoneID = CKShareCodec.ownedZoneID(zoneName)
        try await run("share zone save \(zoneName)", group: "share-zone") {
            let result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                           group: Self.group("share-zone")) { db in
                try await db.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
            }
            if case .failure(let error)? = result.saveResults[zoneID] { throw error }
        }
    }

    public func ensureZoneShare(_ zoneName: String) async throws -> ShareStatus {
        let database = try openContainer().privateCloudDatabase
        let zoneID = CKShareCodec.ownedZoneID(zoneName)
        return try await run("share create \(zoneName)", group: "share-zone") {
            let share = CKShare(recordZoneID: zoneID)
            share.publicPermission = .none
            share[CKShare.SystemFieldKey.title] = CKShareCodec.shareTitle as NSString
            let result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                           group: Self.group("share-zone")) { db in
                try await db.modifyRecords(saving: [share], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
            }
            switch result.saveResults[share.recordID] {
            case .success(let saved as CKShare)?:
                Self.log.notice("share created in \(zoneName, privacy: .public)")
                return CKShareCodec.status(saved)
            case .success?:
                throw ShareTransportError.other(code: 0)
            case .failure(let error)? where (error as? CKError)?.code == .serverRecordChanged:
                // Create-only: another device made it first. Read the one on the server.
                if let server = (error as? CKError)?.serverRecord as? CKShare { return CKShareCodec.status(server) }
                guard let existing = try await Self.fetchShare(zoneID, in: database) else {
                    throw ShareTransportError.retryable(retryAfter: nil)
                }
                return CKShareCodec.status(existing)
            case .failure(let error)?:
                throw error
            case nil:
                throw ShareTransportError.retryable(retryAfter: nil)
            }
        }
    }

    public func shareStatus(_ zoneName: String) async throws -> ShareStatus? {
        let database = try openContainer().privateCloudDatabase
        let zoneID = CKShareCodec.ownedZoneID(zoneName)
        return try await run("share read \(zoneName)", group: "share-zone") {
            try await Self.fetchShare(zoneID, in: database).map(CKShareCodec.status)
        }
    }

    public func setParticipantsReadOnly(_ zoneName: String) async throws -> ShareStatus {
        let database = try openContainer().privateCloudDatabase
        let zoneID = CKShareCodec.ownedZoneID(zoneName)
        return try await run("share read-only \(zoneName)", group: "share-zone") {
            guard let share = try await Self.fetchShare(zoneID, in: database) else { throw ShareTransportError.notFound }
            let writers = share.participants.filter { $0.role != .owner && $0.permission == .readWrite }
            guard !writers.isEmpty else { return CKShareCodec.status(share) }
            for p in writers { p.permission = .readOnly }
            let result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                           group: Self.group("share-zone")) { db in
                try await db.modifyRecords(saving: [share], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
            }
            switch result.saveResults[share.recordID] {
            case .success(let saved as CKShare)?:
                Self.log.notice("share \(zoneName, privacy: .public): \(writers.count, privacy: .public) participants set read-only")
                return CKShareCodec.status(saved)
            case .failure(let error)?: throw error
            default: throw ShareTransportError.retryable(retryAfter: nil)
            }
        }
    }

    public func systemShareHandle(_ zoneName: String) async throws -> SystemShareHandle? {
        let database = try openContainer().privateCloudDatabase
        let zoneID = CKShareCodec.ownedZoneID(zoneName)
        return try await run("share handle \(zoneName)", group: "share-zone") {
            try await Self.fetchShare(zoneID, in: database).map { SystemShareHandle(zoneName: zoneName, platformHandle: $0) }
        }
    }

    public func fetchOwned(_ zoneName: String, since token: ShareChangeToken?) async throws -> OwnedFetchResult {
        let database = try openContainer().privateCloudDatabase
        let zoneID = CKShareCodec.ownedZoneID(zoneName)
        let codec = self.codec
        return try await run("share owned fetch \(zoneName)", group: "share-owned-fetch") {
            var since = token.flatMap(Self.unarchive)
            var complete = since == nil
            var restarted = false
            var records: [String: ShareFetchedRecord] = [:], deletions: [String: ShareFetchedDeletion] = [:]
            while true {
                let page: (modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, any Error>],
                           deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool)
                let from = since
                do {
                    page = try await database.configuredWith(configuration: Self.configuration(nil),
                                                             group: Self.group("share-owned-fetch")) { db in
                        try await db.recordZoneChanges(inZoneWith: zoneID, since: from, desiredKeys: Self.desiredKeys(for: .ownedZone))
                    }
                } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
                    return .zoneMissing
                } catch let error as CKError where error.code == .changeTokenExpired && !restarted {
                    // Start again from nil: a complete fetch, the server's truth.
                    restarted = true
                    since = nil
                    complete = true
                    records = [:]
                    deletions = [:]
                    continue
                }
                for (_, result) in page.modificationResultsByID {
                    let record = try result.get().record
                    records[record.recordID.recordName] = try codec.decode(record, keys: Self.desiredKeys(for: .ownedZone))
                    deletions.removeValue(forKey: record.recordID.recordName)
                }
                for deletion in page.deletions {
                    records.removeValue(forKey: deletion.recordID.recordName)
                    deletions[deletion.recordID.recordName] = ShareFetchedDeletion(recordName: deletion.recordID.recordName,
                                                                                    recordType: deletion.recordType)
                }
                since = page.changeToken
                if !page.moreComing { break }
                try Task.checkCancellation()
            }
            guard let since, let data = Self.archive(since) else { throw ShareTransportError.other(code: 0) }
            Self.log.notice("share owned fetch \(zoneName, privacy: .public): \(records.count, privacy: .public) changed, \(deletions.count, privacy: .public) deleted\(complete ? " (complete)" : "", privacy: .public)")
            return .changes(OwnedZoneChanges(records: records.values.sorted { $0.recordName < $1.recordName },
                                             deletions: deletions.values.sorted { $0.recordName < $1.recordName },
                                             token: ShareChangeToken(data: data), complete: complete))
        }
    }

    public func write(_ zoneName: String, saves: [ShareCopyRecord], deletes: [ShareRecordName]) async throws
        -> [ShareRecordName: ShareWriteResult] {
        let database = try openContainer().privateCloudDatabase
        guard !saves.isEmpty || !deletes.isEmpty else { return [:] }
        let zoneID = CKShareCodec.ownedZoneID(zoneName)
        let codec = self.codec
        // This request's own staging folder: another write to the zone may be in flight while this one waits.
        let batch = CKShareCodec.OutgoingBatch(zoneName: zoneName)
        defer { codec.removeOutgoing(batch) }
        return try await run("share write \(zoneName)", group: "share-write") {
            let records = try saves.map { try codec.encode($0, zoneID: zoneID, batch: batch) }
            let deleteIDs = deletes.map { CKRecord.ID(recordName: $0.name, zoneID: zoneID) }
            let result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                           group: Self.group("share-write", quantity: saves.count + deletes.count)) { db in
                try await db.modifyRecords(saving: records, deleting: deleteIDs, savePolicy: .changedKeys, atomically: false)
            }
            var out: [ShareRecordName: ShareWriteResult] = [:]
            var failed = 0
            for save in saves {
                switch result.saveResults[CKRecord.ID(recordName: save.name.name, zoneID: zoneID)] {
                case .success?: out[save.name] = .saved
                case .failure(let error)?:
                    let mapped = CKShareCodec.transportError(error)
                    // A zone that is gone fails every item: report it as the whole request's.
                    if mapped == .zoneMissing { throw ShareTransportError.zoneMissing }
                    out[save.name] = .failed(mapped); failed += 1
                case nil: out[save.name] = .failed(.retryable(retryAfter: nil)); failed += 1
                }
            }
            for name in deletes {
                switch result.deleteResults[CKRecord.ID(recordName: name.name, zoneID: zoneID)] {
                case .success?: out[name] = .deleted
                case .failure(let error)?:
                    let mapped = CKShareCodec.transportError(error)
                    if mapped == .notFound { out[name] = .deleted; continue }   // already gone
                    if mapped == .zoneMissing { throw ShareTransportError.zoneMissing }
                    out[name] = .failed(mapped); failed += 1
                case nil: out[name] = .failed(.retryable(retryAfter: nil)); failed += 1
                }
            }
            Self.log.notice("share write \(zoneName, privacy: .public): \(saves.count, privacy: .public) saves, \(deletes.count, privacy: .public) deletes, \(failed, privacy: .public) failed")
            return out
        }
    }

    public func uploadAudio(_ zoneName: String, record: ShareCopyRecord, options: AudioTransferOptions,
                            progress: @escaping @Sendable (Double) -> Void) async throws -> ShareAudioUploadOutcome {
        let database = try openContainer().privateCloudDatabase
        guard record.type == .audio else { throw ShareTransportError.other(code: 0) }
        let zoneID = CKShareCodec.ownedZoneID(zoneName)
        let codec = self.codec
        let name = record.name.name
        let start = ContinuousClock.now
        // An `xa.` stages nothing (its audio file goes as it is); the batch is removed anyway.
        let batch = CKShareCodec.OutgoingBatch(zoneName: zoneName)
        defer { codec.removeOutgoing(batch) }
        return try await run("share audio upload \(zoneName)/\(name)", group: "share-audio-upload") {
            let ck = try codec.encode(record, zoneID: zoneID, batch: batch)
            let configuration = Self.configuration(options)
            let saved = try await CloudKitAudioTransfer.save(
                ck, in: database, configuration: configuration,
                group: Self.group("share-audio-upload", send: CKAudioCodec.transferSize(options.expectedBytes),
                                  configuration: configuration),
                progress: progress)
            switch saved {
            case .success:
                progress(1)
                Self.log.notice("share audio upload \(zoneName, privacy: .public)/\(name, privacy: .public): \(CloudKitAudioTransfer.megabytes(options.expectedBytes), privacy: .public) in \(CloudKitAudioTransfer.seconds(since: start), privacy: .public)")
                return .uploaded
            case .failure(let error) where (error as? CKError)?.code == .serverRecordChanged:
                if let server = (error as? CKError)?.serverRecord {
                    return .alreadyThere(try codec.decode(server, keys: Self.desiredKeys(for: .audioScalars)))
                }
                let outcome = await CloudKitAudioTransfer.fetch(
                    [ck.recordID], desiredKeys: Self.desiredKeys(for: .audioScalars), in: database,
                    configuration: Self.configuration(nil), group: Self.group("share-audio-upload")
                ) { try codec.decode($0, keys: Self.desiredKeys(for: .audioScalars)) }
                guard case .success(let existing)? = outcome.results[ck.recordID] else {
                    throw ShareTransportError.retryable(retryAfter: nil)
                }
                return .alreadyThere(existing)
            case .failure(let error):
                throw error
            }
        }
    }

    public func deleteShareZone(_ zoneName: String) async throws {
        let database = try openContainer().privateCloudDatabase
        let zoneID = CKShareCodec.ownedZoneID(zoneName)
        try await run("share zone delete \(zoneName)", group: "share-zone") {
            let result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                           group: Self.group("share-zone")) { db in
                try await db.modifyRecordZones(saving: [], deleting: [zoneID])
            }
            if case .failure(let error)? = result.deleteResults[zoneID],
               CKShareCodec.transportError(error) != .zoneMissing { throw error }
            Self.log.notice("share zone deleted \(zoneName, privacy: .public)")
        }
    }

    public func listOwnedShareZones() async throws -> [OwnedShareZone] {
        let database = try openContainer().privateCloudDatabase
        return try await run("share zone list", group: "share-zone") {
            let zones = try await database.configuredWith(configuration: Self.configuration(nil),
                                                          group: Self.group("share-zone")) { db in
                try await db.allRecordZones()
            }
            let owned = zones.compactMap { zone -> (CKRecordZone.ID, UUID)? in
                ShareZoneName.personID(zoneName: zone.zoneID.zoneName).map { (zone.zoneID, $0) }
            }
            guard !owned.isEmpty else { return [] }
            // Each zone's age: the earliest creation date of its share and `info` records (no keys fetched).
            let ids = owned.flatMap { [CKShareCodec.shareRecordID($0.0), CKRecord.ID(recordName: ShareRecordName.info.name, zoneID: $0.0)] }
            let outcome = await CloudKitAudioTransfer.fetch(ids, desiredKeys: [], in: database,
                                                            configuration: Self.configuration(nil),
                                                            group: Self.group("share-zone")) { $0.creationDate }
            let out = owned.map { zoneID, person in
                let dates = [CKShareCodec.shareRecordID(zoneID), CKRecord.ID(recordName: ShareRecordName.info.name, zoneID: zoneID)]
                    .compactMap { id -> Date? in
                        if case .success(let date)? = outcome.results[id] { return date }
                        return nil
                    }
                return OwnedShareZone(zoneName: zoneID.zoneName, personID: person, created: dates.min())
            }.sorted { $0.zoneName < $1.zoneName }
            Self.log.notice("share zone list: \(out.count, privacy: .public) zones")
            return out
        }
    }

    public func personExists(_ id: UUID) async throws -> Bool {
        let database = try openContainer().privateCloudDatabase
        let recordID = CKRecord.ID(recordName: SyncRecordID(type: .sharePerson, entityID: id).recordName, zoneID: libraryZoneID)
        return try await run("share person check", group: "share-zone") {
            let outcome = await CloudKitAudioTransfer.fetch([recordID], desiredKeys: [], in: database,
                                                            configuration: Self.configuration(nil),
                                                            group: Self.group("share-zone")) { _ in true }
            switch outcome.results[recordID] {
            case .success?: return true
            case .failure(let error)?:
                switch CKShareCodec.transportError(error) {
                case .notFound: return false
                default: throw error
                }
            case nil: throw outcome.operationError ?? ShareTransportError.retryable(retryAfter: nil)
            }
        }
    }

    // MARK: Recipient

    public func invitation(forLink url: URL) async throws -> ShareInvitation {
        let container: CKContainer
        do { container = try openContainer() } catch { throw ShareAcceptError.notSignedIn }
        do {
            let metadata = try await container.configuredWith(configuration: Self.configuration(nil),
                                                              group: Self.group("share-accept")) { c in
                try await c.shareMetadata(for: url)
            }
            Self.log.notice("share metadata fetched")
            return try Self.invitation(metadata, url: url)
        } catch {
            let mapped = CKShareCodec.acceptError(error)
            Self.log.error("share metadata failed: \(String(describing: mapped), privacy: .public)\(Self.detail(error), privacy: .public)")
            throw mapped
        }
    }

    /// An invitation from the system (the scene or app delegate's `CKShare.Metadata`). Throws `.notAShare` for
    /// another app's container.
    public static func invitation(_ metadata: CKShare.Metadata, url: URL? = nil,
                                  containerIdentifier: String = CloudKitTransport.containerIdentifier) throws -> ShareInvitation {
        guard CKShareCodec.isOurs(containerIdentifier: metadata.containerIdentifier, expected: containerIdentifier) else {
            throw ShareAcceptError.notAShare
        }
        let zoneID = metadata.share.recordID.zoneID
        let name = metadata.ownerIdentity.nameComponents.map { PersonNameComponentsFormatter().string(from: $0) }
        return ShareInvitation(ownerName: name?.isEmpty == false ? name : nil, url: url ?? metadata.share.url,
                               zone: SharedZoneID(zoneName: zoneID.zoneName, ownerName: zoneID.ownerName),
                               isOwnShare: metadata.participantRole == .owner,
                               isEnded: metadata.participantStatus == .removed, platformHandle: metadata)
    }

    public func accept(_ invitation: ShareInvitation) async throws -> AcceptedShare {
        guard let metadata = invitation.platformHandle as? CKShare.Metadata, let zone = invitation.zone else {
            throw ShareAcceptError.notAShare
        }
        guard !invitation.isOwnShare else { throw ShareAcceptError.ownShare }
        let container: CKContainer
        do { container = try openContainer() } catch { throw ShareAcceptError.notSignedIn }
        do {
            _ = try await container.configuredWith(configuration: Self.configuration(nil),
                                                   group: Self.group("share-accept")) { c in
                try await c.accept(metadata)
            }
            Self.log.notice("share accepted: \(zone.logName, privacy: .public)")
            return AcceptedShare(zone: zone)
        } catch {
            let mapped = CKShareCodec.acceptError(error)
            Self.log.error("share accept failed: \(String(describing: mapped), privacy: .public)\(Self.detail(error), privacy: .public)")
            throw mapped
        }
    }

    public func fetchSharedDatabase(since token: ShareChangeToken?) async throws -> SharedDatabaseFetchResult {
        let database = try openContainer().sharedCloudDatabase
        return try await run("shared database fetch", group: "shared-db") {
            var since = token.flatMap(Self.unarchive)
            var changed: [SharedZoneID: Int] = [:], deleted: [SharedZoneID: SharedZoneDeletion] = [:]
            var order = 0
            while true {
                let page: (modifications: [CKDatabase.DatabaseChange.Modification], deletions: [CKDatabase.DatabaseChange.Deletion],
                           changeToken: CKServerChangeToken, moreComing: Bool)
                let from = since
                do {
                    page = try await database.configuredWith(configuration: Self.configuration(nil),
                                                             group: Self.group("shared-db")) { db in
                        try await db.databaseChanges(since: from)
                    }
                } catch let error as CKError where error.code == .changeTokenExpired {
                    return .tokenExpired
                }
                for m in page.modifications {
                    let id = SharedZoneID(zoneName: m.zoneID.zoneName, ownerName: m.zoneID.ownerName)
                    guard ShareZoneName.isShareZone(id.zoneName) else { continue }
                    deleted.removeValue(forKey: id)
                    order += 1
                    changed[id] = order
                }
                for d in page.deletions {
                    let id = SharedZoneID(zoneName: d.zoneID.zoneName, ownerName: d.zoneID.ownerName)
                    guard ShareZoneName.isShareZone(id.zoneName) else { continue }
                    changed.removeValue(forKey: id)
                    deleted[id] = SharedZoneDeletion(zone: id, reason: Self.deletionReason(d.reason))
                }
                since = page.changeToken
                if !page.moreComing { break }
                try Task.checkCancellation()
            }
            guard let since, let data = Self.archive(since) else { throw ShareTransportError.other(code: 0) }
            Self.log.notice("shared database fetch: \(changed.count, privacy: .public) zones changed, \(deleted.count, privacy: .public) deleted")
            return .changes(SharedDatabaseChanges(changed: changed.sorted { $0.value < $1.value }.map(\.key),
                                                  deleted: deleted.values.sorted { $0.zone.logName < $1.zone.logName },
                                                  token: ShareChangeToken(data: data)))
        }
    }

    /// Only CloudKit's own `.deleted` and `.purged` are removals; a reason a later SDK adds is `.unknown`, which never
    /// removes anything by itself.
    static func deletionReason(_ reason: CKDatabase.DatabaseChange.Deletion.Reason) -> SharedZoneDeletionReason {
        switch reason {
        case .deleted: .deleted
        case .purged: .purged
        case .encryptedDataReset: .encryptedDataReset
        @unknown default: .unknown
        }
    }

    public func fetchSharedZone(_ zone: SharedZoneID, since token: ShareChangeToken?) async throws -> SharedZoneFetchResult {
        let database = try openContainer().sharedCloudDatabase
        let zoneID = CKShareCodec.sharedZoneID(zone)
        let codec = self.codec
        return try await run("shared zone fetch \(zone.logName)", group: "shared-zone") {
            let page: (modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, any Error>],
                       deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool)
            do {
                page = try await database.configuredWith(configuration: Self.configuration(nil),
                                                         group: Self.group("shared-zone")) { db in
                    try await db.recordZoneChanges(inZoneWith: zoneID, since: token.flatMap(Self.unarchive),
                                                   desiredKeys: Self.desiredKeys(for: .sharedZone))
                }
            } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
                return .zoneMissing
            } catch let error as CKError where error.code == .changeTokenExpired {
                return .tokenExpired
            }
            // Any record that cannot be read fails the page: a partial page must never look complete.
            let records = try page.modificationResultsByID.values.map { result in
                try codec.decode(result.get().record, keys: Self.desiredKeys(for: .sharedZone))
            }.sorted { $0.recordName < $1.recordName }
            let deletions = page.deletions.map {
                ShareFetchedDeletion(recordName: $0.recordID.recordName, recordType: $0.recordType)
            }
            guard let data = Self.archive(page.changeToken) else { throw ShareTransportError.other(code: 0) }
            Self.log.notice("shared zone fetch \(zone.logName, privacy: .public): \(records.count, privacy: .public) changed, \(deletions.count, privacy: .public) deleted\(page.moreComing ? ", more coming" : "", privacy: .public)")
            return .page(SharedZonePage(records: records, deletions: deletions, token: ShareChangeToken(data: data),
                                        moreComing: page.moreComing))
        }
    }

    public func probeSharedZone(_ zone: SharedZoneID) async -> SharedZoneProbe {
        guard let database = try? openContainer().sharedCloudDatabase else { return .unknown }
        let zoneID = CKShareCodec.sharedZoneID(zone)
        do {
            let results = try await database.configuredWith(configuration: Self.configuration(nil),
                                                            group: Self.group("share-probe")) { db in
                try await db.recordZones(for: [zoneID])
            }
            let probe = Self.probe(results[zoneID].map { result in result.map { _ in () } })
            Self.log.notice("shared zone probe \(zone.logName, privacy: .public): \(probe.rawValue, privacy: .public)")
            return probe
        } catch {
            let probe = Self.probe(.failure(error))
            Self.log.notice("shared zone probe \(zone.logName, privacy: .public): \(probe.rawValue, privacy: .public)\(Self.detail(error), privacy: .public)")
            return probe
        }
    }

    /// Only `zoneNotFound` and `userDeletedZone` say a zone is gone; any other answer (or none) is unknown.
    static func probe(_ result: Result<Void, any Error>?) -> SharedZoneProbe {
        switch result {
        case .success?: .present
        case .failure(let error)?: CKShareCodec.transportError(error) == .zoneMissing ? .gone : .unknown
        case nil: .unknown
        }
    }

    public func downloadSharedAudio(_ zone: SharedZoneID, recordingID: UUID, to destination: URL,
                                    options: AudioTransferOptions,
                                    progress: @escaping @Sendable (Double) -> Void) async throws -> SharedAudioDownload {
        let database = try openContainer().sharedCloudDatabase
        let recordID = CKRecord.ID(recordName: ShareRecordName.audio(recordingID).name, zoneID: CKShareCodec.sharedZoneID(zone))
        let codec = self.codec
        let start = ContinuousClock.now
        return try await run("shared audio download \(zone.logName)/\(recordID.recordName)", group: "shared-audio") {
            let configuration = Self.configuration(options)
            let outcome = await CloudKitAudioTransfer.fetch(
                [recordID], desiredKeys: Self.desiredKeys(for: .audioDownload), in: database, configuration: configuration,
                group: Self.group("shared-audio", receive: CKAudioCodec.transferSize(options.expectedBytes),
                                  configuration: configuration),
                progress: progress
            ) { record -> SharedAudioDownload in
                // Inside the per-record block: the staged asset file may be gone once the operation ends.
                let fields = try codec.decode(record, keys: Self.desiredKeys(for: .audioDownload)).fields
                let download = SharedAudioDownload(
                    bytes: fields[ShareKey.bytes]?.int ?? -1, sha256: fields[ShareKey.sha256]?.string ?? "",
                    format: fields[ShareKey.format]?.string ?? "",
                    duration: { if case .double(let d)? = fields[ShareKey.duration] { d } else { 0 } }())
                // Its `AudioTransferError`s are mapped by `CKShareCodec.transportError` (a vanished file retries).
                try CloudKitAudioTransfer.adopt(asset: record[ShareKey.audio] as? CKAsset, to: destination)
                try Self.verify(destination, against: download)
                return download
            }
            switch outcome.results[recordID] {
            case .success(let download)?:
                progress(1)
                Self.log.notice("shared audio download \(recordID.recordName, privacy: .public): \(CloudKitAudioTransfer.megabytes(download.bytes), privacy: .public) in \(CloudKitAudioTransfer.seconds(since: start), privacy: .public)")
                return download
            case .failure(let error)?: throw error
            case nil: throw outcome.operationError ?? ShareTransportError.retryable(retryAfter: nil)
            }
        }
    }

    public func fetchSharedAudioScalars(_ zone: SharedZoneID, recordingIDs: [UUID]) async throws
        -> [UUID: ShareFetchedRecord] {
        guard !recordingIDs.isEmpty else { return [:] }
        let database = try openContainer().sharedCloudDatabase
        let zoneID = CKShareCodec.sharedZoneID(zone)
        let ids = Dictionary(uniqueKeysWithValues: recordingIDs.map {
            (CKRecord.ID(recordName: ShareRecordName.audio($0).name, zoneID: zoneID), $0)
        })
        let codec = self.codec
        return try await run("shared audio scalars \(zone.logName)", group: "shared-audio-scalars") {
            let outcome = await CloudKitAudioTransfer.fetch(
                Array(ids.keys), desiredKeys: Self.desiredKeys(for: .audioScalars), in: database,
                configuration: Self.configuration(nil), group: Self.group("shared-audio-scalars")
            ) { try codec.decode($0, keys: Self.desiredKeys(for: .audioScalars)) }
            var found: [UUID: ShareFetchedRecord] = [:]
            for (recordID, recordingID) in ids {
                switch outcome.results[recordID] {
                case .success(let record)?: found[recordingID] = record
                case .failure(let error)?:
                    // No `xa.` for this copy (the owner has no audio there yet): left out.
                    guard CKShareCodec.transportError(error) == .notFound else { throw error }
                case nil: throw outcome.operationError ?? ShareTransportError.retryable(retryAfter: nil)
                }
            }
            Self.log.notice("shared audio scalars \(zone.logName, privacy: .public): \(found.count, privacy: .public) of \(ids.count, privacy: .public)")
            return found
        }
    }

    /// The file's size and sha256 against the record's; a mismatch removes the file and throws `.corrupt`.
    static func verify(_ file: URL, against download: SharedAudioDownload) throws {
        let ok: Bool
        if let data = try? Data(contentsOf: file, options: .mappedIfSafe) {
            ok = Int64(data.count) == download.bytes
                && SHA256Hex.of(data) == download.sha256
        } else {
            ok = false
        }
        guard ok else {
            try? FileManager.default.removeItem(at: file)
            throw ShareTransportError.corrupt
        }
    }

    public func leaveShare(_ zone: SharedZoneID) async throws {
        let database = try openContainer().sharedCloudDatabase
        let shareID = CKShareCodec.shareRecordID(CKShareCodec.sharedZoneID(zone))
        try await run("share leave \(zone.logName)", group: "share-leave") {
            let result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                           group: Self.group("share-leave")) { db in
                try await db.modifyRecords(saving: [], deleting: [shareID], atomically: false)
            }
            if case .failure(let error)? = result.deleteResults[shareID] {
                let mapped = CKShareCodec.transportError(error)
                guard mapped == .notFound || mapped == .zoneMissing else { throw error }   // already gone
            }
            Self.log.notice("share left: \(zone.logName, privacy: .public)")
        }
    }

    @discardableResult
    public func ensureSharedSubscription() async -> Bool {
        guard let database = try? openContainer().sharedCloudDatabase else { return false }
        let bundle = Bundle.main.bundleIdentifier ?? "app"
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true   // silent: the app only fetches
        let subscription = CKDatabaseSubscription(subscriptionID: "shared-changes." + bundle)
        subscription.notificationInfo = info
        do {
            _ = try await database.save(subscription)
            Self.log.notice("Saved this app's shared-database subscription \(subscription.subscriptionID, privacy: .public)")
            return true
        } catch {
            Self.log.error("Could not save the shared-database subscription\(Self.detail(error), privacy: .public)")
            return false
        }
    }

    // MARK: Container and requests

    /// The container, or `.noAccount` without the entitlement (nothing touches CloudKit then).
    func openContainer() throws -> CKContainer {
        if let container { return container }
        guard !noEntitlement, AccountObserver.hasContainerEntitlement(identifier) else {
            if !noEntitlement {
                noEntitlement = true
                Self.log.info("No iCloud container entitlement for \(self.identifier, privacy: .public); sharing reads as signed out")
            }
            throw ShareTransportError.noAccount
        }
        let c = CKContainer(identifier: identifier)
        container = c
        return c
    }

    /// Runs a request, mapping and logging its failure once.
    func run<T: Sendable>(_ what: String, group: String, _ body: () async throws -> T) async throws -> T {
        do {
            try Task.checkCancellation()
            return try await body()
        } catch {
            let mapped = CKShareCodec.transportError(error)
            if mapped == .cancelled {
                Self.log.notice("\(what, privacy: .public) cancelled")
            } else {
                Self.log.error("\(what, privacy: .public) failed: \(String(describing: mapped), privacy: .public)\(Self.detail(error), privacy: .public)")
            }
            throw mapped
        }
    }

    /// The zone's share; nil when there is none. `zoneNotFound` throws (`.zoneMissing`).
    static func fetchShare(_ zoneID: CKRecordZone.ID, in database: CKDatabase) async throws -> CKShare? {
        let id = CKShareCodec.shareRecordID(zoneID)
        let outcome = await CloudKitAudioTransfer.fetch([id], desiredKeys: nil, in: database,
                                                        configuration: configuration(nil),
                                                        group: group("share-zone")) { $0 }
        switch outcome.results[id] {
        case .success(let share as CKShare)?: return share
        case .success?: throw ShareTransportError.other(code: 0)
        case .failure(let error)? where CKShareCodec.transportError(error) == .notFound: return nil
        case .failure(let error)?: throw error
        case nil: throw outcome.operationError ?? ShareTransportError.retryable(retryAfter: nil)
        }
    }

    /// Metadata, accepting and Download Now: `.userInitiated` on any network. Automatic audio: `.utility`, and mobile
    /// data only when `options` allow it.
    static func configuration(_ options: AudioTransferOptions?) -> CKOperation.Configuration {
        CloudKitAudioTransfer.configuration(options)
    }

    static func group(_ name: String, send: CKOperationGroup.TransferSize = .kilobytes,
                      receive: CKOperationGroup.TransferSize = .kilobytes, quantity: Int = 1,
                      configuration: CKOperation.Configuration? = nil) -> CKOperationGroup {
        CloudKitAudioTransfer.group(name, send: send, receive: receive, quantity: quantity,
                                    configuration: configuration ?? Self.configuration(nil))
    }

    static func archive(_ token: CKServerChangeToken) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
    }

    static func unarchive(_ token: ShareChangeToken) -> CKServerChangeToken? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: token.data)
    }

    /// A CloudKit error's code, and for a partial failure each item's code, named only when the item is a record or
    /// zone id. Share metadata and accept operations key their items by share URL or `CKShare.Metadata`, which must
    /// never reach the log (`sharing.md` "Logging"): such an item is written as `item`.
    static func detail(_ error: any Error) -> String {
        guard let ck = error as? CKError else { return "" }
        var text = "CKError \(ck.code.rawValue) \(CloudKitTransport.codeName(ck.code))"
        if let after = ck.retryAfterSeconds { text += " retryAfter=\(after)s" }
        if let partial = ck.partialErrorsByItemID, !partial.isEmpty {
            let items = partial.prefix(20).map { key, value -> String in
                let name = (key as? CKRecord.ID)?.recordName ?? (key as? CKRecordZone.ID)?.zoneName ?? "item"
                let code = (value as? CKError).map { "\($0.code.rawValue) \(CloudKitTransport.codeName($0.code))" } ?? "?"
                return "\(name)=\(code)"
            }
            text += " partial[\(partial.count)]: " + items.sorted().joined(separator: ", ")
        }
        return " (\(text))"
    }
}

/// SHA-256 as lower-case hex.
enum SHA256Hex {
    static func of(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
