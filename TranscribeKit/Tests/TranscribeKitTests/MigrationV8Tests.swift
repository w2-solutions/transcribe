import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Opens the committed V7 library (`Fixtures/V7Library`, written by `V7FixtureWriter`; 0.4.2 and 0.4.3 run V7 on the
/// iPhone and the Mac) under schema V8, which adds summaries and devices. Nothing may be lost, the dictation words and
/// their replay marker included, the sync state must come through byte for byte so the upgrade sends nothing, every
/// new field starts empty with no device row and no catch-up done, and the one-time pre-V8 backup is taken exactly
/// once. Older libraries reach V8 through `MigrationTests` and `MigrationV3Tests` to `MigrationV7Tests`.
@Suite("Store migration to V8")
@MainActor
struct MigrationV8Tests {
    typealias Manifest = V7FixtureWriter.Manifest
    typealias ID = V7FixtureWriter.ID

    /// A temp folder holding a copy of the V7 fixture's store files, and its manifest.
    func copyV7Fixture() throws -> (root: URL, storeURL: URL, manifest: Manifest) {
        let fm = FileManager.default
        let source = try V7FixtureWriter.fixtureDirectory
        let root = fm.temporaryDirectory.appendingPathComponent("v8-migration-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let manifest = try V4FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        return (root, root.appendingPathComponent("Library.store"), manifest)
    }

    /// The current schema's entity hashes.
    static func v8VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV8.self))
    }

    func store(_ context: ModelContext, root: URL, channel: String = CaptureChannel.mac) -> LibraryStore {
        LibraryStore(context: context, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                     clock: .frozen(Seeds.Dates.d), localChannel: channel)
    }

    // MARK: V7 → V8

    @Test func v7ToV8KeepsEveryRowAndSyncBaseHashes() throws {
        let (root, storeURL, expected) = try copyV7Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        // The copy really is a V7 store (not one a later schema already touched).
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try V7FixtureWriter.v7VersionHashes()))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext

            // Every manifest row round-trips through the current (V8) types: tags, sources, labels, words and sync rows.
            let readBack = try Self.manifest(context)
            #expect(readBack == expected)
            #expect(expected.base.counts.syncRecords == 19 && expected.words.count == 2 && expected.tagIDs.count == 2)

            // The typed accessors read the kept bookkeeping as before.
            let rows = try context.fetch(FetchDescriptor<SyncRecordState>())
            let mustMerge = try #require(rows.first { $0.entityID == ID.liamMac })
            #expect(mustMerge.mustMergeWithServer && mustMerge.pending == .save && !mustMerge.baseHashes.isEmpty)
            let unresolved = try #require(rows.first { $0.entityID == ID.speakerB2 })
            #expect(unresolved.unresolvedLinks == ["profileID": ID.unresolvedProfile.uuidString])
            #expect(rows.first { $0.entityID == ID.deletedSample }?.pending == .delete)
            #expect(rows.filter { $0.type == .dictationWord }.count == 2)

            // The account keeps its word replay; no V8 catch-up has run yet.
            let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
            #expect(account.engineState == V7FixtureWriter.engineState && account.pausedReason == nil)
            #expect(account.dictationWordsReplayed == true && account.catchUpsDone == nil)

            // The words read through the current accessors, aliases in learned order.
            let words = try context.fetch(FetchDescriptor<DictationWord>())
            let niamh = try #require(words.first { $0.key == "niamh" })
            #expect(niamh.learnedAliases.map(\.text) == ["Neve", "Neeve"])

            // Every V8 field starts empty: no summary, no automatic title, nothing declined, and no device row.
            let recordings = try context.fetch(FetchDescriptor<Recording>())
            #expect(recordings.count == 3)
            #expect(recordings.allSatisfy { $0.summaryData == nil && $0.autoTitle == nil && $0.summaryDeclinedHere == nil })
            #expect(try context.fetchCount(FetchDescriptor<LibraryDevice>()) == 0)
            // The titles read as before (no recording in the fixture has one: the date shows).
            #expect(recordings.allSatisfy { $0.title == nil && $0.displayTitle == DisplayFormat.cardDate($0.createdAt) })
            #expect(try store(context, root: root).stampCaptureChannels() == 0)
        }

        // The store on disk is now a V8 store, and reopening it changes nothing.
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v8VersionHashes()))
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        #expect(try Self.manifest(reopened.mainContext) == expected)
    }

    /// V8 adds only optional fields (nil after the upgrade) and a new model, so every record's projected hashes still
    /// equal the base hashes the V7 build agreed with the server: tags, sources, labels and words included. A full scan
    /// right after the upgrade queues only what was already pending.
    @Test func upgradeQueuesNothingToSync() async throws {
        let (root, storeURL, _) = try copyV7Fixture()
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
        #expect(compared.values.reduce(0, +) == 18)
        #expect(compared[.recording] == 2 && compared[.folder] == 2 && compared[.speaker] == 4 && compared[.groupLabel] == 1)
        #expect(compared[.dictationWord] == 2)

        let detector = ChangeDetector(store: store(context, root: root), clock: .frozen(Seeds.Dates.d))
        let outcome = try await detector.fullScan()
        #expect(outcome.massDelete == nil)
        #expect(outcome.saves == [SyncRecordID(type: .sample, entityID: ID.liamMac)])
        #expect(outcome.deletes == [SyncRecordID(type: .sample, entityID: ID.deletedSample)])
        #expect(try context.fetchCount(FetchDescriptor<SyncRecordState>()) == 19)
    }

    /// The frozen V7 schema against V8: the device list is the only new entity; `Recording` gains three optional
    /// fields and the account row one; every other entity is exactly as it was.
    @Test func v8AddsSummaryFieldsDevicesAndCatchUps() throws {
        let (root, storeURL, _) = try copyV7Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        do { _ = try ModelContainerFactory.make(inMemory: false, url: storeURL) }
        let hashes = try MigrationTests.versionHashes(at: storeURL)
        let v7 = try V7FixtureWriter.v7VersionHashes()
        #expect(hashes == (try Self.v8VersionHashes()))
        #expect(Set(hashes.keys) == Set(v7.keys).union(["LibraryDevice"]))
        for (entity, hash) in v7 where entity != "Recording" && entity != "SyncAccountState" {
            #expect(hashes[entity] == hash, "\(entity)")
        }
        #expect(hashes["Recording"] != v7["Recording"] && hashes["SyncAccountState"] != v7["SyncAccountState"])

        let v7Schema = Schema(versionedSchema: TranscribeSchemaV7.self)
        let v8Schema = Schema(versionedSchema: TranscribeSchemaV8.self)
        let fields = { (schema: Schema, entity: String) in
            Dictionary(uniqueKeysWithValues: (schema.entitiesByName[entity]?.attributes ?? []).map { ($0.name, $0.isOptional) })
        }
        for (entity, added) in [("Recording", ["summaryData": true, "autoTitle": true, "summaryDeclinedHere": true]),
                                ("SyncAccountState", ["catchUpsDone": true])] {
            let before = fields(v7Schema, entity), after = fields(v8Schema, entity)
            #expect(after.filter { before[$0.key] == nil } == added, "\(entity)")
            #expect(after.filter { before[$0.key] != nil } == before, "\(entity)")
        }
        #expect(fields(v8Schema, "LibraryDevice") == ["id": false, "kind": false, "appVersion": false, "summarizerRaw": false,
                                                      "summaryModel": true, "activeAt": false, "createdAt": false])
        let device = try #require(v8Schema.entitiesByName["LibraryDevice"])
        #expect(device.attributes.first { $0.name == "id" }?.isUnique == true)
        #expect(device.relationships.isEmpty)
    }

    // MARK: Backup and marker

    @Test func backupOnceAndMarkerV8() throws {
        let (root, storeURL, _) = try copyV7Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let fixtureBytes = try Data(contentsOf: try V7FixtureWriter.fixtureDirectory.appendingPathComponent("Library.store"))
        // A device that ran V2 to V7 has their markers and backups next to the store: all must stay untouched.
        let leftAlone: [(String, Data)] = [
            ("Library.schema-v2", Data("2.0.0\n".utf8)), ("Library.pre-v2-backup.store", Data("old v1 backup".utf8)),
            ("Library.schema-v3", Data("3.0.0\n".utf8)), ("Library.pre-v3-backup.store", Data("old v2 backup".utf8)),
            ("Library.schema-v4", Data("4.0.0\n".utf8)), ("Library.pre-v4-backup.store", Data("old v3 backup".utf8)),
            ("Library.schema-v5", Data("5.0.0\n".utf8)), ("Library.pre-v5-backup.store", Data("old v4 backup".utf8)),
            ("Library.schema-v6", Data("6.0.0\n".utf8)), ("Library.pre-v6-backup.store", Data("old v5 backup".utf8)),
            ("Library.schema-v7", Data("7.0.0\n".utf8)), ("Library.pre-v7-backup.store", Data("old v6 backup".utf8)),
            ("Library.pre-v7-backup.store-wal", Data("old v6 wal".utf8)),
        ]
        for (name, bytes) in leftAlone { try bytes.write(to: root.appendingPathComponent(name)) }

        let backup = ModelContainerFactory.backupURL(storeURL: storeURL)
        let marker = ModelContainerFactory.markerURL(storeURL: storeURL)
        #expect(backup.lastPathComponent == "Library.pre-v8-backup.store" && marker.lastPathComponent == "Library.schema-v8")
        #expect(ModelContainerFactory.currentVersion == 8)
        #expect(!fm.fileExists(atPath: backup.path) && !fm.fileExists(atPath: marker.path))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 3)
        }
        #expect(try Data(contentsOf: backup) == fixtureBytes)
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-wal").path))
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-shm").path))
        // The backup is the V7 store as it was, still openable by a V7 build (0.4.2 or 0.4.3).
        #expect(try MigrationTests.versionHashes(at: backup) == (try V7FixtureWriter.v7VersionHashes()))
        #expect(try String(contentsOf: marker, encoding: .utf8) == "8.0.0\n")
        let backupAfterFirst = try Data(contentsOf: backup)

        // Opening again (now a V8 store) takes no new backup.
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
        let root = fm.temporaryDirectory.appendingPathComponent("v8-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        do { _ = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL) }
        #expect(try String(contentsOf: ModelContainerFactory.markerURL(storeURL: paths.storeURL), encoding: .utf8) == "8.0.0\n")
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL).path))
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL, suffix: "-wal").path))
        #expect(try MigrationTests.versionHashes(at: paths.storeURL) == (try Self.v8VersionHashes()))
    }

    // MARK: The new fields and model

    /// Values written to every V8 field of an upgraded store (a recording's summary, automatic title and declined
    /// marker, the account's catch-ups and a device row) read back field for field after a reopen, and the other
    /// recordings stay empty. A summary written through `writeSummary` (M02) reads back as itself, with its automatic
    /// title showing and searchable.
    @Test func summaryRoundTripsInAnUpgradedStore() throws {
        let (root, storeURL, _) = try copyV7Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let by = RecordingSummary.Provenance(device: try #require(DeviceRecordID.id(installID: "mac")),
                                             channel: CaptureChannel.mac, provider: "apple", model: "apple.core3",
                                             inputs: "abc", promptVersion: 1, madeAt: Seeds.Dates.d, how: .auto)
        let made = RecordingSummary.ready(title: "Planning the launch", overview: "Dates and owners.",
                                          actionItems: [.init(text: "Book the room", owner: "Karan")],
                                          method: .structured, by: by)
        let summary = try made.encode()
        var written = RecordingSummary.ready(title: "Beta feedback", overview: "What testers said.", method: .plainText,
                                             by: by)
        var writtenID: UUID?
        let deviceID = UUID(uuidString: "D8000000-0000-4000-8000-000000000001")!
        let created = V4FixtureWriter.date(day: 30, hour: 9, minute: 0)
        let active = V4FixtureWriter.date(day: 30, hour: 11, minute: 15)
        let recordingID: UUID
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext
            let recording = try #require(try context.fetch(FetchDescriptor<Recording>()).sorted { $0.id.uuidString < $1.id.uuidString }.first)
            recordingID = recording.id
            recording.summaryData = summary
            recording.autoTitle = "Planning the launch"
            recording.summaryDeclinedHere = "def"
            let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
            account.catchUpsDone = ["recordingFields.v8", "devices.v8"]
            let device = LibraryDevice(id: deviceID, kind: CaptureChannel.mac, appVersion: "0.5.0", summarizerRaw: "ready", now: created)
            context.insert(device)
            device.summaryModel = "apple.core3"
            device.activeAt = active
            try context.save()

            // The store's own write, on another recording of the upgraded store.
            let other = try #require(try context.fetch(FetchDescriptor<Recording>())
                .sorted { $0.id.uuidString < $1.id.uuidString }.first { $0.id != recordingID && $0.title == nil })
            writtenID = other.id
            let hash = SummaryInputs.make(other).hash
            written.by.inputs = hash
            #expect(try store(context, root: root).writeSummary(written, recordingID: other.id, expected: nil, inputsHash: hash))
        }

        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = reopened.mainContext
        let recordings = try context.fetch(FetchDescriptor<Recording>())
        #expect(recordings.count == 3)
        let recording = try #require(recordings.first { $0.id == recordingID })
        #expect(recording.summaryData == summary)
        #expect(recording.autoTitle == "Planning the launch" && recording.summaryDeclinedHere == "def")
        #expect(recording.title == nil)
        #expect(recording.storedSummary == .ready(made.limited()))
        #expect(recording.effectiveTitle == "Planning the launch" && recording.isTitleAuto)
        let other = try #require(recordings.first { $0.id == writtenID })
        #expect(other.storedSummary == .ready(written) && other.autoTitle == "Beta feedback")
        #expect(other.summaryDeclinedHere == nil && other.searchText.contains("beta feedback"))
        #expect(other.title == nil && other.displayTitle == "Beta feedback" && other.isTitleAuto)
        #expect(recordings.filter { $0.id != recordingID && $0.id != writtenID }
            .allSatisfy { $0.summaryData == nil && $0.autoTitle == nil && $0.summaryDeclinedHere == nil })
        let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
        #expect(account.catchUpsDone == ["recordingFields.v8", "devices.v8"] && account.dictationWordsReplayed == true)
        let devices = try context.fetch(FetchDescriptor<LibraryDevice>())
        #expect(devices.count == 1)
        let device = try #require(devices.first)
        #expect(device.id == deviceID && device.kind == CaptureChannel.mac && device.appVersion == "0.5.0")
        #expect(device.summarizerRaw == "ready" && device.summaryModel == "apple.core3")
        #expect(device.createdAt == created && device.activeAt == active)
    }

    // MARK: Manifest read with the current types

    /// The same rows `V7FixtureWriter.readManifest` reads with the V7 types, read through the current aliases.
    static func manifest(_ context: ModelContext) throws -> Manifest {
        let v6 = try MigrationV7Tests.manifest(context)
        var base = v6.base
        base.schemaVersion = "\(TranscribeSchemaV7.versionIdentifier)"
        let words = try context.fetch(FetchDescriptor<DictationWord>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let accounts = try context.fetch(FetchDescriptor<SyncAccountState>()).sorted { $0.key < $1.key }
        return Manifest(base: base, captureSources: v6.captureSources, tagIDs: v6.tagIDs,
                        words: words.map { .init(id: $0.id, key: $0.key, text: $0.text, aliases: $0.aliases,
                                                 aliasLearnedAt: $0.aliasLearnedAt, createdAt: $0.createdAt, editedAt: $0.editedAt) },
                        dictationWordsReplayed: accounts.first?.dictationWordsReplayed)
    }
}
