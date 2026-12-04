import CryptoKit
import Foundation
import os
import SwiftData
import TranscribeCore

/// The (account, environment) pair every row of `Sharing.store` belongs to (`sharing.md`). Reads and writes name one
/// pair; rows of every other pair are kept and hidden, never deleted (an account or environment change is not a
/// server signal).
public struct SharingScope: Hashable, Sendable {
    /// The account hash (SHA-256 of the user record name, as `SyncTransport.accountHash()`).
    public let accountHash: String
    /// The iCloud environment ("Development", "Production"), or `noEnvironment` with a fake iCloud.
    public let environment: String

    /// The environment of a fake iCloud (tests, UI tests, the fake engine), where there is none.
    public static let noEnvironment = "none"

    public init(accountHash: String, environment: String?) {
        self.accountHash = accountHash
        self.environment = environment ?? Self.noEnvironment
    }

    /// `account|environment|part|…`: every row's key starts with its pair.
    func key(_ parts: String...) -> String { ([accountHash, environment] + parts).joined(separator: "|") }
}

/// The recipient's own summary of one (owner, recording): the `ReceivedSummary` key in `Library.store`.
public struct SharedRecordingRef: Hashable, Sendable {
    public let ownerKey: String
    public let recordingID: UUID
    public init(ownerKey: String, recordingID: UUID) { self.ownerKey = ownerKey; self.recordingID = recordingID }
}

/// A removal worked out before anything is deleted (`SharingStore.planSenderRemoval`, `planCopyRemoval`). The caller
/// deletes each orphaned `ReceivedSummary` in `Library.store` first, then `commit`s the removal in the same
/// `Sharing.store` save as the page's token (`inOneSave`), then deletes the freed files. An interruption before the
/// commit leaves the copies and the token as they were, so the next fetch brings the same signal and plans the same
/// removal again; one after it leaves only files, which the launch clean-up deletes.
public struct SharedRemoval: Equatable, Sendable {
    /// The keys of the copies to remove.
    public var copyKeys: [String] = []
    /// The sender row to remove with them (a whole zone went), if there is one.
    public var senderKey: String?
    /// (owner, recording) pairs no copy is left of, through any zone, in any (account, environment) pair: their
    /// `ReceivedSummary` goes (`LibraryStore.deleteReceivedSummary`). `Library.store` has no account or environment, so
    /// a summary a hidden pair still has a copy of stays until that pair's own removal.
    public var orphanedRecordings: [SharedRecordingRef] = []
    /// `SharedAudio/` files that no copy of any pair names once these copies go: delete them after the commit.
    public var freedAudioFiles: [String] = []

    public var isEmpty: Bool { copyKeys.isEmpty && senderKey == nil }
}

