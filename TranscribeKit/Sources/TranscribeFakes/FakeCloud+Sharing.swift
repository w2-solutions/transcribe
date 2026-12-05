import CryptoKit
import Foundation
import TranscribeKit

/// The fake cloud's sharing side (`sharing.md` "Testing"): per owner account, share zones (`Share-<UUID>`) with a change
/// feed of their own, a `cloudkit.zoneshare` record in that feed while the zone has a share, and a `FakeShare` (link,
/// public permission, participants by account); per participant account, a shared-database view and feed. Saves use
/// `.changedKeys` semantics: a key a save does not send keeps the server's value, a key sent as null is cleared.
/// `FakeShareTransport` is the only client besides the test controls here.
///
/// Every request first fails `.networkUnavailable` while `setNetworkDown(true)` is on, then takes a failure injected
/// with `failNextShare` for its op, if one is waiting.
extension FakeCloud {
    /// The share operations, for failure injection, the hook and `FakeShareTransport`'s log.
    public enum ShareOp: String, Sendable, CaseIterable {
        case ensureZone, ensureShare, shareStatus, setReadOnly, systemHandle, fetchOwned, write, uploadAudio
        case deleteZone, listZones, personExists, invitation, accept, fetchSharedDatabase, fetchSharedZone, probe
        case downloadAudio, fetchAudioScalars, leave, subscribe
        // Record-level audio shares (`FakeCloud+AudioShares.swift`).
        case ensureAudioShare, setAudioParticipants, deleteAudioShare, fetchAudioShares, acceptAudioShare
        case downloadOwnerAudio, leaveAudioShares
    }

    /// One participant of a fake share (the owner is implied).
    public struct FakeShareParticipant: Sendable, Equatable {
        public var acceptance: ShareParticipantAcceptance
        public var permission: SharePermission
        public init(acceptance: ShareParticipantAcceptance, permission: SharePermission) {
            self.acceptance = acceptance; self.permission = permission
        }
    }

    /// A zone-wide share: its link (`https://www.icloud.com/share/0fake…`), public permission and participants by
    /// account.
    public struct FakeShare: Sendable, Equatable {
        public var url: URL
        public var publicPermission: SharePermission
        public var participants: [String: FakeShareParticipant]

        /// The share as `ShareStatus` reports it: the owner first, then each participant by account, with the account
        /// as its identity (the owner's is not reported).
        public var status: ShareStatus {
            let owner = ShareParticipantInfo(role: .owner, acceptance: .accepted, permission: .readWrite)
            let others = participants.sorted { $0.key < $1.key }.map {
                ShareParticipantInfo(role: .privateUser, acceptance: $0.value.acceptance, permission: $0.value.permission,
                                     identity: ShareParticipantIdentity(userRecordName: $0.key))
            }
            return ShareStatus(url: url, publicPermission: publicPermission, participants: [owner] + others)
        }
    }

    /// A record in a share zone: its type, fields (assets as `.asset(Data)`, the audio included) and creation date.
    public struct StoredShareRecord: Sendable, Equatable {
        public var type: String
        public var fields: [String: ShareValue]
        public var created: Date
    }

    /// The system share record's name and type, as CloudKit names them.
    public static let zoneShareName = "cloudkit.zoneshare"
    public static let zoneShareType = "cloudkit.share"

    // MARK: Test controls

    /// The participant `account` is invited to `owner`'s zone (pending, read-only), as the system sharing UI does.
    /// The zone needs a share (`ensureZoneShare`); without one nothing happens.
    public func invite(owner: String, zoneName: String, participant account: String) {
        addParticipant(owner: owner, zoneName: zoneName, account: account,
                       FakeShareParticipant(acceptance: .pending, permission: .readOnly))
    }

    /// Adds or replaces a participant as the system UI or another app would (more than one, read-write …).
    public func addParticipant(owner: String, zoneName: String, account: String, _ participant: FakeShareParticipant) {
        guard var zone = sharing.zones[owner]?[zoneName], var share = zone.share, account != owner else { return }
        share.participants[account] = participant
        zone.share = share
        touchShareRecord(&zone)
        sharing.zones[owner]?[zoneName] = zone
        if participant.acceptance == .accepted { markShared(owner: owner, zoneName: zoneName, accounts: [account]) }
    }

    /// The invited `account` accepts `owner`'s share, as the recipient's device would.
    public func acceptShare(participant account: String, owner: String, zoneName: String) {
        guard var zone = sharing.zones[owner]?[zoneName], var share = zone.share,
              var p = share.participants[account] else { return }
        p.acceptance = .accepted
        share.participants[account] = p
        zone.share = share
        touchShareRecord(&zone)
        sharing.zones[owner]?[zoneName] = zone
        markShared(owner: owner, zoneName: zoneName, accounts: [account])
    }

