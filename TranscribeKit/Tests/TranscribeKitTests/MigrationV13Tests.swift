import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Opens the committed V12 library (`Fixtures/V12Library`, written by `V12FixtureWriter`; 0.13.0 runs V12) under schema
/// V13, which adds two fields: `Recording.sectionsData` (the recording's sections) and `Folder.descriptionData` (a tag's
/// description; `tag-sections.md`). Nothing may be lost, a voice's fingerprints included, the sync state must come
/// through byte for byte so the upgrade sends nothing (both fields are `SyncSchema.addedFields` entries, nil after the
/// upgrade), and the one-time pre-V13 backup is taken exactly once. Older libraries reach V13 through `MigrationTests`
/// and `MigrationV3Tests` to `MigrationV12Tests`.
@Suite("Store migration to V13")
@MainActor
struct MigrationV13Tests {
    typealias ID = V9FixtureWriter.ID

    func copyV12Fixture() throws -> (root: URL, storeURL: URL, manifest: V12FixtureWriter.Manifest) {
        let fm = FileManager.default
        let source = try V12FixtureWriter.fixtureDirectory
        let root = fm.temporaryDirectory.appendingPathComponent("v13-migration-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        return (root, root.appendingPathComponent("Library.store"), try V12FixtureWriter.manifest())
    }

    /// The current schema's entity hashes.
    static func v13VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV13.self))
    }

    func store(_ context: ModelContext, root: URL) -> LibraryStore {
        LibraryStore(context: context, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                     clock: .frozen(Seeds.Dates.d), localChannel: CaptureChannel.mac)
    }

    // MARK: V12 → V13

    @Test func v12ToV13KeepsEveryRow() throws {
        let (root, storeURL, expected) = try copyV12Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let expectedRows = try V12FixtureWriter.expectedV10(expected)
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try V12FixtureWriter.v12VersionHashes()))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext
            #expect(try MigrationV11Tests.manifest(context) == expectedRows)
            let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
            var keys: [String: [String]] = [:]
            for p in profiles { if let k = p.contactKeys { keys[p.id.uuidString] = k } }
            #expect(keys == expected.contactKeys)
            // No recording has sections and no tag a description yet.
            #expect(try context.fetch(FetchDescriptor<Recording>()).allSatisfy { $0.sectionsData == nil })
            #expect(try context.fetch(FetchDescriptor<Folder>()).allSatisfy { $0.descriptionData == nil })
            let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
            #expect(!(account.catchUpsDone ?? []).contains(SyncCoordinator.CatchUp.tagsV13))
        }

        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v13VersionHashes()))
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        #expect(try MigrationV11Tests.manifest(reopened.mainContext) == expectedRows)
    }

    /// Both new fields are nil after the upgrade and added fields, so every record's projected hashes still equal the
    /// base hashes the V12 build agreed, and a full scan right after the upgrade queues only what was already pending.
    @Test func upgradeQueuesNothingToSync() async throws {
        let (root, storeURL, _) = try copyV12Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = container.mainContext
        let store = store(context, root: root)
        let projector = RecordProjector(context: context, localDeviceID: store.deviceRecordID)

        var compared = 0
        for row in try context.fetch(FetchDescriptor<SyncRecordState>()) {
            guard let id = row.recordID, let e = projector.entity(id) else { continue }
            let hashes = RecordProjector.hashes(e, unresolved: row.unresolvedLinks)
            #expect(hashes == row.baseHashes, "\(row.recordName)")
            #expect(hashes[SyncSchema.Group.sections] == nil && hashes[SyncSchema.Group.description] == nil, "\(row.recordName)")
            compared += 1
        }
        #expect(compared == 24)

        let detector = ChangeDetector(store: store, clock: .frozen(Seeds.Dates.d))
        let outcome = try await detector.fullScan()
        #expect(outcome.massDelete == nil)
        #expect(outcome.saves == [SyncRecordID(type: .sample, entityID: ID.liamMac)])
        #expect(outcome.deletes == [SyncRecordID(type: .sample, entityID: ID.deletedSample)])
    }

    /// The frozen V12 schema against V13: only `Recording` and `Folder` change, by one optional field each.
    @Test func v13AddsOnlyTheTwoOptionalFields() throws {
        let v12 = try V12FixtureWriter.v12VersionHashes(), v13 = try Self.v13VersionHashes()
        #expect(Set(v13.keys) == Set(v12.keys))
        for (entity, hash) in v12 where entity != "Recording" && entity != "Folder" { #expect(v13[entity] == hash, "\(entity)") }
        #expect(v13["Recording"] != v12["Recording"] && v13["Folder"] != v12["Folder"])

        let fields = { (schema: Schema, entity: String) in
            Dictionary(uniqueKeysWithValues: (schema.entitiesByName[entity]?.attributes ?? []).map { ($0.name, $0.isOptional) })
        }
        let s12 = Schema(versionedSchema: TranscribeSchemaV12.self), s13 = Schema(versionedSchema: TranscribeSchemaV13.self)
        let rec12 = fields(s12, "Recording"), rec13 = fields(s13, "Recording")
        #expect(rec13.filter { rec12[$0.key] == nil } == ["sectionsData": true])
        let fd12 = fields(s12, "Folder"), fd13 = fields(s13, "Folder")
        #expect(fd13.filter { fd12[$0.key] == nil } == ["descriptionData": true])
    }

    // MARK: Backup and marker

    @Test func backupOnceAndMarkerV13() throws {
        let (root, storeURL, _) = try copyV12Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let fixtureBytes = try Data(contentsOf: try V12FixtureWriter.fixtureDirectory.appendingPathComponent("Library.store"))
        var leftAlone: [(String, Data)] = (2...12).flatMap { v in
            [("Library.schema-v\(v)", Data("\(v).0.0\n".utf8)), ("Library.pre-v\(v)-backup.store", Data("old v\(v - 1) backup".utf8))]
        }
        leftAlone.append(("Library.pre-v12-backup.store-wal", Data("old v11 wal".utf8)))
        for (name, bytes) in leftAlone { try bytes.write(to: root.appendingPathComponent(name)) }

        let backup = ModelContainerFactory.backupURL(storeURL: storeURL)
        let marker = ModelContainerFactory.markerURL(storeURL: storeURL)
        #expect(backup.lastPathComponent == "Library.pre-v13-backup.store" && marker.lastPathComponent == "Library.schema-v13")
        #expect(ModelContainerFactory.currentVersion == 13)
        #expect(!fm.fileExists(atPath: backup.path) && !fm.fileExists(atPath: marker.path))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 3)
        }
        #expect(try Data(contentsOf: backup) == fixtureBytes)
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-wal").path))
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-shm").path))
        // The backup is the V12 store as it was, still openable by a V12 build (0.13.0).
        #expect(try MigrationTests.versionHashes(at: backup) == (try V12FixtureWriter.v12VersionHashes()))
        #expect(try String(contentsOf: marker, encoding: .utf8) == "13.0.0\n")
        let backupAfterFirst = try Data(contentsOf: backup)

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 3)
        }
        #expect(try Data(contentsOf: backup) == backupAfterFirst)
        for (name, bytes) in leftAlone { #expect(try Data(contentsOf: root.appendingPathComponent(name)) == bytes, "\(name)") }
    }

    @Test func freshInstallTakesNoBackup() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("v13-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        do { _ = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL) }
        #expect(try String(contentsOf: ModelContainerFactory.markerURL(storeURL: paths.storeURL), encoding: .utf8) == "13.0.0\n")
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL).path))
        #expect(try MigrationTests.versionHashes(at: paths.storeURL) == (try Self.v13VersionHashes()))
    }

    // MARK: The new fields

    /// Sections and a description written in an upgraded store read back exactly after a reopen.
    @Test func sectionsAndDescriptionsRoundTripInAnUpgradedStore() throws {
        let (root, storeURL, expected) = try copyV12Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let section = RecordingSection(start: 42, title: "Budget", byHand: true)
        let when = Date(timeIntervalSince1970: 1_766_000_000)
        var recordingID: UUID?
        var tagID: UUID?
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext
            let r = try #require(try context.fetch(FetchDescriptor<Recording>()).first)
            r.sections = RecordingSections(sections: [section])
            recordingID = r.id
            let tag = Folder(name: "💼 Work", createdAt: when)
            context.insert(tag)
            tag.storedDescription = TagDescription(text: "Client calls and planning.", byHand: false, updatedAt: when, basedOn: 3)
            tagID = tag.id
            try context.save()
        }
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = reopened.mainContext
        let r = try #require(try context.fetch(FetchDescriptor<Recording>()).first { $0.id == recordingID })
        #expect(r.sections.sections == [section])
        let tag = try #require(try context.fetch(FetchDescriptor<Folder>()).first { $0.id == tagID })
        #expect(tag.tagDescription == "Client calls and planning.")
        #expect(tag.storedDescription?.basedOn == 3 && tag.storedDescription?.byHand == false)
        #expect(tag.storedDescription?.updatedAt == when)
        _ = expected
    }
}