/// The single writer of `Sharing.store` (`SharingSchemaV1`). Every method is one transaction with at most one save, on
/// the main actor, like `LibraryStore`; inside `inOneSave` the calls share one save (a fetched page and its token). It holds caches and copies only: the coordinators decide what to fetch, write
/// and remove (only on an explicit server signal); this store keeps rows per (account, environment) and never deletes
/// another pair's.
@MainActor
public final class SharingStore {
    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "sharing")

    public let context: ModelContext
    /// Kept alive with the store (a `ModelContext` does not keep its container).
    private let container: ModelContainer
    let clock: AppClock

    public init(container: ModelContainer, clock: AppClock) {
        self.container = container
        self.context = container.mainContext
        self.clock = clock
    }

    /// Open `inOneSave` calls: while above 0, methods leave their changes for the outermost call to save.
    private var batchDepth = 0

    /// Goes up whenever the set of live owned copies (rows with no tombstone, in any pair) may have changed: a row
    /// made, a tombstone set or cleared, a zone's rows deleted. A pass compares it before and after, so the views that
    /// read the copies (`ShareOwnerCoordinator.copyState`) redraw only when a copy came or went, without reading every
    /// zone's rows (a content change of a live copy leaves it alone). In memory only.
    public private(set) var liveCopiesGeneration = 0

    /// Counts the saves that changed a received copy or sender (what the recipient's lists show), so the lists are
    /// built again only then (`SharedWithMeCoordinator.sections()`; final review: a fetch that brought nothing used to
    /// rebuild them, decoding every shared transcript on the main actor).
    public private(set) var receivedGeneration = 0

    private func saveIfChanged() throws {
        guard batchDepth == 0, context.hasChanges else { return }
        let received = (context.insertedModelsArray + context.changedModelsArray + context.deletedModelsArray)
            .contains { $0 is SharedCopy || $0 is SharedSender }
        try context.save()
        if received { receivedGeneration += 1 }
    }

    /// Runs `body` with every store call in it sharing one save, made at the end (`sharing.md`: each page applied and
    /// its token saved in one `Sharing.store` save). If `body` or the save throws, every change in it is rolled back.
    public func inOneSave<T>(_ body: () throws -> T) throws -> T {
        batchDepth += 1
        let value: T
        do {
            value = try body()
        } catch {
            batchDepth -= 1
            if batchDepth == 0 { context.rollback() }
            throw error
        }
        batchDepth -= 1
        if batchDepth == 0 {
            do { try saveIfChanged() } catch { context.rollback(); throw error }
        }
        return value
    }

    // MARK: Install

    /// This install's random `writerSalt`, made and saved the first time it is asked for.
    public func writerSalt() throws -> String {
        if let row = try context.fetch(FetchDescriptor<SharingInstall>()).first { return row.writerSalt }
        let salt = UUID().uuidString + UUID().uuidString
        context.insert(SharingInstall(writerSalt: salt))
        try saveIfChanged()
        return salt
    }

    // MARK: Owner: zones

    /// This pair's zones, by name.
    public func ownedZones(_ scope: SharingScope) throws -> [OwnedZone] {
        let account = scope.accountHash, environment = scope.environment
        return try context.fetch(FetchDescriptor<OwnedZone>(predicate: #Predicate {
            $0.accountHash == account && $0.environment == environment
        })).sorted { $0.zoneName < $1.zoneName }
    }

    public func ownedZone(_ scope: SharingScope, zoneName: String) throws -> OwnedZone? {
        let key = scope.key(zoneName)
        return try context.fetch(FetchDescriptor<OwnedZone>(predicate: #Predicate { $0.key == key })).first
    }

    /// Edits the zone's row, made first when there is none, and saves if anything changed.
    public func updateOwnedZone(_ scope: SharingScope, zoneName: String, _ edit: (OwnedZone) -> Void) throws {
        let zone: OwnedZone
        if let existing = try ownedZone(scope, zoneName: zoneName) {
            zone = existing
        } else {
            zone = OwnedZone(key: scope.key(zoneName), accountHash: scope.accountHash, environment: scope.environment,
                             zoneName: zoneName)
            context.insert(zone)
        }
        edit(zone)
        try saveIfChanged()
    }

    /// The zone is gone from the server (deleted by this device, or `zoneNotFound`): its row and every copy row go.
    public func deleteOwnedZone(_ scope: SharingScope, zoneName: String) throws {
        if let zone = try ownedZone(scope, zoneName: zoneName) { context.delete(zone) }
        for copy in try ownedCopies(scope, zoneName: zoneName) {
            if !copy.isTombstone { liveCopiesGeneration += 1 }
            context.delete(copy)
        }
        try saveIfChanged()
    }

    // MARK: Owner: what a zone holds

    /// The zone's records as last seen, tombstones included, by name.
    public func ownedCopies(_ scope: SharingScope, zoneName: String) throws -> [OwnedCopy] {
        let account = scope.accountHash, environment = scope.environment
        return try context.fetch(FetchDescriptor<OwnedCopy>(predicate: #Predicate {
            $0.accountHash == account && $0.environment == environment && $0.zoneName == zoneName
        })).sorted { $0.recordName < $1.recordName }
    }

    private func ownedCopy(_ scope: SharingScope, zoneName: String, recordName: String) throws -> OwnedCopy? {
        let key = scope.key(zoneName, recordName)
        return try context.fetch(FetchDescriptor<OwnedCopy>(predicate: #Predicate { $0.key == key })).first
    }

    /// The zone holds the record as last seen (a row with no tombstone): one keyed count, no rows read.
    public func hasLiveOwnedCopy(_ scope: SharingScope, zoneName: String, recordName: String) throws -> Bool {
        let key = scope.key(zoneName, recordName)
        var live = FetchDescriptor<OwnedCopy>(predicate: #Predicate { $0.key == key && $0.deletedAt == nil })
        live.fetchLimit = 1
        return try context.fetchCount(live) > 0
    }

    /// A record is on the server as given (an owned fetch saw it, or this device wrote it): the row is made or
    /// updated, and a tombstone is cleared. The contested count is kept (it counts this launch's contested writes;
    /// `resetContested` clears it at launch).
    public func recordOwnedCopy(_ scope: SharingScope, zoneName: String, recordName: String, contentHash: String,
                                writer: String, pv: Int) throws {
        if let row = try ownedCopy(scope, zoneName: zoneName, recordName: recordName) {
            if row.contentHash != contentHash { row.contentHash = contentHash }
            if row.writer != writer { row.writer = writer }
            if row.pv != pv { row.pv = pv }
            if row.deletedAt != nil { row.deletedAt = nil; row.deletedBy = nil; liveCopiesGeneration += 1 }
        } else {
            liveCopiesGeneration += 1
            context.insert(OwnedCopy(key: scope.key(zoneName, recordName), accountHash: scope.accountHash,
                                     environment: scope.environment, zoneName: zoneName, recordName: recordName,
                                     contentHash: contentHash, writer: writer, pv: pv))
        }
        try saveIfChanged()
    }

    /// A record was deleted on the server: its row becomes a tombstone, `deletedBy` its last writer (nil when this
    /// device never saw it). An existing tombstone is left as it is.
    public func tombstoneOwnedCopy(_ scope: SharingScope, zoneName: String, recordName: String) throws {
        if let row = try ownedCopy(scope, zoneName: zoneName, recordName: recordName) {
            guard row.deletedAt == nil else { return }
            row.deletedBy = row.writer
            row.deletedAt = clock.now
            liveCopiesGeneration += 1
        } else {
            let row = OwnedCopy(key: scope.key(zoneName, recordName), accountHash: scope.accountHash,
                                environment: scope.environment, zoneName: zoneName, recordName: recordName,
                                contentHash: "", writer: "", pv: 0)
            row.deletedAt = clock.now
            context.insert(row)
        }
        try saveIfChanged()
    }

    /// A complete fetch from nil is server truth: every live row it did not list was deleted on the server and becomes
    /// a tombstone (`deletedBy` its last writer), as a deletion in the feed does, so a create where another device
    /// removed the record stays contested whichever kind of fetch saw the removal. Tombstones stay.
    public func dropOwnedCopies(_ scope: SharingScope, zoneName: String, keeping listed: Set<String>) throws {
        let now = clock.now
        for row in try ownedCopies(scope, zoneName: zoneName) where !row.isTombstone && !listed.contains(row.recordName) {
            row.deletedBy = row.writer
            row.deletedAt = now
            liveCopiesGeneration += 1
        }
        try saveIfChanged()
    }

    /// Counts one more contested write of the record (the row is made if missing) and returns the count.
    @discardableResult
    public func bumpContested(_ scope: SharingScope, zoneName: String, recordName: String) throws -> Int {
        let row: OwnedCopy
        if let existing = try ownedCopy(scope, zoneName: zoneName, recordName: recordName) {
            row = existing
        } else {
            row = OwnedCopy(key: scope.key(zoneName, recordName), accountHash: scope.accountHash,
                            environment: scope.environment, zoneName: zoneName, recordName: recordName,
                            contentHash: "", writer: "", pv: 0)
            context.insert(row)
            liveCopiesGeneration += 1
        }
        row.contested += 1
        try saveIfChanged()
        return row.contested
    }

    /// Sets one record's contested count back to 0 (its target changed: `ShareOwnerCoordinator.admitContested`).
    public func clearContested(_ scope: SharingScope, zoneName: String, recordName: String) throws {
        guard let row = try ownedCopy(scope, zoneName: zoneName, recordName: recordName), row.contested != 0 else { return }
        row.contested = 0
        try saveIfChanged()
    }

    /// Sets every row's contested count back to 0, in every pair (the cap counts per launch: `sharing.md` step 4).
    /// Called by `launchCleanUp`, before the first pass. Returns how many rows it reset.
    @discardableResult
    public func resetContested() throws -> Int {
        let rows = try context.fetch(FetchDescriptor<OwnedCopy>(predicate: #Predicate { $0.contested != 0 }))
        for row in rows { row.contested = 0 }
        try saveIfChanged()
        return rows.count
    }

    // MARK: Recipient: the shared database

    public func sharedDatabaseToken(_ scope: SharingScope) throws -> Data? {
        let key = scope.key()
        return try context.fetch(FetchDescriptor<SharedDatabaseCursor>(predicate: #Predicate { $0.key == key })).first?.token
    }

    public func setSharedDatabaseToken(_ scope: SharingScope, _ token: Data?) throws {
        let key = scope.key()
        if let row = try context.fetch(FetchDescriptor<SharedDatabaseCursor>(predicate: #Predicate { $0.key == key })).first {
            if row.token != token { row.token = token }
        } else {
            let row = SharedDatabaseCursor(key: key, accountHash: scope.accountHash, environment: scope.environment)
            row.token = token
            context.insert(row)
        }
        try saveIfChanged()
    }

    // MARK: Recipient: senders

    /// This pair's senders, first seen first (then by key).
    public func senders(_ scope: SharingScope) throws -> [SharedSender] {
        let account = scope.accountHash, environment = scope.environment
        return try context.fetch(FetchDescriptor<SharedSender>(predicate: #Predicate {
            $0.accountHash == account && $0.environment == environment
        })).sorted { ($0.firstSeenAt, $0.key) < ($1.firstSeenAt, $1.key) }
    }

    public func sender(_ scope: SharingScope, ownerKey: String, zoneName: String) throws -> SharedSender? {
        let key = scope.key(ownerKey, zoneName)
        return try context.fetch(FetchDescriptor<SharedSender>(predicate: #Predicate { $0.key == key })).first
    }

    /// Edits the sender's row, made first (seen now) when there is none, and saves if anything changed.
    public func updateSender(_ scope: SharingScope, ownerKey: String, zoneName: String,
                             _ edit: (SharedSender) -> Void) throws {
        let row: SharedSender
        if let existing = try sender(scope, ownerKey: ownerKey, zoneName: zoneName) {
            row = existing
        } else {
            row = SharedSender(key: scope.key(ownerKey, zoneName), accountHash: scope.accountHash,
                               environment: scope.environment, ownerKey: ownerKey, zoneName: zoneName,
                               firstSeenAt: clock.now)
            context.insert(row)
        }
        edit(row)
        try saveIfChanged()
    }

    /// Plans removing the sender and every copy from their zone (the zone was deleted in the shared database, the share
    /// was revoked, or the user stopped receiving). Only for an explicit server signal. Deletes nothing: see
    /// `SharedRemoval` for the order, then `commit`.
    public func planSenderRemoval(_ scope: SharingScope, ownerKey: String, zoneName: String) throws -> SharedRemoval {
        var removal = try plan(try copies(scope, ownerKey: ownerKey, zoneName: zoneName))
        removal.senderKey = try sender(scope, ownerKey: ownerKey, zoneName: zoneName)?.key
        return removal
    }

    // MARK: Recipient: copies

    /// The key of the copy of `recordingID` from one owner's zone.
    public nonisolated static func copyKey(_ scope: SharingScope, ownerKey: String, zoneName: String,
                                           recordingID: UUID) -> String {
        scope.key(ownerKey, zoneName, recordingID.uuidString)
    }

    /// This pair's copies, newest recording first (then by key).
    public func copies(_ scope: SharingScope) throws -> [SharedCopy] {
        let account = scope.accountHash, environment = scope.environment
        return try context.fetch(FetchDescriptor<SharedCopy>(predicate: #Predicate {
            $0.accountHash == account && $0.environment == environment
        })).sorted(by: Self.newestFirst)
    }

    /// Marks every copy of one owner's recording in this pair seen (the lists show one item for them, unseen while
    /// any is). Saves when one changed; returns whether one did.
    @discardableResult
    public func markSeen(_ scope: SharingScope, ownerKey: String, recordingID: UUID) throws -> Bool {
        let account = scope.accountHash, environment = scope.environment
        let rows = try context.fetch(FetchDescriptor<SharedCopy>(predicate: #Predicate {
            $0.accountHash == account && $0.environment == environment && $0.ownerKey == ownerKey
                && $0.recordingID == recordingID && $0.isUnseen
        }))
        guard !rows.isEmpty else { return false }
        for row in rows { row.isUnseen = false }
        try saveIfChanged()
        return true
    }

    /// The copies from one owner's zone, newest recording first.
    public func copies(_ scope: SharingScope, ownerKey: String, zoneName: String) throws -> [SharedCopy] {
        let account = scope.accountHash, environment = scope.environment
        return try context.fetch(FetchDescriptor<SharedCopy>(predicate: #Predicate {
            $0.accountHash == account && $0.environment == environment && $0.ownerKey == ownerKey
                && $0.zoneName == zoneName
        })).sorted(by: Self.newestFirst)
    }

    public func copy(key: String) throws -> SharedCopy? {
        try context.fetch(FetchDescriptor<SharedCopy>(predicate: #Predicate { $0.key == key })).first
    }

    nonisolated static func newestFirst(_ a: SharedCopy, _ b: SharedCopy) -> Bool {
        a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.key < b.key
    }

    /// Edits the copy of `recordingID` from one owner's zone, made first (received now, unseen) with the given
    /// level, date, length and hash when there is none; `updatedAt` moves when anything changed. Saves if anything
    /// changed. Returns the copy's key.
    @discardableResult
    public func updateCopy(_ scope: SharingScope, ownerKey: String, zoneName: String, recordingID: UUID,
                           level: ShareLevel, createdAt: Date, duration: Double, contentHash: String,
                           _ edit: (SharedCopy) -> Void) throws -> String {
        let key = Self.copyKey(scope, ownerKey: ownerKey, zoneName: zoneName, recordingID: recordingID)
        let row: SharedCopy
        if let existing = try copy(key: key) {
            row = existing
        } else {
            row = SharedCopy(key: key, accountHash: scope.accountHash, environment: scope.environment,
                             ownerKey: ownerKey, zoneName: zoneName, recordingID: recordingID,
                             levelRaw: level.rawValue, createdAt: createdAt, duration: duration,
                             contentHash: contentHash, receivedAt: clock.now)
            context.insert(row)
        }
        edit(row)
        if context.hasChanges, row.updatedAt != clock.now { row.updatedAt = clock.now }
        try saveIfChanged()
        return key
    }

    /// Plans removing the copies of `recordingIDs` from one owner's zone (their `xr.` was deleted on the server, or a
    /// complete fetch from nil no longer lists them). Only for an explicit server signal. Deletes nothing: see
    /// `SharedRemoval` for the order, then `commit`.
    public func planCopyRemoval(_ scope: SharingScope, ownerKey: String, zoneName: String,
                                recordingIDs: Set<UUID>) throws -> SharedRemoval {
        try plan(try copies(scope, ownerKey: ownerKey, zoneName: zoneName).filter { recordingIDs.contains($0.recordingID) })
    }

    /// What removing `rows` leaves to do: the (owner, recording) pairs no other copy of any pair names, and the audio
    /// files no other copy of any pair names. Reads only.
    private func plan(_ rows: [SharedCopy]) throws -> SharedRemoval {
        var removal = SharedRemoval()
        let going = Set(rows.map(\.key))
        removal.copyKeys = going.sorted()
        let refs = Set(rows.map { SharedRecordingRef(ownerKey: $0.ownerKey, recordingID: $0.recordingID) })
        let files = Set(rows.compactMap(\.audioFileName))
        var left = Set<SharedRecordingRef>(), named = Set<String>()
        for copy in try context.fetch(FetchDescriptor<SharedCopy>()) where !going.contains(copy.key) {
            left.insert(SharedRecordingRef(ownerKey: copy.ownerKey, recordingID: copy.recordingID))
            if let file = copy.audioFileName { named.insert(file) }
        }
        removal.orphanedRecordings = refs.subtracting(left)
            .sorted { ($0.ownerKey, $0.recordingID.uuidString) < ($1.ownerKey, $1.recordingID.uuidString) }
        removal.freedAudioFiles = files.subtracting(named).sorted()
        return removal
    }

    /// Deletes a planned removal's copies and sender (one save, or the enclosing `inOneSave`'s). Rows already gone are
    /// skipped, so committing again changes nothing.
    public func commit(_ removal: SharedRemoval) throws {
        for key in removal.copyKeys { if let row = try copy(key: key) { context.delete(row) } }
        if let key = removal.senderKey,
           let row = try context.fetch(FetchDescriptor<SharedSender>(predicate: #Predicate { $0.key == key })).first {
            context.delete(row)
        }
        try saveIfChanged()
    }

    // MARK: Recipient: audio

    nonisolated static let audioFileNamespace = "ai.w2solutions.transcribe.shared-audio:"

    /// The `SharedAudio/` file name of a copy's audio, `<derived UUID>.m4a`: one file per copy, so two copies of one
    /// recording (two zones, or another pair) never share or overwrite a file. Derived from the copy key like
    /// `ReceivedSummaryID`; logs show only the name.
    public nonisolated static func audioFileName(copyKey: String) -> String {
        var bytes = Array(SHA256.hash(data: Data((audioFileNamespace + copyKey).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80   // version 8
        bytes[8] = (bytes[8] & 0x3F) | 0x80   // RFC 9562 variant
        let id = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                             bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        return "\(id.uuidString).m4a"
    }

    /// The copy has no audio any more (a level drop below audio, or its `xa.` deleted on the server): its audio fields
    /// are cleared, and its file is returned for the caller to delete (after the save) only when no other copy of any
    /// pair names it. Every delete of a `SharedAudio/` file goes through this, a removal's `freedAudioFiles`, or
    /// `launchCleanUp`.
    @discardableResult
    public func releaseAudio(copyKey: String) throws -> String? {
        guard let row = try copy(key: copyKey) else { return nil }
        let file = row.audioFileName
        if row.audioFileName != nil { row.audioFileName = nil }
        if row.audioInCloud { row.audioInCloud = false }
        if row.audioBytes != 0 { row.audioBytes = 0 }
        if row.audioSHA256 != nil { row.audioSHA256 = nil }
        if row.audioFormat != nil { row.audioFormat = nil }
        if context.hasChanges, row.updatedAt != clock.now { row.updatedAt = clock.now }
        try saveIfChanged()
        guard let file else { return nil }
        var d = FetchDescriptor<SharedCopy>(predicate: #Predicate { $0.audioFileName == file })
        d.fetchLimit = 1
        return try context.fetch(d).isEmpty ? file : nil
    }

    // MARK: Files

    /// Every `SharedAudio/` file a copy of any pair names, hidden pairs included.
    public func audioFileNamesInUse() throws -> Set<String> {
        var d = FetchDescriptor<SharedCopy>(predicate: #Predicate { $0.audioFileName != nil })
        d.propertiesToFetch = [\.audioFileName]
        return Set(try context.fetch(d).compactMap(\.audioFileName))
    }

    /// At launch, before any transfer or pass starts: empties the scratch folders, deletes the `SharedAudio/` files that
    /// no copy of any pair names (a download that ended between its move and its save, or a removal committed before
    /// its files went), and resets the contested counts (`resetContested`). A file a hidden pair's copy names is kept.
    /// Returns the shared audio files deleted.
    @discardableResult
    public func launchCleanUp(paths: AppPaths) -> [String] {
        paths.clearSharingScratch()
        do { try resetContested() } catch {
            Self.log.error("Could not reset the contested counts: \(error.localizedDescription, privacy: .public)")
        }
        guard let inUse = try? audioFileNamesInUse() else { return [] }
        let fm = FileManager.default
        var deleted: [String] = []
        for file in (try? fm.contentsOfDirectory(at: paths.sharedAudioDirectory, includingPropertiesForKeys: nil)) ?? []
        where !inUse.contains(file.lastPathComponent) {
            if (try? fm.removeItem(at: file)) != nil { deleted.append(file.lastPathComponent) }
        }
        if !deleted.isEmpty { Self.log.notice("Removed \(deleted.count, privacy: .public) shared audio files no copy names") }
        return deleted.sorted()
    }
}