    /// The participant stays on the share listed as removed (CloudKit's `.removed` acceptance), as CloudKit can
    /// report someone who left or was removed, instead of dropping the entry: the owner's `ShareStatus` lists them,
    /// `others` leaves them out, and an account that had accepted sees the zone deleted.
    public func markParticipantRemoved(owner: String, zoneName: String, participant account: String) {
        guard var zone = sharing.zones[owner]?[zoneName], var share = zone.share,
              let p = share.participants[account], p.acceptance != .removed else { return }
        share.participants[account]?.acceptance = .removed
        zone.share = share
        touchShareRecord(&zone)
        sharing.zones[owner]?[zoneName] = zone
        if p.acceptance == .accepted {
            markSharedDeleted(owner: owner, zoneName: zoneName, accounts: [account], reason: .deleted)
        }
    }

    /// The participant leaves (deletes the share from their shared database): every device of `account` sees the
    /// zone deleted.
    public func leaveShare(participant account: String, owner: String, zoneName: String) {
        removeParticipant(owner: owner, zoneName: zoneName, account: account)
    }

    /// The owner removes a participant in the system UI: that account sees the zone deleted.
    public func revoke(owner: String, zoneName: String, participant account: String) {
        removeParticipant(owner: owner, zoneName: zoneName, account: account)
    }

    /// The owner stops sharing in the system UI: the share record is deleted (a deletion in the zone's feed) and
    /// every participant sees the zone deleted. The zone and its records stay.
    public func stopSharing(owner: String, zoneName: String) {
        guard var zone = sharing.zones[owner]?[zoneName], let share = zone.share else { return }
        let accepted = share.participants.filter { $0.value.acceptance == .accepted }.map(\.key)
        zone.share = nil
        zone.records.removeValue(forKey: Self.zoneShareName)
        zone.bump(Self.zoneShareName)
        sharing.zones[owner]?[zoneName] = zone
        markSharedDeleted(owner: owner, zoneName: zoneName, accounts: accepted, reason: .deleted)
    }

    /// The owner's zone is deleted (from another device, or the owner's sweep): every participant sees it deleted.
    public func deleteShareZone(owner: String, zoneName: String) {
        guard let zone = sharing.zones[owner]?.removeValue(forKey: zoneName) else { return }
        let accepted = zone.share?.participants.filter { $0.value.acceptance == .accepted }.map(\.key) ?? []
        markSharedDeleted(owner: owner, zoneName: zoneName, accounts: accepted, reason: .deleted)
    }

    /// Changes the share's public permission, as another app or the console could. CloudKit removes pending
    /// participants when it changes, and every participant when it becomes none (`CKShareParticipant.h`).
    public func setPublicPermission(owner: String, zoneName: String, _ permission: SharePermission) {
        guard var zone = sharing.zones[owner]?[zoneName], var share = zone.share, share.publicPermission != permission
        else { return }
        let old = share.participants
        share.publicPermission = permission
        share.participants = permission == .none ? [:] : old.filter { $0.value.acceptance == .accepted }
        zone.share = share
        touchShareRecord(&zone)
        sharing.zones[owner]?[zoneName] = zone
        let removed = old.filter { share.participants[$0.key] == nil && $0.value.acceptance == .accepted }.map(\.key)
        markSharedDeleted(owner: owner, zoneName: zoneName, accounts: removed, reason: .deleted)
    }

    /// `account`'s shared database reports `owner`'s zone deleted with `reason` (a later OS's reason, a purge, an
    /// encrypted data reset), without changing the zone or the share.
    public func reportSharedZoneDeleted(account: String, owner: String, zoneName: String, reason: SharedZoneDeletionReason) {
        markSharedDeleted(owner: owner, zoneName: zoneName, accounts: [account], reason: reason)
    }

    /// Every change token `account` holds (its shared database's and its zones', the owner's own included) expires:
    /// the next fetch with one answers `changeTokenExpired`.
    public func expireSharedTokens(account: String) { sharing.epochs[account, default: 0] += 1 }

    /// Saves (records and audio) that would take an owner's share zones past `bytes` fail `.quotaExceeded`. nil = no
    /// limit; assets, byte fields and audio files count, a file by its size. (`setQuotaFull(true)` refuses every
    /// share save too.)
    public func setShareQuota(bytes: Int64?) { sharing.quota = bytes }

    /// The next `op` throws `error` (the whole request).
    public func failNextShare(_ op: ShareOp, with error: ShareTransportError) {
        sharing.failures[op, default: []].append(error)
    }

