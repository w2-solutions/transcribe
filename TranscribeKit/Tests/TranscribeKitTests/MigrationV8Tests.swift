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
/// once. Older libraries reach V8 through `MigrationTests` and `MigrationV3Tests` to `MigrationV7Tests`. Since V9 this is
/// the frozen V7 → V8 step: the store goes on to the current schema, whose own checks (the marker, the backup, a fresh
/// install) are in `MigrationV10Tests`.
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

        // The store on disk is now a current (V11) store, and reopening it changes nothing.
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try MigrationV12Tests.v12VersionHashes()))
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
        #expect(hashes == (try MigrationV12Tests.v12VersionHashes()))
        // V9's sharing models are in the store too, since the upgrade goes on to the current schema (`MigrationV9Tests`,
        // `MigrationV10Tests`).
        #expect(Set(hashes.keys) == Set(v7.keys).union(["LibraryDevice", "SharePerson", "ShareRule", "ReceivedSummary"]))
        // V11 then changes `VoiceProfile`, `Folder`, `Recording`, `RecordingSpeaker` and `SharePerson`
        // (`MigrationV11Tests.changedEntities`); the frozen V8 schema still has V7's.
        #expect((try Self.v8VersionHashes())["VoiceProfile"] == v7["VoiceProfile"])
        for (entity, hash) in v7 where entity != "Recording" && entity != "SyncAccountState"
            && !MigrationV11Tests.changedEntities.contains(entity) {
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
