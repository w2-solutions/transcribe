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

/// What removing copies leaves for the caller to do, outside this store.
public struct SharedRemoval: Equatable, Sendable {
    /// The keys of the copies removed.
    public var copyKeys: [String] = []
    /// (owner, recording) pairs this account and environment no longer has a copy of, through any zone: their
    /// `ReceivedSummary` goes (`LibraryStore.deleteReceivedSummary`).
    public var orphanedRecordings: [SharedRecordingRef] = []
    /// `SharedAudio/` files that no copy of any pair names any more: delete them.
    public var freedAudioFiles: [String] = []

    public var isEmpty: Bool { copyKeys.isEmpty }
}

/// The single writer of `Sharing.store` (`SharingSchemaV1`). Every method is one transaction with at most one save, on
/// the main actor, like `LibraryStore`. It holds caches and copies only: the coordinators decide what to fetch, write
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

    private func saveIfChanged() throws {
        if context.hasChanges { try context.save() }
    }

    // MARK: Install

    /// This install's random `writerSalt`, made and saved the first time it is asked for.
    public func writerSalt() throws -> String {
        if let row = try context.fetch(FetchDescriptor<SharingInstall>()).first { return row.writerSalt }
        let salt = UUID().uuidString + UUID().uuidString
        context.insert(SharingInstall(writerSalt: salt))
        try context.save()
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
        for copy in try ownedCopies(scope, zoneName: zoneName) { context.delete(copy) }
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

    /// A record is on the server as given (an owned fetch saw it, or this device wrote it): the row is made or
    /// updated, and a tombstone is cleared. The contested count is kept.
    public func recordOwnedCopy(_ scope: SharingScope, zoneName: String, recordName: String, contentHash: String,
                                writer: String, pv: Int) throws {
        if let row = try ownedCopy(scope, zoneName: zoneName, recordName: recordName) {
            if row.contentHash != contentHash { row.contentHash = contentHash }
            if row.writer != writer { row.writer = writer }
            if row.pv != pv { row.pv = pv }
            if row.deletedAt != nil { row.deletedAt = nil; row.deletedBy = nil }
        } else {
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
        } else {
            let row = OwnedCopy(key: scope.key(zoneName, recordName), accountHash: scope.accountHash,
                                environment: scope.environment, zoneName: zoneName, recordName: recordName,
                                contentHash: "", writer: "", pv: 0)
            row.deletedAt = clock.now
            context.insert(row)
        }
        try saveIfChanged()
    }

    /// A complete fetch from nil is server truth: every live row it did not list goes (tombstones stay).
    public func dropOwnedCopies(_ scope: SharingScope, zoneName: String, keeping listed: Set<String>) throws {
        for row in try ownedCopies(scope, zoneName: zoneName) where !row.isTombstone && !listed.contains(row.recordName) {
            context.delete(row)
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
        }
        row.contested += 1
        try context.save()
        return row.contested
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

    /// Removes the sender and every copy from their zone (the zone was deleted in the shared database, the share was
    /// revoked, or the user stopped receiving). Only for an explicit server signal.
    public func removeSender(_ scope: SharingScope, ownerKey: String, zoneName: String) throws -> SharedRemoval {
        if let row = try sender(scope, ownerKey: ownerKey, zoneName: zoneName) { context.delete(row) }
        return try remove(try copies(scope, ownerKey: ownerKey, zoneName: zoneName), scope: scope)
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

    /// Removes copies of `recordingIDs` from one owner's zone (their `xr.` was deleted on the server, or a complete
    /// fetch from nil no longer lists them). Only for an explicit server signal.
    public func removeCopies(_ scope: SharingScope, ownerKey: String, zoneName: String,
                             recordingIDs: Set<UUID>) throws -> SharedRemoval {
        let rows = try copies(scope, ownerKey: ownerKey, zoneName: zoneName).filter { recordingIDs.contains($0.recordingID) }
        return try remove(rows, scope: scope)
    }

    /// Deletes the rows in one save and works out what goes with them: the (owner, recording) pairs this pair has no
    /// copy of any more through any zone, and the audio files no copy of any pair still names.
    private func remove(_ rows: [SharedCopy], scope: SharingScope) throws -> SharedRemoval {
        var removal = SharedRemoval()
        let refs = Set(rows.map { SharedRecordingRef(ownerKey: $0.ownerKey, recordingID: $0.recordingID) })
        let files = Set(rows.compactMap(\.audioFileName))
        removal.copyKeys = rows.map(\.key).sorted()
        for row in rows { context.delete(row) }
        try saveIfChanged()
        let left = Set(try copies(scope).map { SharedRecordingRef(ownerKey: $0.ownerKey, recordingID: $0.recordingID) })
        removal.orphanedRecordings = refs.subtracting(left)
            .sorted { ($0.ownerKey, $0.recordingID.uuidString) < ($1.ownerKey, $1.recordingID.uuidString) }
        removal.freedAudioFiles = files.subtracting(try audioFileNamesInUse()).sorted()
        return removal
    }

    // MARK: Files

    /// Every `SharedAudio/` file a copy of any pair names, hidden pairs included.
    public func audioFileNamesInUse() throws -> Set<String> {
        var d = FetchDescriptor<SharedCopy>(predicate: #Predicate { $0.audioFileName != nil })
        d.propertiesToFetch = [\.audioFileName]
        return Set(try context.fetch(d).compactMap(\.audioFileName))
    }

    /// At launch, before any transfer starts: empties the scratch folders and deletes the `SharedAudio/` files that no
    /// copy of any pair names (a download that ended between its move and its save). A file a hidden pair's copy
    /// names is kept. Returns the shared audio files deleted.
    @discardableResult
    public func launchCleanUp(paths: AppPaths) -> [String] {
        paths.clearSharingScratch()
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