    /// The next write or audio upload that carries the record `name` (`xr.<id>`, `xa.<id>`, `info`) fails for that
    /// record only, as one item of CloudKit's per-record results: a write reports `.failed(error)` for it and still
    /// saves or deletes the others; an upload throws `error`. `.zoneMissing` fails the whole write, as
    /// `CloudKitShareTransport.write` reports it. (`.notFound` on a delete is not injectable: the real transport
    /// reports a record already gone as `.deleted`.)
    public func failNextShareRecord(_ name: String, with error: ShareTransportError) {
        sharing.recordFailures[name, default: []].append(error)
    }

    /// While on, every write request that saves the record `name` throws `.tooLarge` (a record over CloudKit's size
    /// limit, whatever the request size).
    public func setShareRecordTooLarge(_ name: String, _ on: Bool) {
        if on { sharing.tooLarge.insert(name) } else { sharing.tooLarge.remove(name) }
    }

    /// The next fetch of `owner`'s zone through a shared database answers `.zoneMissing` (as CloudKit's
    /// `zoneNotFound`, returned as a result, not thrown) while the zone stays readable: a probe then says `.present`.
    public func reportNextSharedZoneMissing(owner: String, zoneName: String) {
        sharing.missingOnce.insert(SharedZoneID(zoneName: zoneName, ownerName: owner))
    }

    /// The next `count` shared-database listings leave `owner`'s zone out (as a feed that lags right after an accept),
    /// while the zone stays readable by id and the listing's token moves on.
    public func hideFromSharedListings(owner: String, zoneName: String, count: Int = 1) {
        sharing.hiddenListings[SharedZoneID(zoneName: zoneName, ownerName: owner)] = max(0, count)
    }

    /// The next download of `recordingID`'s audio delivers the file with one byte flipped.
    public func corruptNextShareDownload(_ recordingID: UUID) { sharing.corruptDownloads.insert(recordingID) }

    /// Awaited once per share request that reached the cloud, after the cloud handled it and before the call returns
    /// (work that lands while a request is in flight). The zone name is "" for requests about no zone.
    public func setShareHook(_ hook: (@Sendable (ShareOp, String) async -> Void)?) { sharing.hook = hook }

    /// How many records each shared-zone fetch page holds at most (default 400).
    public func setSharedPageSize(_ n: Int) { sharing.pageSize = max(1, n) }

    /// Writes a record into an owner's zone as another owner device (or an older build) would, with `.changedKeys`
    /// semantics: keys left out keep the server's value, `.null` clears.
    public func injectShareRecord(owner: String, zoneName: String, name: String, type: String, fields: [String: ShareValue]) {
        guard var zone = sharing.zones[owner]?[zoneName] else { return }
        zone.save(name: name, type: type, fields: fields, now: audioNow())
        sharing.zones[owner]?[zoneName] = zone
        markShared(owner: owner, zoneName: zoneName)
    }

    /// Deletes a record in an owner's zone as another owner device would.
    public func injectShareDelete(owner: String, zoneName: String, name: String) {
        guard var zone = sharing.zones[owner]?[zoneName], zone.records.removeValue(forKey: name) != nil else { return }
        zone.bump(name)
        sharing.zones[owner]?[zoneName] = zone
        markShared(owner: owner, zoneName: zoneName)
    }

    // MARK: Inspection

    /// An owner's share zones by name.
    public func shareZoneNames(owner: String) -> [String] { (sharing.zones[owner] ?? [:]).keys.sorted() }

    /// The records of an owner's zone by name (`cloudkit.zoneshare` included while there is a share); nil when the
    /// zone does not exist.
    public func shareRecords(owner: String, zoneName: String) -> [String: StoredShareRecord]? {
        sharing.zones[owner]?[zoneName]?.records
    }

    /// The zone's share; nil with no zone or no share.
    public func share(owner: String, zoneName: String) -> FakeShare? { sharing.zones[owner]?[zoneName]?.share }

    /// The change sequence of an owner's zone: unchanged across a pass means nothing was written.
    public func shareZoneSequence(owner: String, zoneName: String) -> Int { sharing.zones[owner]?[zoneName]?.seq ?? 0 }

    /// The share zones `account` can read now (accepted and not removed).
    public func sharedZones(account: String) -> [SharedZoneID] {
        var out: [SharedZoneID] = []
        for (owner, zones) in sharing.zones {
            for (name, zone) in zones where zone.share?.participants[account]?.acceptance == .accepted {
                out.append(SharedZoneID(zoneName: name, ownerName: owner))
            }
        }
        return out.sorted { ($0.ownerName, $0.zoneName) < ($1.ownerName, $1.zoneName) }
    }

    /// How many shared-database subscriptions `account` saved.
    public func sharedSubscriptions(account: String) -> Int { sharing.subscriptions[account] ?? 0 }

