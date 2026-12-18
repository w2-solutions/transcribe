import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Opens the committed V11 library (`Fixtures/V11Library`, written by `V11FixtureWriter`; 0.11.0 and 0.12.0 run V11)
/// under schema V12, which adds one field, `VoiceProfile.contactKeys` (the synced fingerprints of a voice's contact;
/// `contact-sync.md`). Nothing may be lost, a voice's local contact link included, the sync state must come through byte
/// for byte so the upgrade sends nothing (the new field is a `SyncSchema.addedFields` entry, nil after the upgrade), and
/// the one-time pre-V12 backup is taken exactly once. Older libraries reach V12 through `MigrationTests` and
/// `MigrationV3Tests` to `MigrationV11Tests`.
@Suite("Store migration to V12")
@MainActor
struct MigrationV12Tests {
    typealias Manifest = V11FixtureWriter.Manifest
    typealias ID = V9FixtureWriter.ID

    /// A temp folder holding a copy of the V11 fixture's store files, and its manifest.
    func copyV11Fixture() throws -> (root: URL, storeURL: URL, manifest: Manifest) {
        let fm = FileManager.default
        let source = try V11FixtureWriter.fixtureDirectory
        let root = fm.temporaryDirectory.appendingPathComponent("v12-migration-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        return (root, root.appendingPathComponent("Library.store"), try V11FixtureWriter.manifest())
    }

    /// The current schema's entity hashes.
    static func v12VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV12.self))
    }

    /// The fixture's own Mac (install id "mac"), so its device row is this device's own.
    func store(_ context: ModelContext, root: URL) -> LibraryStore {
        LibraryStore(context: context, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                     clock: .frozen(Seeds.Dates.d), localChannel: CaptureChannel.mac)
    }

    // MARK: V11 → V12

    @Test func v11ToV12KeepsEveryRowAndTheLocalLink() throws {
        let (root, storeURL, expected) = try copyV11Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        // The copy really is a V11 store (not one a later schema already touched).
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try MigrationV11Tests.v11VersionHashes()))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext
            #expect(try MigrationV11Tests.manifest(context) == expected.v10)

            // The link made on this device before the update stays; no voice has fingerprints yet.
            let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
            #expect(profiles.count == 2 && profiles.allSatisfy { $0.contactKeys == nil })
            var contacts: [String: String] = [:]
            for p in profiles { if let c = p.contactIdentifier { contacts[p.id.uuidString] = c } }
            #expect(contacts == expected.contactIdentifiers)

            let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
            #expect(account.engineState == V9FixtureWriter.engineState && account.accountHash == V9FixtureWriter.accountHash)
            #expect(account.catchUpsDone == V10FixtureWriter.catchUpsDone, "profiles.v12 is not done yet")
            #expect(!(account.catchUpsDone ?? []).contains(SyncCoordinator.CatchUp.profilesV12))

            let store = store(context, root: root)
            #expect(try store.profileID(linkedTo: V11FixtureWriter.karanContact) == ID.karan)
        }

        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v12VersionHashes()))
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        #expect(try MigrationV11Tests.manifest(reopened.mainContext) == expected.v10)
    }

    /// The fingerprints are nil after the upgrade and an added field, so every record's projected hashes still equal the
    /// base hashes the V11 build agreed with the server, and a full scan right after the upgrade queues only what was
    /// already pending. Karan's local link alone sends nothing: only `ContactBook.reconcile` writes his keys, once.
    @Test func upgradeQueuesNothingToSync() async throws {
        let (root, storeURL, _) = try copyV11Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = container.mainContext
        let store = store(context, root: root)
        let projector = RecordProjector(context: context, localDeviceID: store.deviceRecordID)

        let rows = try context.fetch(FetchDescriptor<SyncRecordState>())
        var compared = 0
        for row in rows {
            guard let id = row.recordID, let e = projector.entity(id) else { continue }
            let hashes = RecordProjector.hashes(e, unresolved: row.unresolvedLinks)
            #expect(hashes == row.baseHashes, "\(row.recordName)")
            #expect(hashes[SyncSchema.Group.contact] == nil, "\(row.recordName)")
            compared += 1
        }
        #expect(compared == 24)

        let detector = ChangeDetector(store: store, clock: .frozen(Seeds.Dates.d))
        let outcome = try await detector.fullScan()
        #expect(outcome.massDelete == nil)
        #expect(outcome.saves == [SyncRecordID(type: .sample, entityID: ID.liamMac)])
        #expect(outcome.deletes == [SyncRecordID(type: .sample, entityID: ID.deletedSample)])
        #expect(try context.fetchCount(FetchDescriptor<SyncRecordState>()) == 25)
    }

    /// The frozen V11 schema against V12: only `VoiceProfile` changes, by one optional field.
    @Test func v12AddsOnlyTheOptionalFingerprints() throws {
        let v11 = try MigrationV11Tests.v11VersionHashes(), v12 = try Self.v12VersionHashes()
        #expect(Set(v12.keys) == Set(v11.keys))
        for (entity, hash) in v11 where entity != "VoiceProfile" { #expect(v12[entity] == hash, "\(entity)") }
        #expect(v12["VoiceProfile"] != v11["VoiceProfile"])

        let fields = { (schema: Schema) in
            Dictionary(uniqueKeysWithValues: (schema.entitiesByName["VoiceProfile"]?.attributes ?? []).map { ($0.name, $0.isOptional) })
        }
        let before = fields(Schema(versionedSchema: TranscribeSchemaV11.self))
        let after = fields(Schema(versionedSchema: TranscribeSchemaV12.self))
        #expect(after.filter { before[$0.key] == nil } == ["contactKeys": true])
        #expect(after.filter { before[$0.key] != nil } == before)
    }

    // MARK: Backup and marker

    @Test func backupOnceAndMarkerV12() throws {
        let (root, storeURL, _) = try copyV11Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let fixtureBytes = try Data(contentsOf: try V11FixtureWriter.fixtureDirectory.appendingPathComponent("Library.store"))
        // A device that ran V2 to V11 has their markers and backups next to the store: all must stay untouched.
        var leftAlone: [(String, Data)] = (2...11).flatMap { v in
            [("Library.schema-v\(v)", Data("\(v).0.0\n".utf8)), ("Library.pre-v\(v)-backup.store", Data("old v\(v - 1) backup".utf8))]
        }
        leftAlone.append(("Library.pre-v11-backup.store-wal", Data("old v10 wal".utf8)))
        for (name, bytes) in leftAlone { try bytes.write(to: root.appendingPathComponent(name)) }

        let backup = ModelContainerFactory.backupURL(storeURL: storeURL)
        let marker = ModelContainerFactory.markerURL(storeURL: storeURL)
        #expect(backup.lastPathComponent == "Library.pre-v12-backup.store" && marker.lastPathComponent == "Library.schema-v12")
        #expect(ModelContainerFactory.currentVersion == 12)
        #expect(!fm.fileExists(atPath: backup.path) && !fm.fileExists(atPath: marker.path))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 3)
        }
        #expect(try Data(contentsOf: backup) == fixtureBytes)
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-wal").path))
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-shm").path))
        // The backup is the V11 store as it was, still openable by a V11 build (0.12.0).
        #expect(try MigrationTests.versionHashes(at: backup) == (try MigrationV11Tests.v11VersionHashes()))
        #expect(try String(contentsOf: marker, encoding: .utf8) == "12.0.0\n")
        let backupAfterFirst = try Data(contentsOf: backup)

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 3)
        }
        #expect(try Data(contentsOf: backup) == backupAfterFirst)
        #expect(fm.fileExists(atPath: marker.path))
        for (name, bytes) in leftAlone { #expect(try Data(contentsOf: root.appendingPathComponent(name)) == bytes, "\(name)") }
    }

    @Test func freshInstallTakesNoBackup() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("v12-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        do { _ = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL) }
        #expect(try String(contentsOf: ModelContainerFactory.markerURL(storeURL: paths.storeURL), encoding: .utf8) == "12.0.0\n")
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL).path))
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL, suffix: "-wal").path))
        #expect(try MigrationTests.versionHashes(at: paths.storeURL) == (try Self.v12VersionHashes()))
    }

    // MARK: The new field

    /// Fingerprints written to both voices of an upgraded store (a list, and `[]` for unlinked) read back exactly after
    /// a reopen, and every V11 row beside them is untouched.
    @Test func fingerprintsRoundTripInAnUpgradedStore() throws {
        let (root, storeURL, expected) = try copyV11Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = ContactKeys.make(FakeContacts.canvasPeople[0])
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext
            let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
            try #require(profiles.first { $0.id == ID.karan }).contactKeys = keys
            try #require(profiles.first { $0.id == ID.liam }).contactKeys = []
            try context.save()
        }
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = reopened.mainContext
        let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
        #expect(profiles.first { $0.id == ID.karan }?.contactKeys == keys)
        #expect(profiles.first { $0.id == ID.liam }?.contactKeys == [])
        #expect(profiles.first { $0.id == ID.karan }?.contactIdentifier == V11FixtureWriter.karanContact)
        #expect(try MigrationV11Tests.manifest(context) == expected.v10)
    }
}
