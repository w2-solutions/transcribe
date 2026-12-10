import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Opens the committed V9 library (`Fixtures/V9Library`, written by `V9FixtureWriter`; the sharing release runs V9)
/// under schema V10, which adds model providers: a device's reported models, its copy of the shared choices and the
/// account that copy belongs to (`model-providers.md` §2.4). Nothing may be lost, the sharing models, summaries,
/// device rows and catch-up markers included, the sync state must come through byte for byte so the upgrade sends
/// nothing, the new fields start empty with `"devices.v10"` not done, and the one-time pre-V10 backup is taken exactly
/// once. Older libraries reach V10 through `MigrationTests` and `MigrationV3Tests` to `MigrationV9Tests`.
@Suite("Store migration to V10")
@MainActor
struct MigrationV10Tests {
    typealias Manifest = V9FixtureWriter.Manifest
    typealias ID = V9FixtureWriter.ID

    /// A temp folder holding a copy of the V9 fixture's store files, and its manifest.
    func copyV9Fixture() throws -> (root: URL, storeURL: URL, manifest: Manifest) {
        let fm = FileManager.default
        let source = try V9FixtureWriter.fixtureDirectory
        let root = fm.temporaryDirectory.appendingPathComponent("v10-migration-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let manifest = try V4FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        return (root, root.appendingPathComponent("Library.store"), manifest)
    }

    /// The current schema's entity hashes.
    static func v10VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV10.self))
    }

    /// The fixture's own Mac (install id "mac"), so its device row is this device's own.
    func store(_ context: ModelContext, root: URL) -> LibraryStore {
        LibraryStore(context: context, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                     clock: .frozen(Seeds.Dates.d), localChannel: CaptureChannel.mac)
    }

    // MARK: V9 → V10

    @Test func v9ToV10KeepsEveryRowAndSyncBaseHashes() throws {
        let (root, storeURL, expected) = try copyV9Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        // The copy really is a V9 store (not one a later schema already touched).
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try V9FixtureWriter.v9VersionHashes()))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext

            // Every manifest row round-trips through the current (V10) types: sharing, summaries, devices and
            // catch-ups too.
            let readBack = try Self.manifest(context)
            #expect(readBack == expected)
            #expect(expected.base.counts.syncRecords == 25 && expected.devices.count == 2 && expected.summaries.count == 2)
            #expect(expected.people.count == 1 && expected.rules.count == 2 && expected.received.count == 1)

            // Every V10 field starts empty on both device rows.
            let devices = try context.fetch(FetchDescriptor<LibraryDevice>())
            #expect(devices.count == 2)
            #expect(devices.allSatisfy { $0.modelsData == nil && $0.choicesData == nil && $0.choicesAccount == nil })

            // The account keeps the V8 and V9 catch-ups; the V10 device catch-up has not run yet.
            let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
            #expect(account.engineState == V9FixtureWriter.engineState && account.pausedReason == nil)
            #expect(account.accountHash == V9FixtureWriter.accountHash)
            #expect(account.catchUpsDone == V9FixtureWriter.catchUpsDone)
            #expect(account.catchUpsDone?.contains(SyncCoordinator.CatchUp.devicesV10) == false)
            #expect(SyncCoordinator.catchUps.last == SyncCoordinator.CatchUp.devicesV10)

            // The sharing models read through the current store API.
            let store = store(context, root: root)
            #expect(try store.people().map(\.id) == [ID.sam])
            #expect(try store.effectiveShares(recordingID: ID.recordingB) == [ID.sam: .audio])
            #expect(try store.effectiveShares(recordingID: ID.recordingA) == [ID.sam: .transcript])
            let received = try #require(try store.receivedSummary(ownerKey: V9FixtureWriter.ownerKey, recordingID: ID.sharedRecording))
            #expect(received.summaryData == V9FixtureWriter.receivedSummary)
            #expect(try store.stampCaptureChannels() == 0)
        }

        // The store on disk is now a V10 store, and reopening it changes nothing.
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v10VersionHashes()))
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        #expect(try Self.manifest(reopened.mainContext) == expected)
    }

    /// V10's synced device fields are `SyncSchema.addedFields`, nil after the upgrade, so every record's projected
    /// hashes still equal the base hashes the V9 build agreed with the server: both device rows, the sharing models
    /// and A's summary included. A full scan right after the upgrade queues only what was already pending.
    @Test func upgradeQueuesNothingToSync() async throws {
        let (root, storeURL, _) = try copyV9Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = container.mainContext
        let store = store(context, root: root)
        #expect(store.deviceRecordID == V9FixtureWriter.macDeviceID)
        let projector = RecordProjector(context: context, localDeviceID: store.deviceRecordID)

        let rows = try context.fetch(FetchDescriptor<SyncRecordState>())
        var compared: [SyncRecordType: Int] = [:]
        for row in rows {
            guard let id = row.recordID, let e = projector.entity(id) else { continue }
            #expect(RecordProjector.hashes(e, unresolved: row.unresolvedLinks) == row.baseHashes, "\(row.recordName)")
            compared[id.type, default: 0] += 1
        }
        #expect(compared.values.reduce(0, +) == 24)
        #expect(compared[.recording] == 2 && compared[.folder] == 2 && compared[.speaker] == 4 && compared[.groupLabel] == 1)
        #expect(compared[.dictationWord] == 2 && compared[.device] == 2)
        #expect(compared[.sharePerson] == 1 && compared[.shareRule] == 2 && compared[.receivedSummary] == 1)
        let aRow = try #require(rows.first { $0.entityID == ID.recordingA })
        #expect(aRow.baseHashes[SyncSchema.Group.summary] != nil)

        let detector = ChangeDetector(store: store, clock: .frozen(Seeds.Dates.d))
        let outcome = try await detector.fullScan()
        #expect(outcome.massDelete == nil)
        #expect(outcome.saves == [SyncRecordID(type: .sample, entityID: ID.liamMac)])
        #expect(outcome.deletes == [SyncRecordID(type: .sample, entityID: ID.deletedSample)])
        #expect(try context.fetchCount(FetchDescriptor<SyncRecordState>()) == 25)
    }

    /// The frozen V9 schema against V10: `LibraryDevice` gains three optional fields and is the only entity that
    /// changes; no entity is added.
    @Test func v10AddsTheDeviceModelFields() throws {
        let (root, storeURL, _) = try copyV9Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        do { _ = try ModelContainerFactory.make(inMemory: false, url: storeURL) }
        let hashes = try MigrationTests.versionHashes(at: storeURL)
        let v9 = try V9FixtureWriter.v9VersionHashes()
        #expect(hashes == (try Self.v10VersionHashes()))
        #expect(Set(hashes.keys) == Set(v9.keys))
        for (entity, hash) in v9 where entity != "LibraryDevice" { #expect(hashes[entity] == hash, "\(entity)") }
        #expect(hashes["LibraryDevice"] != v9["LibraryDevice"])

        let fields = { (schema: Schema, entity: String) in
            Dictionary(uniqueKeysWithValues: (schema.entitiesByName[entity]?.attributes ?? []).map { ($0.name, $0.isOptional) })
        }
        let before = fields(Schema(versionedSchema: TranscribeSchemaV9.self), "LibraryDevice")
        let after = fields(Schema(versionedSchema: TranscribeSchemaV10.self), "LibraryDevice")
        #expect(after.filter { before[$0.key] == nil } == ["modelsData": true, "choicesData": true, "choicesAccount": true])
        #expect(after.filter { before[$0.key] != nil } == before)
        let device = try #require(Schema(versionedSchema: TranscribeSchemaV10.self).entitiesByName["LibraryDevice"])
        #expect(device.attributes.first { $0.name == "id" }?.isUnique == true)
        #expect(device.relationships.isEmpty)
    }

    // MARK: Backup and marker

    @Test func backupOnceAndMarkerV10() throws {
        let (root, storeURL, _) = try copyV9Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let fixtureBytes = try Data(contentsOf: try V9FixtureWriter.fixtureDirectory.appendingPathComponent("Library.store"))
        // A device that ran V2 to V9 has their markers and backups next to the store: all must stay untouched.
        let leftAlone: [(String, Data)] = [
            ("Library.schema-v2", Data("2.0.0\n".utf8)), ("Library.pre-v2-backup.store", Data("old v1 backup".utf8)),
            ("Library.schema-v3", Data("3.0.0\n".utf8)), ("Library.pre-v3-backup.store", Data("old v2 backup".utf8)),
            ("Library.schema-v4", Data("4.0.0\n".utf8)), ("Library.pre-v4-backup.store", Data("old v3 backup".utf8)),
            ("Library.schema-v5", Data("5.0.0\n".utf8)), ("Library.pre-v5-backup.store", Data("old v4 backup".utf8)),
            ("Library.schema-v6", Data("6.0.0\n".utf8)), ("Library.pre-v6-backup.store", Data("old v5 backup".utf8)),
            ("Library.schema-v7", Data("7.0.0\n".utf8)), ("Library.pre-v7-backup.store", Data("old v6 backup".utf8)),
            ("Library.schema-v8", Data("8.0.0\n".utf8)), ("Library.pre-v8-backup.store", Data("old v7 backup".utf8)),
            ("Library.schema-v9", Data("9.0.0\n".utf8)), ("Library.pre-v9-backup.store", Data("old v8 backup".utf8)),
            ("Library.pre-v9-backup.store-wal", Data("old v8 wal".utf8)),
        ]
        // The V9 marker says the store was opened by V9; it is not this build's marker, so the backup is still taken.
        for (name, bytes) in leftAlone { try bytes.write(to: root.appendingPathComponent(name)) }

        let backup = ModelContainerFactory.backupURL(storeURL: storeURL)
        let marker = ModelContainerFactory.markerURL(storeURL: storeURL)
        #expect(backup.lastPathComponent == "Library.pre-v10-backup.store" && marker.lastPathComponent == "Library.schema-v10")
        #expect(ModelContainerFactory.currentVersion == 10)
        #expect(!fm.fileExists(atPath: backup.path) && !fm.fileExists(atPath: marker.path))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 3)
        }
        #expect(try Data(contentsOf: backup) == fixtureBytes)
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-wal").path))
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-shm").path))
        // The backup is the V9 store as it was, still openable by a V9 build (the sharing release).
        #expect(try MigrationTests.versionHashes(at: backup) == (try V9FixtureWriter.v9VersionHashes()))
        #expect(try String(contentsOf: marker, encoding: .utf8) == "10.0.0\n")
        let backupAfterFirst = try Data(contentsOf: backup)

        // Opening again (now a V10 store) takes no new backup.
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
        let root = fm.temporaryDirectory.appendingPathComponent("v10-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        do { _ = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL) }
        #expect(try String(contentsOf: ModelContainerFactory.markerURL(storeURL: paths.storeURL), encoding: .utf8) == "10.0.0\n")
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL).path))
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL, suffix: "-wal").path))
        #expect(try MigrationTests.versionHashes(at: paths.storeURL) == (try Self.v10VersionHashes()))
    }

    // MARK: The new fields

    /// Values written to every V10 field of both device rows of an upgraded store read back byte for byte after a
    /// reopen, and every V9 row beside them is untouched.
    @Test func deviceFieldsRoundTripInAnUpgradedStore() throws {
        let (root, storeURL, expected) = try copyV9Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let models = Data(#"{"auto":true,"away":false,"rows":[{"f":1,"k":"apple","s":"r"}],"v":1}"#.utf8)
        let choices = Data(#"{"marks":{},"v":1}"#.utf8)
        let phoneModels = Data(#"{"auto":false,"away":true,"rows":[],"v":1}"#.utf8)
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext
            let devices = try context.fetch(FetchDescriptor<LibraryDevice>())
            let mac = try #require(devices.first { $0.id == V9FixtureWriter.macDeviceID })
            mac.modelsData = models
            mac.choicesData = choices
            mac.choicesAccount = V9FixtureWriter.accountHash
            let phone = try #require(devices.first { $0.id == V9FixtureWriter.phoneDeviceID })
            phone.modelsData = phoneModels
            try context.save()
        }

        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = reopened.mainContext
        let devices = try context.fetch(FetchDescriptor<LibraryDevice>())
        let mac = try #require(devices.first { $0.id == V9FixtureWriter.macDeviceID })
        #expect(mac.modelsData == models && mac.choicesData == choices && mac.choicesAccount == V9FixtureWriter.accountHash)
        let phone = try #require(devices.first { $0.id == V9FixtureWriter.phoneDeviceID })
        #expect(phone.modelsData == phoneModels && phone.choicesData == nil && phone.choicesAccount == nil)
        #expect(try Self.manifest(context) == expected)
    }

    // MARK: Manifest read with the current types

    /// The same rows `V9FixtureWriter.readManifest` reads with the V9 types, read through the current aliases.
    static func manifest(_ context: ModelContext) throws -> Manifest {
        var v8 = try MigrationV9Tests.manifest(context)
        v8.base.schemaVersion = "\(TranscribeSchemaV9.versionIdentifier)"
        let people = try context.fetch(FetchDescriptor<SharePerson>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let rules = try context.fetch(FetchDescriptor<ShareRule>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let received = try context.fetch(FetchDescriptor<ReceivedSummary>()).sorted { $0.id.uuidString < $1.id.uuidString }
        return Manifest(
            v8: v8,
            people: people.map { .init(id: $0.id, label: $0.label, senderName: $0.senderName, createdAt: $0.createdAt) },
            rules: rules.map { .init(id: $0.id, personID: $0.personID, targetKindRaw: $0.targetKindRaw, targetID: $0.targetID,
                                     tagNameKey: $0.tagNameKey, levelRaw: $0.levelRaw, createdAt: $0.createdAt) },
            received: received.map { .init(id: $0.id, ownerKey: $0.ownerKey, recordingID: $0.recordingID,
                                           summaryData: $0.summaryData.base64EncodedString(), madeAt: $0.madeAt) })
    }
}