    /// How many injected share failures were thrown so far.
    public var shareFailuresTaken: Int { sharing.failuresTaken }

    // MARK: Transport API (FakeShareTransport)

    var currentShareHook: (@Sendable (ShareOp, String) async -> Void)? { sharing.hook }

    /// Network first, then an injected failure for `op`.
    func shareGate(_ op: ShareOp) throws {
        if networkDown { throw ShareTransportError.networkUnavailable }
        if var queue = sharing.failures[op], !queue.isEmpty {
            let error = queue.removeFirst()
            sharing.failures[op] = queue.isEmpty ? nil : queue
            sharing.failuresTaken += 1
            throw error
        }
    }

    func ownedEnsureZone(owner: String, zoneName: String) throws {
        try shareGate(.ensureZone)
        guard sharing.zones[owner]?[zoneName] == nil else { return }
        sharing.incarnation += 1
        sharing.zones[owner, default: [:]][zoneName] = FakeShareZone(incarnation: sharing.incarnation, created: audioNow())
    }

    /// Create-only: an existing share is returned as it is.
    func ownedEnsureShare(owner: String, zoneName: String) throws -> ShareStatus {
        try shareGate(.ensureShare)
        guard var zone = sharing.zones[owner]?[zoneName] else { throw ShareTransportError.zoneMissing }
        if let share = zone.share { return share.status }
        sharing.urlCounter += 1
        let url = URL(string: ShareInvitation.linkPrefix + String(format: "0fake%06d", sharing.urlCounter))!
        let share = FakeShare(url: url, publicPermission: .none, participants: [:])
        zone.share = share
        zone.save(name: Self.zoneShareName, type: Self.zoneShareType, fields: [:], now: audioNow())
        sharing.zones[owner]?[zoneName] = zone
        return share.status
    }

    func ownedShareStatus(owner: String, zoneName: String) throws -> ShareStatus? {
        try shareGate(.shareStatus)
        guard let zone = sharing.zones[owner]?[zoneName] else { throw ShareTransportError.zoneMissing }
        return zone.share?.status
    }

    func ownedSetReadOnly(owner: String, zoneName: String) throws -> ShareStatus {
        try shareGate(.setReadOnly)
        guard var zone = sharing.zones[owner]?[zoneName] else { throw ShareTransportError.zoneMissing }
        guard var share = zone.share else { throw ShareTransportError.notFound }
        var changed = false
        for (account, p) in share.participants where p.permission == .readWrite {
            share.participants[account]?.permission = .readOnly
            changed = true
        }
        if changed {
            zone.share = share
            touchShareRecord(&zone)
            sharing.zones[owner]?[zoneName] = zone
        }
        return share.status
    }

    func ownedHasShare(owner: String, zoneName: String) throws -> Bool {
        try shareGate(.systemHandle)
        guard let zone = sharing.zones[owner]?[zoneName] else { throw ShareTransportError.zoneMissing }
        return zone.share != nil
    }

    /// Every page since `token`, only `keys`. An expired token (another incarnation of the zone, or the account's
    /// tokens expired) starts again from nil, which makes the result complete. A fetch from nil lists only the live
    /// records and reports no deletions, as CloudKit does: the caller turns what it left out into tombstones.
    func ownedFetch(owner: String, zoneName: String, token: ShareChangeToken?, keys: [String]) throws -> OwnedFetchResult {
        try shareGate(.fetchOwned)
        guard let zone = sharing.zones[owner]?[zoneName] else { return .zoneMissing }
        let epoch = sharing.epochs[owner] ?? 0
        var since = 0
        var complete = true
        if let token, let decoded = FakeShareToken.decode(token), decoded.kind == .zone,
           decoded.incarnation == zone.incarnation, decoded.epoch == epoch {
            since = decoded.seq
            complete = false
        }
        // From nil (or restarted from nil) no deletion is reported.
        let (records, deletions) = zone.changes(since: since, keys: keys, deletionsAfter: complete ? zone.seq : 0)
        let next = FakeShareToken(kind: .zone, epoch: epoch, incarnation: zone.incarnation, seq: zone.seq).encoded
        return .changes(OwnedZoneChanges(records: records, deletions: deletions, token: next, complete: complete))
    }

