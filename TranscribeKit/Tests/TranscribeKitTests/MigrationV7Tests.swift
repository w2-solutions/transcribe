import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Opens the committed V6 library (`Fixtures/V6Library`, written by `V6FixtureWriter`; 0.4.0 and 0.4.1 run V6 on the
/// iPhone and the Mac) under schema V7. Nothing may be lost, tags, capture sources and group labels included, the sync
/// state must come through byte for byte so the upgrade sends nothing, the word list starts empty with the one-off fetch
/// of word records still to run, and the one-time pre-V7 backup is taken exactly once. Older libraries reach V7 through
/// `MigrationTests` and `MigrationV3Tests` to `MigrationV6Tests`.
@Suite("Store migration to V7")
@MainActor
struct MigrationV7Tests {
    typealias Manifest = V6FixtureWriter.Manifest
    typealias ID = V6FixtureWriter.ID

    /// A temp folder holding a copy of the V6 fixture's store files, and its manifest.
    func copyV6Fixture() throws -> (root: URL, storeURL: URL, manifest: Manifest) {
        let fm = FileManager.default
        let source = try V6FixtureWriter.fixtureDirectory
        let root = fm.temporaryDirectory.appendingPathComponent("v7-migration-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let manifest = try V4FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        return (root, root.appendingPathComponent("Library.store"), manifest)
    }

    /// The current schema's entity hashes.
    static func v7VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV7.self))
    }

    func store(_ context: ModelContext, root: URL, channel: String = CaptureChannel.mac) -> LibraryStore {
        LibraryStore(context: context, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                     clock: .frozen(Seeds.Dates.d), localChannel: channel)
    }

    // MARK: V6 → V7

    @Test func v6ToV7KeepsEveryRowAndSyncBaseHashes() throws {
        let (root, storeURL, expected) = try copyV6Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        // The copy really is a V6 store (not one a later schema already touched).
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try V6FixtureWriter.v6VersionHashes()))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext

            // Every manifest row round-trips through the current (V7) types: tags, sources, labels and sync rows included.
            let readBack = try Self.manifest(context)
            #expect(readBack == expected)
            #expect(expected.base.counts.syncRecords == 17 && expected.captureSources.count == 2 && expected.tagIDs.count == 2)

            // The typed accessors read the kept bookkeeping and sources as before.
            let rows = try context.fetch(FetchDescriptor<SyncRecordState>())
            let mustMerge = try #require(rows.first { $0.entityID == ID.liamMac })
            #expect(mustMerge.mustMergeWithServer && mustMerge.pending == .save && !mustMerge.baseHashes.isEmpty)
            let unresolved = try #require(rows.first { $0.entityID == ID.speakerB2 })
            #expect(unresolved.unresolvedLinks == ["profileID": ID.unresolvedProfile.uuidString])
            #expect(rows.first { $0.entityID == ID.deletedSample }?.pending == .delete)
            let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
            #expect(account.engineState == V6FixtureWriter.engineState && account.pausedReason == nil)
            // Its tokens came from a build without dictation words, so the one-off word fetch is still to run.
            #expect(account.dictationWordsReplayed == nil)
            let speakers = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<RecordingSpeaker>()).map { ($0.id, $0) })
            #expect(speakers[ID.speakerB1]?.source == .mic && speakers[ID.speakerB2]?.source == .system)
            #expect(speakers[ID.speakerA1]?.captureSource == nil)

            // The tags a V6 build wrote read as before: A in both with Work its primary, B with none, the queued
            // recording still derived from its (absent) folder.
            let recordings = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Recording>()).map { ($0.id, $0) })
            let a = try #require(recordings[ID.recordingA]), b = try #require(recordings[ID.recordingB])
            #expect(a.tagIDs == V6FixtureWriter.tagIDs[ID.recordingA] && a.tagIDSet == [ID.work, ID.clients])
            #expect(Set(a.tags.map(\.name)) == ["Work", "Clients"] && a.folder?.id == ID.work)
            #expect(b.tagIDs == [] && b.tags.isEmpty && b.folder == nil)
            #expect(recordings[ID.queued]?.tagIDs == nil)

            // The word list starts empty.
            #expect(try context.fetchCount(FetchDescriptor<DictationWord>()) == 0)
            #expect(try store(context, root: root).stampCaptureChannels() == 0)
        }

        // The store on disk is now a V7 store, and reopening it changes nothing.
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v7VersionHashes()))
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        #expect(try Self.manifest(reopened.mainContext) == expected)
    }

    /// V7 adds a new model and one field on the account row (which never syncs), so every record's projected hashes
    /// still equal the base hashes the V6 build agreed with the server: the tag-written recordings (their `tags` group
    /// included), speakers with a capture source and labels. A full scan right after the upgrade queues only what was
    /// already pending.
    @Test func upgradeQueuesNothingToSync() async throws {
        let (root, storeURL, _) = try copyV6Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = container.mainContext
        let projector = RecordProjector(context: context)

        let rows = try context.fetch(FetchDescriptor<SyncRecordState>())
        var compared: [SyncRecordType: Int] = [:]
        for row in rows {
            guard let id = row.recordID, let e = projector.entity(id) else { continue }
            #expect(RecordProjector.hashes(e, unresolved: row.unresolvedLinks) == row.baseHashes, "\(row.recordName)")
            compared[id.type, default: 0] += 1
        }
        #expect(compared.values.reduce(0, +) == 16)
        #expect(compared[.recording] == 2 && compared[.folder] == 2 && compared[.speaker] == 4 && compared[.groupLabel] == 1)
        #expect(rows.filter { $0.baseHashes[SyncSchema.Group.tags] != nil }.map(\.entityID).sorted { $0.uuidString < $1.uuidString }
                == [ID.recordingA, ID.recordingB])

        let detector = ChangeDetector(store: store(context, root: root), clock: .frozen(Seeds.Dates.d))
        let outcome = try await detector.fullScan()
        #expect(outcome.massDelete == nil)
        #expect(outcome.saves == [SyncRecordID(type: .sample, entityID: ID.liamMac)])
        #expect(outcome.deletes == [SyncRecordID(type: .sample, entityID: ID.deletedSample)])
        #expect(try context.fetchCount(FetchDescriptor<SyncRecordState>()) == 17)
    }

    @Test func v7AddsTheWordEntityAndTheReplayMarker() throws {
        let (root, storeURL, _) = try copyV6Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        do { _ = try ModelContainerFactory.make(inMemory: false, url: storeURL) }
        let hashes = try MigrationTests.versionHashes(at: storeURL)
        let v6 = try V6FixtureWriter.v6VersionHashes()
        #expect(hashes == (try Self.v7VersionHashes()))
        #expect(Set(hashes.keys) == Set(v6.keys).union(["DictationWord"]))
        // Every V6 entity is exactly as it was, except the account row, which gains one optional field.
        for (entity, hash) in v6 where entity != "SyncAccountState" { #expect(hashes[entity] == hash, "\(entity)") }
        #expect(hashes["SyncAccountState"] != v6["SyncAccountState"])
        let fields = { (schema: Schema) in
            Dictionary(uniqueKeysWithValues: (schema.entitiesByName["SyncAccountState"]?.attributes ?? []).map { ($0.name, $0.isOptional) })
        }
        let before = fields(Schema(versionedSchema: TranscribeSchemaV6.self))
        let after = fields(Schema(versionedSchema: TranscribeSchemaV7.self))
        #expect(after.filter { before[$0.key] == nil } == ["dictationWordsReplayed": true])
        #expect(after.filter { before[$0.key] != nil } == before)
    }

    // MARK: Backup and marker

    @Test func backupOnceAndMarkerV7() throws {
        let (root, storeURL, _) = try copyV6Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let fixtureBytes = try Data(contentsOf: try V6FixtureWriter.fixtureDirectory.appendingPathComponent("Library.store"))
        // A device that ran V2 to V6 has their markers and backups next to the store: all must stay untouched.
        let leftAlone: [(String, Data)] = [
            ("Library.schema-v2", Data("2.0.0\n".utf8)), ("Library.pre-v2-backup.store", Data("old v1 backup".utf8)),
            ("Library.schema-v3", Data("3.0.0\n".utf8)), ("Library.pre-v3-backup.store", Data("old v2 backup".utf8)),
            ("Library.schema-v4", Data("4.0.0\n".utf8)), ("Library.pre-v4-backup.store", Data("old v3 backup".utf8)),
            ("Library.schema-v5", Data("5.0.0\n".utf8)), ("Library.pre-v5-backup.store", Data("old v4 backup".utf8)),
            ("Library.schema-v6", Data("6.0.0\n".utf8)), ("Library.pre-v6-backup.store", Data("old v5 backup".utf8)),
            ("Library.pre-v6-backup.store-wal", Data("old v5 wal".utf8)),
        ]
        for (name, bytes) in leftAlone { try bytes.write(to: root.appendingPathComponent(name)) }

        let backup = ModelContainerFactory.backupURL(storeURL: storeURL)
        let marker = ModelContainerFactory.markerURL(storeURL: storeURL)
        #expect(backup.lastPathComponent == "Library.pre-v7-backup.store" && marker.lastPathComponent == "Library.schema-v7")
        #expect(ModelContainerFactory.currentVersion == 7)
        #expect(!fm.fileExists(atPath: backup.path) && !fm.fileExists(atPath: marker.path))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 3)
        }
        #expect(try Data(contentsOf: backup) == fixtureBytes)
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-wal").path))
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-shm").path))
        // The backup is the V6 store as it was, still openable by a V6 build (0.4.0 or 0.4.1).
        #expect(try MigrationTests.versionHashes(at: backup) == (try V6FixtureWriter.v6VersionHashes()))
        #expect(try String(contentsOf: marker, encoding: .utf8) == "7.0.0\n")
        let backupAfterFirst = try Data(contentsOf: backup)

        // Opening again (now a V7 store) takes no new backup.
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
        let root = fm.temporaryDirectory.appendingPathComponent("v7-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        do { _ = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL) }
        #expect(try String(contentsOf: ModelContainerFactory.markerURL(storeURL: paths.storeURL), encoding: .utf8) == "7.0.0\n")
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL).path))
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL, suffix: "-wal").path))
        #expect(try MigrationTests.versionHashes(at: paths.storeURL) == (try Self.v7VersionHashes()))
    }

    // MARK: The new model

    /// A word saved into an upgraded store reads back field for field, its aliases in learned order.
    @Test func dictationWordRoundTripsInAnUpgradedStore() throws {
        let (root, storeURL, _) = try copyV6Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(uuidString: "D7000000-0000-4000-8000-000000000001")!
        let learned = [V4FixtureWriter.date(day: 29, hour: 10, minute: 0), V4FixtureWriter.date(day: 29, hour: 10, minute: 5)]
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext
            let word = DictationWord(id: id, key: "niamh", text: "Niamh", now: V4FixtureWriter.date(day: 29, hour: 9, minute: 0))
            context.insert(word)
            word.aliases = ["Neve", "Neeve"]
            word.aliasLearnedAt = learned
            word.editedAt = V4FixtureWriter.date(day: 29, hour: 9, minute: 30)
            try context.save()
        }
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let words = try reopened.mainContext.fetch(FetchDescriptor<DictationWord>())
        #expect(words.count == 1)
        let word = try #require(words.first)
        #expect(word.id == id && word.key == "niamh" && word.text == "Niamh")
        #expect(word.aliases == ["Neve", "Neeve"] && word.aliasLearnedAt == learned)
        #expect(word.createdAt == V4FixtureWriter.date(day: 29, hour: 9, minute: 0))
        #expect(word.editedAt == V4FixtureWriter.date(day: 29, hour: 9, minute: 30))
    }

    // MARK: Manifest read with the current types

    /// The same rows `V6FixtureWriter.readManifest` reads with the V6 types, read through the current aliases.
    static func manifest(_ context: ModelContext) throws -> Manifest {
        var base = try MigrationV5Tests.manifest(context)
        base.schemaVersion = "\(TranscribeSchemaV6.versionIdentifier)"
        var sources: [String: String] = [:]
        for s in try context.fetch(FetchDescriptor<RecordingSpeaker>()) {
            if let source = s.captureSource { sources[s.id.uuidString] = source }
        }
        var tags: [String: [String]] = [:]
        for r in try context.fetch(FetchDescriptor<Recording>()) {
            if let ids = r.tagIDs { tags[r.id.uuidString] = ids.map(\.uuidString) }
        }
        return Manifest(base: base, captureSources: sources, tagIDs: tags)
    }
}
