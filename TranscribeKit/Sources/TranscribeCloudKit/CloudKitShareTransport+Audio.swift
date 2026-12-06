import CloudKit
import Foundation
import os
import TranscribeKit
import TranscribeObjCGuard

/// Record-level audio shares (`one-copy` design, sections 1, 4 and 5): `as.<recording UUID>` on the root
/// `af.<recording UUID>` in the owner's `Audio` zone, and the recipient's silent accept, download and leave.
///
/// - Every `addParticipant` and `removeParticipant` runs inside `TRCatchException`, so an exception CloudKit raises
///   becomes `ShareTransportError.other(code: -2)` instead of ending the app.
/// - A root is fetched with no keys and saved with its system fields and the share reference only, so a share save never
///   sends (or clears) its asset. Unverified on real iCloud (design, section 7).
/// - Logs: record names, counts and CKError codes. Never a share link, a participant's identity, a name or a title.
extension CloudKitShareTransport {
    /// The audio-share requests, for their group names (`audioGroup(for:)`).
    enum AudioShareRequest: CaseIterable {
        case fetchShares, ensureShare, setParticipants, deleteShare, accept, ownerDownload, leave
    }

    /// The fetches the audio-share requests make, for their keys (`desiredKeys(forAudio:)`).
    enum AudioShareFetch: CaseIterable {
        /// The owner's `Audio` zone feed (which shares changed).
        case shareFeed
        /// The changed shares by id (participants; a share holds no asset).
        case shareRead
        /// `ensureAudioShare`'s root, system fields only.
        case rootRead
        /// `setAudioShareParticipants`' share.
        case participantShareRead
        /// The recipient's `af.` from the owner's `Audio` zone: the asset and every scalar.
        case ownerDownload
        /// The recipient's listing of the owner's `Audio` zone before leaving (which shares there are).
        case leaveFeed
    }

    static func audioGroup(for request: AudioShareRequest) -> String {
        switch request {
        case .fetchShares, .ensureShare, .setParticipants, .deleteShare: "audio-share"
        case .accept: "audio-share-accept"
        case .ownerDownload: "shared-audio"
        case .leave: "share-leave"
        }
    }

    /// nil asks for every key; `[]` for system fields only.
    static func desiredKeys(forAudio fetch: AudioShareFetch) -> [CKRecord.FieldKey]? {
        switch fetch {
        case .shareFeed, .rootRead, .leaveFeed: []
        case .shareRead, .participantShareRead: nil
        case .ownerDownload: CKAudioCodec.allKeys
        }
    }

    // MARK: Owner