    /// One request with `.changedKeys` saves (files read into `.asset`) and deletes.
    func ownedWrite(owner: String, zoneName: String, saves: [(name: String, type: String, fields: [String: ShareValue])],
                    deletes: [String]) throws -> [String: ShareWriteResult] {
        try shareGate(.write)
        guard saves.count + deletes.count <= FakeShareTransport.requestLimit,
              !saves.contains(where: { sharing.tooLarge.contains($0.name) }) else { throw ShareTransportError.tooLarge }
        guard var zone = sharing.zones[owner]?[zoneName] else { throw ShareTransportError.zoneMissing }
        // Per-record failures are taken first, so a `.zoneMissing` among them fails the request before anything lands.
        var injected: [String: ShareTransportError] = [:]
        for name in saves.map(\.name) + deletes {
            if let error = takeRecordFailure(name) { injected[name] = error }
        }
        if injected.values.contains(.zoneMissing) { throw ShareTransportError.zoneMissing }
        var results: [String: ShareWriteResult] = [:]
        for save in saves {
            if let error = injected[save.name] {
                results[save.name] = .failed(error)
                continue
            }
            if quotaFull || exceedsShareQuota(owner: owner, adding: Self.size(save.fields)) {
                results[save.name] = .failed(.quotaExceeded)
                continue
            }
            zone.save(name: save.name, type: save.type, fields: save.fields, now: audioNow())
            sharing.zones[owner]?[zoneName] = zone
            results[save.name] = .saved
        }
        for name in deletes {
            if let error = injected[name] {
                results[name] = .failed(error)
                continue
            }
            if zone.records.removeValue(forKey: name) != nil { zone.bump(name) }
            results[name] = .deleted
        }
        sharing.zones[owner]?[zoneName] = zone
        markShared(owner: owner, zoneName: zoneName)
        return results
    }

    /// Create-only: a record already there answers `.alreadyThere` with its scalars (never the audio).
    func ownedUploadAudio(owner: String, zoneName: String, name: String, fields: [String: ShareValue]) throws
        -> ShareAudioUploadOutcome {
        try shareGate(.uploadAudio)
        guard var zone = sharing.zones[owner]?[zoneName] else { throw ShareTransportError.zoneMissing }
        if let error = takeRecordFailure(name) { throw error }
        if let existing = zone.records[name] {
            var scalars = existing.fields
            scalars.removeValue(forKey: ShareKey.audio)
            return .alreadyThere(ShareFetchedRecord(recordName: name, recordType: existing.type, fields: scalars,
                                                    created: existing.created))
        }
        if quotaFull || exceedsShareQuota(owner: owner, adding: Self.size(fields)) {
            throw ShareTransportError.quotaExceeded
        }
        zone.save(name: name, type: ShareRecordType.audio.rawValue, fields: fields, now: audioNow())
        sharing.zones[owner]?[zoneName] = zone
        markShared(owner: owner, zoneName: zoneName)
        return .uploaded
    }

    func ownedDeleteZone(owner: String, zoneName: String) throws {
        try shareGate(.deleteZone)
        deleteShareZone(owner: owner, zoneName: zoneName)
    }

    func ownedListZones(owner: String) throws -> [OwnedShareZone] {
        try shareGate(.listZones)
        return (sharing.zones[owner] ?? [:]).compactMap { name, zone in
            guard let id = ShareZoneName.personID(zoneName: name) else { return nil }
            let dates = [Self.zoneShareName, ShareRecordName.info.name].compactMap { zone.records[$0]?.created }
            return OwnedShareZone(zoneName: name, personID: id, created: dates.min())
        }.sorted { $0.zoneName < $1.zoneName }
    }

    /// `shp.<id>` in the account's `Library` zone; `.zoneMissing` when that zone is gone.
    func libraryPersonExists(account: String, id: UUID) throws -> Bool {
        try shareGate(.personExists)
        guard zoneExists(account: account) else { throw ShareTransportError.zoneMissing }
        return record(account: account, recordName: SyncRecordID(type: .sharePerson, entityID: id).recordName) != nil
    }

    /// The share a link names, as `CKFetchShareMetadataOperation` finds it.
    func shareInvitation(account: String, url: URL) throws -> ShareInvitation {
        try shareGate(.invitation)
        for (owner, zones) in sharing.zones {
            for (name, zone) in zones where zone.share?.url == url {
                return ShareInvitation(ownerName: nil, url: url, zone: SharedZoneID(zoneName: name, ownerName: owner),
                                       isOwnShare: owner == account, platformHandle: nil, fakeOwnerAccount: owner)
            }
        }
        throw ShareAcceptError.unavailable
    }

    /// Accepts for `account`: the owner's own share is refused, a share that is gone or that does not list the
    /// account (specified recipients only) is unavailable; accepting again changes nothing.
    func shareAccept(account: String, owner: String, zoneName: String) throws -> AcceptedShare {
        try shareGate(.accept)
        guard owner != account else { throw ShareAcceptError.ownShare }
        guard let zone = sharing.zones[owner]?[zoneName], let share = zone.share,
              let p = share.participants[account], p.acceptance != .removed else { throw ShareAcceptError.unavailable }
        if p.acceptance != .accepted { acceptShare(participant: account, owner: owner, zoneName: zoneName) }
        return AcceptedShare(zone: SharedZoneID(zoneName: zoneName, ownerName: owner))
    }

