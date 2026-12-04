import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Opens the committed V8 library (`Fixtures/V8Library`, written by `V8FixtureWriter`; the summaries release runs V8)
/// under schema V9, which adds sharing: people, share rules and received summaries. Nothing may be lost, the summaries,
/// device rows and catch-up markers included, the sync state must come through byte for byte so the upgrade sends
/// nothing, the new models start empty with `"sharing.v9"` not done, and the one-time pre-V9 backup is taken exactly
/// once. Older libraries reach V9 through `MigrationTests` and `MigrationV3Tests` to `MigrationV8Tests`.
@Suite("Store migration to V9")
@MainActor
struct MigrationV9Tests {
    typealias Manifest = V8FixtureWriter.Manifest
    typealias ID = V8FixtureWriter.ID

    /// A temp folder holding a copy of the V8 fixture's store files, and its manifest.
    func copyV8Fixture() throws -> (root: URL, storeURL: URL, manifest: Manifest) {
        let fm = FileManager.default
        let source = try V8FixtureWriter.fixtureDirectory
        let root = fm.temporaryDirectory.appendingPathComponent("v9-migration-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let manifest = try V4FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        return (root, root.appendingPathComponent("Library.store"), manifest)
    }

    /// The current schema's entity hashes.
    static func v9VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV9.self))
    }

    /// The fixture's own Mac (install id "mac"), so its device row is this device's own.
    func store(_ context: ModelContext, root: URL) -> LibraryStore {
        LibraryStore(context: context, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                     clock: .frozen(Seeds.Dates.d), localChannel: CaptureChannel.mac)
    }

    // MARK: V8 → V9

    @Test func v8ToV9KeepsEveryRowAndSyncBaseHashes() throws {
        let (root, storeURL, expected) = try copyV8Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        // The copy really is a V8 store (not one a later schema already touched).
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try V8FixtureWriter.v8VersionHashes()))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext

            // Every manifest row round-trips through the current (V9) types: summaries, devices and catch-ups too.
            let readBack = try Self.manifest(context)
            #expect(readBack == expected)
            #expect(expected.base.counts.syncRecords == 21 && expected.devices.count == 2 && expected.summaries.count == 2)

            // The summaries read through the current accessors: A's title shows and is searchable; B's decline stays.
            let a = try #require(try context.fetch(FetchDescriptor<Recording>()).first { $0.id == ID.recordingA })
            #expect(a.isTitleAuto && a.displayTitle == V8FixtureWriter.autoTitleA)
            guard case .ready(let summary) = a.storedSummary else { Issue.record("A's summary does not read as ready"); return }
            #expect(summary.title == V8FixtureWriter.autoTitleA && summary.by.device == V8FixtureWriter.macDeviceID)
            let b = try #require(try context.fetch(FetchDescriptor<Recording>()).first { $0.id == ID.recordingB })
            #expect(b.storedSummary == StoredSummary.none && b.summaryDeclinedHere == V8FixtureWriter.declinedHereB)

            // The account keeps both V8 catch-ups; the sharing catch-up has not run yet.
            let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
            #expect(account.engineState == V8FixtureWriter.engineState && account.pausedReason == nil)
            #expect(account.catchUpsDone == V8FixtureWriter.catchUpsDone)
            #expect(account.catchUpsDone?.contains(SyncCoordinator.CatchUp.sharing) == false)

            // Every V9 model starts empty.
            #expect(try context.fetchCount(FetchDescriptor<SharePerson>()) == 0)
            #expect(try context.fetchCount(FetchDescriptor<ShareRule>()) == 0)
            #expect(try context.fetchCount(FetchDescriptor<ReceivedSummary>()) == 0)
            #expect(try store(context, root: root).stampCaptureChannels() == 0)
        }

        // The store on disk is now a V9 store, and reopening it changes nothing.
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v9VersionHashes()))
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        #expect(try Self.manifest(reopened.mainContext) == expected)
    }

    /// V9 adds only new models, so every record's projected hashes still equal the base hashes the V8 build agreed
    /// with the server: A's summary and both device rows included. A full scan right after the upgrade queues only
    /// what was already pending.
    @Test func upgradeQueuesNothingToSync() async throws {
        let (root, storeURL, _) = try copyV8Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = container.mainContext
        let store = store(context, root: root)
        #expect(store.deviceRecordID == V8FixtureWriter.macDeviceID)
        let projector = RecordProjector(context: context, localDeviceID: store.deviceRecordID)

        let rows = try context.fetch(FetchDescriptor<SyncRecordState>())
        var compared: [SyncRecordType: Int] = [:]
        for row in rows {
            guard let id = row.recordID, let e = projector.entity(id) else { continue }
            #expect(RecordProjector.hashes(e, unresolved: row.unresolvedLinks) == row.baseHashes, "\(row.recordName)")
            compared[id.type, default: 0] += 1
        }
        #expect(compared.values.reduce(0, +) == 20)
        #expect(compared[.recording] == 2 && compared[.folder] == 2 && compared[.speaker] == 4 && compared[.groupLabel] == 1)
        #expect(compared[.dictationWord] == 2 && compared[.device] == 2)
        let aRow = try #require(rows.first { $0.entityID == ID.recordingA })
        #expect(aRow.baseHashes[SyncSchema.Group.summary] != nil)

        let detector = ChangeDetector(store: store, clock: .frozen(Seeds.Dates.d))
        let outcome = try await detector.fullScan()
        #expect(outcome.massDelete == nil)
        #expect(outcome.saves == [SyncRecordID(type: .sample, entityID: ID.liamMac)])
        #expect(outcome.deletes == [SyncRecordID(type: .sample, entityID: ID.deletedSample)])
        #expect(try context.fetchCount(FetchDescriptor<SyncRecordState>()) == 21)
    }

    /// The frozen V8 schema against V9: three new entities with the fields `sharing.md` lists; every V8 entity is
    /// exactly as it was.
    @Test func v9AddsPeopleRulesAndReceivedSummaries() throws {
        let (root, storeURL, _) = try copyV8Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        do { _ = try ModelContainerFactory.make(inMemory: false, url: storeURL) }
        let hashes = try MigrationTests.versionHashes(at: storeURL)
        let v8 = try V8FixtureWriter.v8VersionHashes()
        #expect(hashes == (try Self.v9VersionHashes()))
        #expect(Set(hashes.keys) == Set(v8.keys).union(["SharePerson", "ShareRule", "ReceivedSummary"]))
        for (entity, hash) in v8 { #expect(hashes[entity] == hash, "\(entity)") }

        let v9Schema = Schema(versionedSchema: TranscribeSchemaV9.self)
        let fields = { (entity: String) in
            Dictionary(uniqueKeysWithValues: (v9Schema.entitiesByName[entity]?.attributes ?? []).map { ($0.name, $0.isOptional) })
        }
        #expect(fields("SharePerson") == ["id": false, "label": false, "senderName": false, "createdAt": false])
        #expect(fields("ShareRule") == ["id": false, "personID": false, "targetKindRaw": false, "targetID": false,
                                        "tagNameKey": true, "levelRaw": false, "createdAt": false])
        #expect(fields("ReceivedSummary") == ["id": false, "ownerKey": false, "recordingID": false, "summaryData": false,
                                              "madeAt": false])
        for entity in ["SharePerson", "ShareRule", "ReceivedSummary"] {
            let e = try #require(v9Schema.entitiesByName[entity])
            #expect(e.attributes.first { $0.name == "id" }?.isUnique == true, "\(entity)")
            #expect(e.relationships.isEmpty, "\(entity): plain ids only, never links")
        }
    }

    // MARK: Backup and marker

    @Test func backupOnceAndMarkerV9() throws {
        let (root, storeURL, _) = try copyV8Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let fixtureBytes = try Data(contentsOf: try V8FixtureWriter.fixtureDirectory.appendingPathComponent("Library.store"))
        // A device that ran V2 to V8 has their markers and backups next to the store: all must stay untouched.
        let leftAlone: [(String, Data)] = [
            ("Library.schema-v2", Data("2.0.0\n".utf8)), ("Library.pre-v2-backup.store", Data("old v1 backup".utf8)),
            ("Library.schema-v3", Data("3.0.0\n".utf8)), ("Library.pre-v3-backup.store", Data("old v2 backup".utf8)),
            ("Library.schema-v4", Data("4.0.0\n".utf8)), ("Library.pre-v4-backup.store", Data("old v3 backup".utf8)),
            ("Library.schema-v5", Data("5.0.0\n".utf8)), ("Library.pre-v5-backup.store", Data("old v4 backup".utf8)),
            ("Library.schema-v6", Data("6.0.0\n".utf8)), ("Library.pre-v6-backup.store", Data("old v5 backup".utf8)),
            ("Library.schema-v7", Data("7.0.0\n".utf8)), ("Library.pre-v7-backup.store", Data("old v6 backup".utf8)),
            ("Library.schema-v8", Data("8.0.0\n".utf8)), ("Library.pre-v8-backup.store", Data("old v7 backup".utf8)),
            ("Library.pre-v8-backup.store-wal", Data("old v7 wal".utf8)),
        ]
        for (name, bytes) in leftAlone { try bytes.write(to: root.appendingPathComponent(name)) }

        let backup = ModelContainerFactory.backupURL(storeURL: storeURL)
        let marker = ModelContainerFactory.markerURL(storeURL: storeURL)
        #expect(backup.lastPathComponent == "Library.pre-v9-backup.store" && marker.lastPathComponent == "Library.schema-v9")
        #expect(ModelContainerFactory.currentVersion == 9)
        #expect(!fm.fileExists(atPath: backup.path) && !fm.fileExists(atPath: marker.path))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 3)
        }
        #expect(try Data(contentsOf: backup) == fixtureBytes)
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-wal").path))
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-shm").path))
        // The backup is the V8 store as it was, still openable by a V8 build (the summaries release).
        #expect(try MigrationTests.versionHashes(at: backup) == (try V8FixtureWriter.v8VersionHashes()))
        #expect(try String(contentsOf: marker, encoding: .utf8) == "9.0.0\n")
        let backupAfterFirst = try Data(contentsOf: backup)

        // Opening again (now a V9 store) takes no new backup.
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
        let root = fm.temporaryDirectory.appendingPathComponent("v9-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        do { _ = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL) }
        #expect(try String(contentsOf: ModelContainerFactory.markerURL(storeURL: paths.storeURL), encoding: .utf8) == "9.0.0\n")
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL).path))
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL, suffix: "-wal").path))
        #expect(try MigrationTests.versionHashes(at: paths.storeURL) == (try Self.v9VersionHashes()))
    }

    // MARK: The new models

    /// A person, two rules (one on a tag, one on a recording) and a received summary written through the store into an
    /// upgraded library read back field for field after a reopen, and the V8 data beside them is untouched.
    @Test func sharingRoundTripsInAnUpgradedStore() throws {
        let (root, storeURL, expected) = try copyV8Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let ownerKey = String(repeating: "ab", count: 32)
        let sharedRecording = UUID(uuidString: "A9000000-0000-4000-8000-000000000001")!
        let by = RecordingSummary.Provenance(device: V8FixtureWriter.macDeviceID, channel: CaptureChannel.mac,
                                             provider: "apple", model: "apple.core3", inputs: "h1:abc", promptVersion: 1,
                                             madeAt: Seeds.Dates.d, how: .asked)
        let own = RecordingSummary.ready(title: "Their plan", overview: "What they agreed.", method: .structured, by: by)
        var personID = UUID()
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let store = store(container.mainContext, root: root)
            personID = try store.createPerson(label: "Sam", senderName: "Liam")
            try store.setShare(personID: personID, target: .tag(ID.work), level: .transcript)
            try store.setShare(personID: personID, target: .recording(ID.recordingB), level: .audio)
            #expect(try store.writeReceivedSummary(own, ownerKey: ownerKey, recordingID: sharedRecording, expected: nil))
        }

        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = reopened.mainContext
        let store = store(context, root: root)
        let people = try store.people()
        #expect(people.map(\.id) == [personID] && people[0].label == "Sam" && people[0].senderName == "Liam")
        let rules = try store.shareRules()
        #expect(rules.count == 2)
        let tagRule = try #require(rules.first { $0.target == .tag(ID.work) })
        #expect(tagRule.level == .transcript && tagRule.tagNameKey == "work" && tagRule.personID == personID)
        let recordingRule = try #require(rules.first { $0.target == .recording(ID.recordingB) })
        #expect(recordingRule.level == .audio && recordingRule.tagNameKey == nil)
        #expect(try store.effectiveShares(recordingID: ID.recordingA) == [personID: .transcript])
        #expect(try store.effectiveShares(recordingID: ID.recordingB) == [personID: .audio])
        let received = try #require(try store.receivedSummary(ownerKey: ownerKey, recordingID: sharedRecording))
        #expect(received.id == ReceivedSummaryID.id(ownerKey: ownerKey, recordingID: sharedRecording))
        #expect(RecordingSummary.read(received.summaryData) == .ready(own))
        // The V8 rows beside them are untouched.
        #expect(try Self.manifest(context) == expected)
    }

    // MARK: Manifest read with the current types

    /// The same rows `V8FixtureWriter.readManifest` reads with the V8 types, read through the current aliases.
    static func manifest(_ context: ModelContext) throws -> Manifest {
        let v7 = try MigrationV8Tests.manifest(context)
        var base = v7.base
        base.schemaVersion = "\(TranscribeSchemaV8.versionIdentifier)"
        let recordings = try context.fetch(FetchDescriptor<Recording>())
        var summaries: [String: Manifest.SummaryRow] = [:]
        for r in recordings where r.summaryData != nil || r.autoTitle != nil || r.summaryDeclinedHere != nil {
            summaries[r.id.uuidString] = .init(summaryData: r.summaryData?.base64EncodedString(), autoTitle: r.autoTitle,
                                               summaryDeclinedHere: r.summaryDeclinedHere)
        }
        let devices = try context.fetch(FetchDescriptor<LibraryDevice>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let accounts = try context.fetch(FetchDescriptor<SyncAccountState>()).sorted { $0.key < $1.key }
        return Manifest(base: base, captureSources: v7.captureSources, tagIDs: v7.tagIDs,
                        words: v7.words.map { .init(id: $0.id, key: $0.key, text: $0.text, aliases: $0.aliases,
                                                    aliasLearnedAt: $0.aliasLearnedAt, createdAt: $0.createdAt, editedAt: $0.editedAt) },
                        dictationWordsReplayed: v7.dictationWordsReplayed, summaries: summaries,
                        devices: devices.map { .init(id: $0.id, kind: $0.kind, appVersion: $0.appVersion,
                                                     summarizerRaw: $0.summarizerRaw, summaryModel: $0.summaryModel,
                                                     activeAt: $0.activeAt, createdAt: $0.createdAt) },
                        catchUpsDone: accounts.first?.catchUpsDone)
    }
}