    public func fetchAudioShares(since token: ShareChangeToken?) async throws -> AudioSharesChanges {
        let database = try openContainer().privateCloudDatabase
        let zoneID = CKAudioCodec.zoneID(.audio)
        let codec = CKAudioCodec()
        let groupName = Self.audioGroup(for: .fetchShares)
        return try await run("audio share fetch", group: groupName) {
            var since = token.flatMap(Self.unarchive)
            var complete = since == nil
            var restarted = false
            var changed = Set<UUID>(), deleted = Set<UUID>()
            while true {
                let page: (modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, any Error>],
                           deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool)
                let from = since
                do {
                    page = try await database.configuredWith(configuration: Self.configuration(nil),
                                                             group: Self.group(groupName)) { db in
                        try await db.recordZoneChanges(inZoneWith: zoneID, since: from,
                                                       desiredKeys: Self.desiredKeys(forAudio: .shareFeed))
                    }
                } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
                    throw ShareTransportError.zoneMissing
                } catch let error as CKError where error.code == .changeTokenExpired && !restarted {
                    restarted = true
                    since = nil
                    complete = true
                    changed = []
                    deleted = []
                    continue
                }
                for (recordID, result) in page.modificationResultsByID {
                    guard let id = AudioZoneName.recordingID(shareName: recordID.recordName) else { continue }
                    _ = try result.get()
                    changed.insert(id)
                    deleted.remove(id)
                }
                for deletion in page.deletions {
                    guard let id = AudioZoneName.recordingID(shareName: deletion.recordID.recordName) else { continue }
                    deleted.insert(id)
                    changed.remove(id)
                }
                since = page.changeToken
                if !page.moreComing { break }
                try Task.checkCancellation()
            }
            // Each changed share by id, with its participants.
            var shares: [UUID: AudioShareState] = [:]
            for chunk in CloudKitAudioTransfer.chunks(changed.sorted { $0.uuidString < $1.uuidString }) {
                try Task.checkCancellation()
                let ids = chunk.map(codec.shareRecordID)
                let outcome = await CloudKitAudioTransfer.fetch(ids, desiredKeys: Self.desiredKeys(forAudio: .shareRead),
                                                                in: database, configuration: Self.configuration(nil),
                                                                group: Self.group(groupName)) { $0 }
                for (id, recordID) in zip(chunk, ids) {
                    switch outcome.results[recordID] {
                    case .success(let share as CKShare)?: shares[id] = CKShareCodec.audioShareState(share, recordingID: id)
                    case .success?: continue   // not a share under that name: not ours
                    case .failure(let error)? where CKShareCodec.transportError(error) == .notFound: deleted.insert(id)
                    case .failure(let error)?: throw error
                    case nil: throw outcome.operationError ?? ShareTransportError.retryable(retryAfter: nil)
                    }
                }
            }
            if complete { deleted = [] }
            guard let since, let data = Self.archive(since) else { throw ShareTransportError.other(code: 0) }
            Self.log.notice("audio share fetch: \(shares.count, privacy: .public) changed, \(deleted.count, privacy: .public) deleted\(complete ? " (complete)" : "", privacy: .public)")
            return AudioSharesChanges(shares: shares, deleted: deleted.sorted { $0.uuidString < $1.uuidString },
                                      token: ShareChangeToken(data: data), complete: complete)
        }
    }

    public func ensureAudioShare(_ recordingID: UUID) async throws -> AudioShareState {
        let database = try openContainer().privateCloudDatabase
        let codec = CKAudioCodec()
        let rootID = codec.recordID(recordingID, in: .audio)
        let shareID = codec.shareRecordID(recordingID)
        let groupName = Self.audioGroup(for: .ensureShare)
        return try await run("audio share create \(shareID.recordName)", group: groupName) {
            // The root with its system fields only: saved back, it carries the share reference and nothing else.
            let rootOutcome = await CloudKitAudioTransfer.fetch([rootID], desiredKeys: Self.desiredKeys(forAudio: .rootRead),
                                                                in: database, configuration: Self.configuration(nil),
                                                                group: Self.group(groupName)) { $0 }
            let root: CKRecord
            switch rootOutcome.results[rootID] {
            case .success(let record)?: root = record
            case .failure(let error)?:
                switch CKShareCodec.transportError(error) {
                case .notFound, .zoneMissing: throw ShareTransportError.notFound   // no blob in `Audio`
                default: throw error
                }
            case nil:
                if let error = rootOutcome.operationError, CKShareCodec.transportError(error) == .zoneMissing {
                    throw ShareTransportError.notFound
                }
                throw rootOutcome.operationError ?? ShareTransportError.retryable(retryAfter: nil)
            }
            if root.share != nil { return try await Self.existingAudioShare(recordingID, codec: codec, in: database) }
            let share = CKShare(rootRecord: root, shareID: shareID)
            share.publicPermission = .none
            share[CKShare.SystemFieldKey.title] = CKShareCodec.audioShareTitle as NSString
            let result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                           group: Self.group(groupName, quantity: 2)) { db in
                try await db.modifyRecords(saving: [root, share], deleting: [], savePolicy: .ifServerRecordUnchanged,
                                           atomically: true)
            }
            switch (result.saveResults[shareID], result.saveResults[rootID]) {
            case (.success(let saved as CKShare)?, _):
                Self.log.notice("audio share created \(shareID.recordName, privacy: .public)")
                return CKShareCodec.audioShareState(saved, recordingID: recordingID)
            case (.failure(let shareError)?, let rootResult):
                // Another device shared it first (the root changed, or it is already shared): read that share.
                let rootError: (any Error)? = if case .failure(let e)? = rootResult { e } else { nil }
                let codes = [shareError, rootError].compactMap { ($0 as? CKError)?.code }
                if codes.contains(.serverRecordChanged) || codes.contains(.alreadyShared) {
                    return try await Self.existingAudioShare(recordingID, codec: codec, in: database)
                }
                if let rootError, (shareError as? CKError)?.code == .batchRequestFailed { throw rootError }
                throw shareError
            default:
                throw ShareTransportError.retryable(retryAfter: nil)
            }
        }
    }

    public func setAudioShareParticipants(_ recordingID: UUID, add: [ShareParticipantIdentity],
                                          remove: [ShareParticipantIdentity]) async throws -> AudioShareState {
        let container = try openContainer()
        let database = container.privateCloudDatabase
        let codec = CKAudioCodec()
        let shareID = codec.shareRecordID(recordingID)
        let groupName = Self.audioGroup(for: .setParticipants)
        let removeSet = Set(remove)
        var addOrder: [ShareParticipantIdentity] = []
        for identity in add where !removeSet.contains(identity) && !addOrder.contains(identity) { addOrder.append(identity) }
        return try await run("audio share participants \(shareID.recordName)", group: groupName) {
            var conflicts = 0
            while true {
                let outcome = await CloudKitAudioTransfer.fetch(
                    [shareID], desiredKeys: Self.desiredKeys(forAudio: .participantShareRead), in: database,
                    configuration: Self.configuration(nil), group: Self.group(groupName)) { $0 }
                let share: CKShare
                switch outcome.results[shareID] {
                case .success(let s as CKShare)?: share = s
                case .success?: throw ShareTransportError.notFound
                case .failure(let error)?:
                    if CKShareCodec.transportError(error) == .zoneMissing { throw ShareTransportError.notFound }
                    throw error
                case nil: throw outcome.operationError ?? ShareTransportError.retryable(retryAfter: nil)
                }
                let others = share.participants.filter { $0.role != .owner }
                let live = Set(others.filter { $0.acceptanceStatus != .removed }.compactMap(CKShareCodec.identity))
                let toAdd = addOrder.filter { !live.contains($0) }
                // Removed entries of someone being added again go first, so the share never lists them twice.
                let toRemove = others.filter { p in
                    guard let identity = CKShareCodec.identity(p) else { return false }
                    return removeSet.contains(identity) || (p.acceptanceStatus == .removed && toAdd.contains(identity))
                }
                guard !toAdd.isEmpty || !toRemove.isEmpty else {
                    return CKShareCodec.audioShareState(share, recordingID: recordingID)
                }
                let found = toAdd.isEmpty ? [] : try await Self.lookUpParticipants(toAdd, groupName: groupName, in: container)
                for p in toRemove {
                    if let raised = TRCatchException({ share.removeParticipant(p) }) {
                        Self.log.error("audio share participants \(shareID.recordName, privacy: .public): removing raised \(raised.name.rawValue, privacy: .public)")
                        throw ShareTransportError.other(code: -2)
                    }
                }
                for p in found {
                    if let raised = TRCatchException({
                        p.permission = .readOnly
                        share.addParticipant(p)
                    }) {
                        Self.log.error("audio share participants \(shareID.recordName, privacy: .public): adding raised \(raised.name.rawValue, privacy: .public)")
                        throw ShareTransportError.other(code: -2)
                    }
                }
                let result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                               group: Self.group(groupName)) { db in
                    try await db.modifyRecords(saving: [share], deleting: [], savePolicy: .ifServerRecordUnchanged,
                                               atomically: false)
                }
                switch result.saveResults[shareID] {
                case .success(let saved as CKShare)?:
                    Self.log.notice("audio share participants \(shareID.recordName, privacy: .public): \(found.count, privacy: .public) added, \(toRemove.count, privacy: .public) removed")
                    return CKShareCodec.audioShareState(saved, recordingID: recordingID)
                case .failure(let error)? where (error as? CKError)?.code == .serverRecordChanged:
                    // Another device changed the share: read it again and recompute, once.
                    conflicts += 1
                    guard conflicts < 2 else { throw ShareTransportError.retryable(retryAfter: nil) }
                    Self.log.notice("audio share participants \(shareID.recordName, privacy: .public): changed on the server, trying again")
                    continue
                case .failure(let error)?: throw error
                default: throw ShareTransportError.retryable(retryAfter: nil)
                }
            }
        }
    }

    public func deleteAudioShare(_ recordingID: UUID) async throws {
        let database = try openContainer().privateCloudDatabase
        let shareID = CKAudioCodec().shareRecordID(recordingID)
        let groupName = Self.audioGroup(for: .deleteShare)
        try await run("audio share delete \(shareID.recordName)", group: groupName) {
            let result: (saveResults: [CKRecord.ID: Result<CKRecord, any Error>], deleteResults: [CKRecord.ID: Result<Void, any Error>])
            do {
                result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                           group: Self.group(groupName)) { db in
                    try await db.modifyRecords(saving: [], deleting: [shareID], atomically: false)
                }
            } catch where CKShareCodec.transportError(error) == .zoneMissing {
                return   // no `Audio` zone: no share
            }
            if case .failure(let error)? = result.deleteResults[shareID] {
                let mapped = CKShareCodec.transportError(error)
                guard mapped == .notFound || mapped == .zoneMissing else { throw error }   // already gone
            }
            Self.log.notice("audio share deleted \(shareID.recordName, privacy: .public)")
        }
    }

    // MARK: Recipient

    public func acceptAudioShare(url: URL, owner: SharedZoneID) async throws {
        let container: CKContainer
        do { container = try openContainer() } catch { throw ShareAcceptError.notSignedIn }
        let groupName = Self.audioGroup(for: .accept)
        do {
            let metadata = try await Self.audioShareMetadata(url, groupName: groupName, in: container)
            guard CKShareCodec.isOurs(containerIdentifier: metadata.containerIdentifier, expected: identifier) else {
                throw ShareAcceptError.notAShare
            }
            if metadata.participantRole == .owner { throw ShareAcceptError.ownShare }
            let shareID = metadata.share.recordID
            // Only a record-level audio share of that owner's `Audio` zone is accepted from a pointer.
            guard shareID.zoneID.zoneName == AudioZoneName.zoneName, shareID.zoneID.ownerName == owner.ownerName,
                  AudioZoneName.recordingID(shareName: shareID.recordName) != nil else {
                throw ShareAcceptError.unavailable
            }
            switch metadata.participantStatus {
            case .accepted:
                Self.log.notice("audio share \(shareID.recordName, privacy: .public) of \(owner.logName, privacy: .public): already accepted")
                return
            case .removed:
                throw ShareAcceptError.unavailable
            default:
                try await Self.acceptShare(metadata, groupName: groupName, in: container)
                Self.log.notice("audio share \(shareID.recordName, privacy: .public) of \(owner.logName, privacy: .public): accepted")
            }
        } catch {
            let mapped = CKShareCodec.acceptError(error)
            Self.log.error("audio share accept (\(owner.logName, privacy: .public)) failed: \(String(describing: mapped), privacy: .public)\(Self.detail(error), privacy: .public)")
            throw mapped
        }
    }

    public func downloadAudioFromOwner(_ zone: SharedZoneID, recordingID: UUID, to destination: URL,
                                       options: AudioTransferOptions,
                                       progress: @escaping @Sendable (Double) -> Void) async throws -> SharedAudioDownload {
        let database = try openContainer().sharedCloudDatabase
        let codec = CKAudioCodec()
        let recordID = codec.recordID(recordingID, zoneID: CKAudioCodec.sharedAudioZoneID(ownerName: zone.ownerName))
        let groupName = Self.audioGroup(for: .ownerDownload)
        let start = ContinuousClock.now
        return try await run("shared audio download owner#\(zone.ownerKey.prefix(8))/\(recordID.recordName)", group: groupName) {
            let configuration = Self.configuration(options)
            let outcome = await CloudKitAudioTransfer.fetch(
                [recordID], desiredKeys: Self.desiredKeys(forAudio: .ownerDownload), in: database,
                configuration: configuration,
                group: Self.group(groupName, receive: CKAudioCodec.transferSize(options.expectedBytes),
                                  configuration: configuration),
                progress: progress
            ) { record -> SharedAudioDownload in
                // Inside the per-record block: the staged asset file may be gone once the operation ends.
                let asset = record[CKAudioCodec.Key.audio] as? CKAsset
                guard let d = codec.decode(record).descriptor else {
                    if let file = asset?.fileURL { try? FileManager.default.removeItem(at: file) }
                    throw ShareTransportError.notFound
                }
                let download = SharedAudioDownload(bytes: d.bytes, sha256: d.sha256, format: d.format.rawValue,
                                                   duration: d.duration)
                try CloudKitAudioTransfer.adopt(asset: asset, to: destination)
                try Self.verify(destination, against: download)
                return download
            }
            switch outcome.results[recordID] {
            case .success(let download)?:
                progress(1)
                Self.log.notice("shared audio download \(recordID.recordName, privacy: .public) from Audio: \(CloudKitAudioTransfer.megabytes(download.bytes), privacy: .public) in \(CloudKitAudioTransfer.seconds(since: start), privacy: .public)")
                return download
            case .failure(let error)?: throw error
            case nil: throw outcome.operationError ?? ShareTransportError.retryable(retryAfter: nil)
            }
        }
    }

    public func leaveAudioShares(owner: SharedZoneID) async throws {
        let database = try openContainer().sharedCloudDatabase
        let zoneID = CKAudioCodec.sharedAudioZoneID(ownerName: owner.ownerName)
        let groupName = Self.audioGroup(for: .leave)
        try await run("audio shares leave \(owner.logName)", group: groupName) {
            var since: CKServerChangeToken?
            var shareIDs: [CKRecord.ID] = []
            while true {
                let page: (modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, any Error>],
                           deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool)
                let from = since
                do {
                    page = try await database.configuredWith(configuration: Self.configuration(nil),
                                                             group: Self.group(groupName)) { db in
                        try await db.recordZoneChanges(inZoneWith: zoneID, since: from,
                                                       desiredKeys: Self.desiredKeys(forAudio: .leaveFeed))
                    }
                } catch where CKShareCodec.transportError(error) == .zoneMissing {
                    Self.log.notice("audio shares leave \(owner.logName, privacy: .public): none")
                    return   // on none of that owner's audio shares
                }
                for (recordID, result) in page.modificationResultsByID {
                    guard case .success(let m) = result, m.record.recordType == CKRecord.SystemType.share else { continue }
                    shareIDs.append(recordID)
                }
                since = page.changeToken
                if !page.moreComing { break }
                try Task.checkCancellation()
            }
            for start in stride(from: 0, to: shareIDs.count, by: AudioPolicy.batch) {
                let chunk = Array(shareIDs[start ..< min(start + AudioPolicy.batch, shareIDs.count)])
                let result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                               group: Self.group(groupName)) { db in
                    try await db.modifyRecords(saving: [], deleting: chunk, atomically: false)
                }
                for id in chunk {
                    if case .failure(let error)? = result.deleteResults[id] {
                        let mapped = CKShareCodec.transportError(error)
                        guard mapped == .notFound || mapped == .zoneMissing else { throw error }   // already gone
                    }
                }
            }
            Self.log.notice("audio shares leave \(owner.logName, privacy: .public): \(shareIDs.count, privacy: .public) left")
        }
    }

    // MARK: Helpers

    /// The share on `af.<id>`: by its name, else nil-safe retryable (made a moment ago by another device).
    static func existingAudioShare(_ recordingID: UUID, codec: CKAudioCodec, in database: CKDatabase) async throws
        -> AudioShareState {
        let shareID = codec.shareRecordID(recordingID)
        let outcome = await CloudKitAudioTransfer.fetch([shareID], desiredKeys: desiredKeys(forAudio: .shareRead),
                                                        in: database, configuration: configuration(nil),
                                                        group: group(audioGroup(for: .ensureShare))) { $0 }
        switch outcome.results[shareID] {
        case .success(let share as CKShare)?: return CKShareCodec.audioShareState(share, recordingID: recordingID)
        // A root shared under another name is not one of ours; a share not readable yet is tried again later.
        case .success?, .failure?, nil: throw ShareTransportError.retryable(retryAfter: nil)
        }
    }

    /// `CKFetchShareParticipantsOperation` by user record id, in `identities`' order. An identity with no answer or a
    /// failed lookup throws (`.notFound` for `unknownItem`), so nothing is saved.
    static func lookUpParticipants(_ identities: [ShareParticipantIdentity], groupName: String,
                                   in container: CKContainer) async throws -> [CKShare.Participant] {
        let infos = identities.map { CKUserIdentity.LookupInfo(userRecordID: CKRecord.ID(recordName: $0.userRecordName)) }
        let operation = CKFetchShareParticipantsOperation(userIdentityLookupInfos: infos)
        operation.configuration = configuration(nil)
        operation.group = group(groupName)
        let found = OSAllocatedUnfairLock<[String: Result<CKShare.Participant, any Error>]>(initialState: [:])
        operation.perShareParticipantResultBlock = { @Sendable info, result in
            guard let name = info.userRecordID?.recordName else { return }
            found.withLock { $0[name] = result }
        }
        let error = await runInContainer(operation, in: container) { done in
            operation.fetchShareParticipantsResultBlock = done
        }
        let results = found.withLock { $0 }
        return try identities.map { identity in
            switch results[identity.userRecordName] {
            case .success(let p)?: return p
            case .failure(let e)?:
                throw CKShareCodec.transportError(e) == .notFound ? ShareTransportError.notFound : e
            case nil:
                throw error ?? ShareTransportError.notFound
            }
        }
    }

    /// `CKFetchShareMetadataOperation` for one link, without its root record.
    static func audioShareMetadata(_ url: URL, groupName: String, in container: CKContainer) async throws -> CKShare.Metadata {
        let operation = CKFetchShareMetadataOperation(shareURLs: [url])
        operation.shouldFetchRootRecord = false
        operation.configuration = configuration(nil)
        operation.group = group(groupName)
        let found = OSAllocatedUnfairLock<Result<CKShare.Metadata, any Error>?>(initialState: nil)
        operation.perShareMetadataResultBlock = { @Sendable _, result in found.withLock { $0 = result } }
        let error = await runInContainer(operation, in: container) { done in operation.fetchShareMetadataResultBlock = done }
        switch found.withLock({ $0 }) {
        case .success(let metadata)?: return metadata
        case .failure(let e)?: throw e
        case nil: throw error ?? ShareAcceptError.unavailable
        }
    }

    /// `CKAcceptSharesOperation` for one share.
    static func acceptShare(_ metadata: CKShare.Metadata, groupName: String, in container: CKContainer) async throws {
        let operation = CKAcceptSharesOperation(shareMetadatas: [metadata])
        operation.configuration = configuration(nil)
        operation.group = group(groupName)
        let accepted = OSAllocatedUnfairLock<Result<CKShare, any Error>?>(initialState: nil)
        operation.perShareResultBlock = { @Sendable _, result in accepted.withLock { $0 = result } }
        let error = await runInContainer(operation, in: container) { done in operation.acceptSharesResultBlock = done }
        switch accepted.withLock({ $0 }) {
        case .success?: return
        case .failure(let e)?: throw e
        case nil: throw error ?? ShareAcceptError.unavailable
        }
    }

    /// A container-level operation (participants, metadata, accept), waited on; its error, nil on success. Cancelling
    /// the task cancels it.
    static func runInContainer(_ operation: CKOperation, in container: CKContainer,
                               install: (@escaping @Sendable (Result<Void, any Error>) -> Void) -> Void) async -> (any Error)? {
        let handle = CloudKitAudioTransfer.CancelHandle(operation)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<(any Error)?, Never>) in
                install { @Sendable result in
                    switch result {
                    case .success: continuation.resume(returning: nil)
                    case .failure(let error): continuation.resume(returning: error)
                    }
                }
                container.add(operation)
            }
        } onCancel: {
            handle.cancel()
        }
    }
}