    func sharedDatabaseChanges(account: String, token: ShareChangeToken?) throws -> SharedDatabaseFetchResult {
        try shareGate(.fetchSharedDatabase)
        let feed = sharing.feeds[account] ?? SharedFeed()
        let epoch = sharing.epochs[account] ?? 0
        var since = 0
        if let token {
            guard let decoded = FakeShareToken.decode(token), decoded.kind == .database, decoded.epoch == epoch else {
                return .tokenExpired
            }
            since = decoded.seq
        }
        var changed: [SharedZoneID] = [], deleted: [SharedZoneDeletion] = []
        if token == nil {
            // From nil, as CloudKit: the zones the account can read now, and no deletions.
            changed = sharedZones(account: account).sorted { (feed.zones[$0]?.seq ?? 0) < (feed.zones[$1]?.seq ?? 0) }
        } else {
            for (zone, entry) in feed.zones.sorted(by: { $0.value.seq < $1.value.seq }) where entry.seq > since {
                if let reason = entry.deleted { deleted.append(SharedZoneDeletion(zone: zone, reason: reason)) } else { changed.append(zone) }
            }
        }
        for (zone, left) in sharing.hiddenListings where left > 0 {
            changed.removeAll { $0 == zone }
            sharing.hiddenListings[zone] = left - 1
        }
        let next = FakeShareToken(kind: .database, epoch: epoch, incarnation: 0, seq: feed.seq).encoded
        return .changes(SharedDatabaseChanges(changed: changed, deleted: deleted, token: next))
    }

    func sharedZonePage(account: String, zone id: SharedZoneID, token: ShareChangeToken?, keys: [String]) throws
        -> SharedZoneFetchResult {
        try shareGate(.fetchSharedZone)
        if sharing.missingOnce.remove(id) != nil { return .zoneMissing }
        guard let zone = readableZone(account: account, id) else { return .zoneMissing }
        let epoch = sharing.epochs[account] ?? 0
        var since = 0
        // A fetch that started from nil reports no deletion made before it started, on any of its pages.
        var deletionsAfter = zone.seq
        if let token {
            guard let decoded = FakeShareToken.decode(token), decoded.kind == .zone, decoded.epoch == epoch,
                  decoded.incarnation == zone.incarnation else { return .tokenExpired }
            since = decoded.seq
            deletionsAfter = decoded.deletionsAfter ?? 0
        }
        let names = zone.changed.filter { $0.value > since && (zone.records[$0.key] != nil || $0.value > deletionsAfter) }
            .sorted { $0.value < $1.value }
        let page = names.prefix(sharing.pageSize)
        let lastSeq = page.last?.value ?? max(since, zone.seq)
        let (records, deletions) = zone.changes(since: since, keys: keys, deletionsAfter: deletionsAfter,
                                                only: Set(page.map(\.key)))
        let more = names.count > page.count
        let next = FakeShareToken(kind: .zone, epoch: epoch, incarnation: zone.incarnation,
                                  seq: more ? lastSeq : zone.seq, deletionsAfter: more ? deletionsAfter : nil).encoded
        return .page(SharedZonePage(records: records, deletions: deletions, token: next, moreComing: more))
    }

    func sharedProbe(account: String, zone id: SharedZoneID) -> SharedZoneProbe {
        if (try? shareGate(.probe)) == nil { return .unknown }
        return readableZone(account: account, id) == nil ? .gone : .present
    }

    /// The `xa.` record's scalars and audio bytes (one byte flipped after `corruptNextShareDownload`).
    func sharedAudio(account: String, zone id: SharedZoneID, recordingID: UUID) throws -> (Data, [String: ShareValue]) {
        try shareGate(.downloadAudio)
        guard let zone = readableZone(account: account, id) else { throw ShareTransportError.zoneMissing }
        guard let record = zone.records[ShareRecordName.audio(recordingID).name],
              case .asset(var data)? = record.fields[ShareKey.audio] else { throw ShareTransportError.notFound }
        if sharing.corruptDownloads.remove(recordingID) != nil, !data.isEmpty {
            let i = data.startIndex + data.count / 2
            data[i] ^= 0xFF
        }
        return (data, record.fields)
    }

    /// The `xa.` records of `recordingIDs` with `keys` only (never `audio`); ids with no `xa.` are left out.
    func sharedAudioScalars(account: String, zone id: SharedZoneID, recordingIDs: [UUID], keys: [String]) throws
        -> [UUID: ShareFetchedRecord] {
        try shareGate(.fetchAudioScalars)
        guard let zone = readableZone(account: account, id) else { throw ShareTransportError.zoneMissing }
        var found: [UUID: ShareFetchedRecord] = [:]
        for recordingID in recordingIDs {
            let name = ShareRecordName.audio(recordingID).name
            guard let stored = zone.records[name] else { continue }
            var fields: [String: ShareValue] = [:]
            for key in keys where key != ShareKey.audio && (ShareRecordType(rawValue: stored.type)?.allKeys.contains(key) ?? false) {
                fields[key] = stored.fields[key] ?? .null
            }
            found[recordingID] = ShareFetchedRecord(recordName: name, recordType: stored.type, fields: fields,
                                                    created: stored.created)
        }
        return found
    }

    func sharedLeave(account: String, zone id: SharedZoneID) throws {
        try shareGate(.leave)
        removeParticipant(owner: id.ownerName, zoneName: id.zoneName, account: account)
    }

    func sharedSubscribe(account: String) throws {
        try shareGate(.subscribe)
        sharing.subscriptions[account, default: 0] += 1
    }

    // MARK: Helpers

    /// A zone `account` may read: it exists, has a share, and lists the account as accepted.
    private func readableZone(account: String, _ id: SharedZoneID) -> FakeShareZone? {
        guard let zone = sharing.zones[id.ownerName]?[id.zoneName],
              zone.share?.participants[account]?.acceptance == .accepted else { return nil }
        return zone
    }

    private func removeParticipant(owner: String, zoneName: String, account: String) {
        guard var zone = sharing.zones[owner]?[zoneName], var share = zone.share,
              let p = share.participants.removeValue(forKey: account) else { return }
        zone.share = share
        touchShareRecord(&zone)
        sharing.zones[owner]?[zoneName] = zone
        if p.acceptance == .accepted {
            markSharedDeleted(owner: owner, zoneName: zoneName, accounts: [account], reason: .deleted)
        }
    }

    /// The share record changed (participants, permission): a modification in the zone's feed.
    private func touchShareRecord(_ zone: inout FakeShareZone) {
        let created = zone.records[Self.zoneShareName]?.created ?? audioNow()
        zone.records[Self.zoneShareName] = StoredShareRecord(type: Self.zoneShareType, fields: [:], created: created)
        zone.bump(Self.zoneShareName)
    }

    /// The zone changed: every accepted participant's shared database lists it (or only `accounts`).
    private func markShared(owner: String, zoneName: String, accounts: [String]? = nil) {
        guard let zone = sharing.zones[owner]?[zoneName], let share = zone.share else { return }
        let targets = accounts ?? share.participants.filter { $0.value.acceptance == .accepted }.map(\.key)
        for account in targets {
            var feed = sharing.feeds[account] ?? SharedFeed()
            feed.seq += 1
            feed.zones[SharedZoneID(zoneName: zoneName, ownerName: owner)] = (feed.seq, nil)
            sharing.feeds[account] = feed
        }
    }

    private func markSharedDeleted(owner: String, zoneName: String, accounts: [String], reason: SharedZoneDeletionReason) {
        for account in accounts {
            var feed = sharing.feeds[account] ?? SharedFeed()
            feed.seq += 1
            feed.zones[SharedZoneID(zoneName: zoneName, ownerName: owner)] = (feed.seq, reason)
            sharing.feeds[account] = feed
        }
    }

    private func exceedsShareQuota(owner: String, adding bytes: Int64) -> Bool {
        guard let quota = sharing.quota else { return false }
        let used = (sharing.zones[owner] ?? [:]).values.reduce(Int64(0)) { total, zone in
            total + zone.records.values.reduce(Int64(0)) { $0 + Self.size($1.fields) }
        }
        return used + bytes > quota
    }

    private func takeRecordFailure(_ name: String) -> ShareTransportError? {
        guard var queue = sharing.recordFailures[name], !queue.isEmpty else { return nil }
        let error = queue.removeFirst()
        sharing.recordFailures[name] = queue.isEmpty ? nil : queue
        sharing.failuresTaken += 1
        return error
    }

    /// The bytes a record's assets, byte fields and files hold (what the fake's quota counts; a file by its size,
    /// since an upload sends the audio as a file).
    static func size(_ fields: [String: ShareValue]) -> Int64 {
        fields.values.reduce(Int64(0)) { total, value in
            switch value {
            case .asset(let d), .bytes(let d): total + Int64(d.count)
            case .file(let url):
                total + ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0)
            default: total
            }
        }
    }
}

/// The whole sharing state of a `FakeCloud` (one stored property; the rest of the fake keeps its own).
struct FakeSharingState {
    var zones: [String: [String: FakeShareZone]] = [:]
    var feeds: [String: SharedFeed] = [:]
    var epochs: [String: Int] = [:]
    var failures: [FakeCloud.ShareOp: [ShareTransportError]] = [:]
    var recordFailures: [String: [ShareTransportError]] = [:]
    var failuresTaken = 0
    var corruptDownloads: Set<UUID> = []
    var tooLarge: Set<String> = []
    var hook: (@Sendable (FakeCloud.ShareOp, String) async -> Void)?
    var quota: Int64?
    var urlCounter = 0
    var incarnation = 0
    var pageSize = 400
    var subscriptions: [String: Int] = [:]
    var missingOnce: Set<SharedZoneID> = []
    var hiddenListings: [SharedZoneID: Int] = [:]
}

/// One account's shared-database feed: each zone's last change (or deletion) by sequence.
struct SharedFeed {
    var seq = 0
    var zones: [SharedZoneID: (seq: Int, deleted: SharedZoneDeletionReason?)] = [:]
}

/// One share zone in the owner's private database.
struct FakeShareZone {
    /// Which creation of the zone this is: a token from an earlier one is expired.
    var incarnation: Int
    var created: Date
    var records: [String: FakeCloud.StoredShareRecord] = [:]
    /// recordName → sequence of its last change (save or delete).
    var changed: [String: Int] = [:]
    var seq = 0
    var share: FakeCloud.FakeShare?

    init(incarnation: Int, created: Date) { self.incarnation = incarnation; self.created = created }

    mutating func bump(_ name: String) {
        seq += 1
        changed[name] = seq
    }

    /// `.changedKeys`: sent keys replace (null clears), unsent keys stay. A file is read into `.asset`.
    mutating func save(name: String, type: String, fields: [String: ShareValue], now: Date) {
        var record = records[name] ?? FakeCloud.StoredShareRecord(type: type, fields: [:], created: now)
        for (key, value) in fields {
            switch value {
            case .null: record.fields.removeValue(forKey: key)
            case .file(let url): record.fields[key] = .asset((try? Data(contentsOf: url)) ?? Data())
            default: record.fields[key] = value
            }
        }
        records[name] = record
        bump(name)
    }

    /// Records changed since `since` (latest state, only `keys`; an asked key that is not set reads `.null`, except
    /// on the system share record, which has none of ours) and deletions, in change order; `only` limits the names.
    /// Only deletions after `deletionsAfter` are reported: a fetch that starts from nil passes the zone's sequence
    /// then, so it lists only live records and no deletions, as CloudKit does for a fetch with no token.
    func changes(since: Int, keys: [String], deletionsAfter: Int = 0,
                 only: Set<String>? = nil) -> ([ShareFetchedRecord], [ShareFetchedDeletion]) {
        var records: [ShareFetchedRecord] = [], deletions: [ShareFetchedDeletion] = []
        for (name, seq) in changed.sorted(by: { $0.value < $1.value }) where seq > since && (only?.contains(name) ?? true) {
            if self.records[name] == nil && seq <= deletionsAfter { continue }
            if let stored = self.records[name] {
                var fields: [String: ShareValue] = [:]
                if stored.type != FakeCloud.zoneShareType {
                    for key in keys where ShareRecordType(rawValue: stored.type)?.allKeys.contains(key) ?? false {
                        fields[key] = stored.fields[key] ?? .null
                    }
                }
                records.append(ShareFetchedRecord(recordName: name, recordType: stored.type, fields: fields,
                                                  created: stored.created))
            } else {
                deletions.append(ShareFetchedDeletion(recordName: name, recordType: Self.type(ofDeleted: name)))
            }
        }
        return (records, deletions)
    }

    /// The type a deleted record had, from its name (as CloudKit's deletion reports carry it).
    static func type(ofDeleted name: String) -> String {
        if name == FakeCloud.zoneShareName { return FakeCloud.zoneShareType }
        return ShareRecordName(name)?.type.rawValue ?? ""
    }
}

/// The fake's change token: which feed, the account's token epoch, the zone's incarnation and the sequence seen.
struct FakeShareToken: Codable, Equatable {
    enum Kind: String, Codable { case zone, database, audio }
    var kind: Kind
    var epoch: Int
    var incarnation: Int
    var seq: Int
    /// Set on the pages after the first of a fetch that started from nil: deletions up to this sequence happened
    /// before the fetch started and are not reported.
    var deletionsAfter: Int? = nil

    var encoded: ShareChangeToken { ShareChangeToken(data: (try? JSONEncoder().encode(self)) ?? Data()) }
    static func decode(_ token: ShareChangeToken) -> FakeShareToken? { try? JSONDecoder().decode(Self.self, from: token.data) }
}
