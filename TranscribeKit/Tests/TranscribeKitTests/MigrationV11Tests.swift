import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Opens the committed V10 library (`Fixtures/V10Library`, written by `V10FixtureWriter`; 0.7.0 runs V10) under schema
/// V11, which adds tags on voices (`voice-tags.md`): `VoiceProfile.tagIDs`, and the redesign's fields (`schema-v11.md`):
/// spaces (`Folder.kindRaw`, `spaceOrder`, `spaceRulesData`, `Recording.spaceID`, `spaceSetByHand`), Discard Voice
/// (`RecordingSpeaker.discardedAt`), `SharePerson.voiceProfileID` and the local-only `VoiceProfile.contactIdentifier`.
/// Nothing may be lost, the device model lists and choices included, the sync state must come through byte for byte so
/// the upgrade sends nothing, every new field starts nil, and the one-time pre-V11 backup is taken exactly once. Older libraries reach V11 through
/// `MigrationTests` and `MigrationV3Tests` to `MigrationV10Tests`.
@Suite("Store migration to V11")
@MainActor
struct MigrationV11Tests {
    typealias Manifest = V10FixtureWriter.Manifest
    typealias ID = V9FixtureWriter.ID

    /// A temp folder holding a copy of the V10 fixture's store files, and its manifest.
    func copyV10Fixture() throws -> (root: URL, storeURL: URL, manifest: Manifest) {
        let fm = FileManager.default
        let source = try V10FixtureWriter.fixtureDirectory
        let root = fm.temporaryDirectory.appendingPathComponent("v11-migration-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let manifest = try V4FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        return (root, root.appendingPathComponent("Library.store"), manifest)
    }

    /// The current schema's entity hashes.
    static func v11VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV11.self))
    }

    /// The fixture's own Mac (install id "mac"), so its device row is this device's own.
    func store(_ context: ModelContext, root: URL) -> LibraryStore {
        LibraryStore(context: context, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                     clock: .frozen(Seeds.Dates.d), localChannel: CaptureChannel.mac)
    }

    // MARK: V10 → V11

    @Test func v10ToV11KeepsEveryRowAndSyncBaseHashes() throws {
        let (root, storeURL, expected) = try copyV10Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        // The copy really is a V10 store (not one a later schema already touched).
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try V10FixtureWriter.v10VersionHashes()))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext

            // Every manifest row round-trips through the current (V11) types: devices' models and choices too.
            let readBack = try Self.manifest(context)
            #expect(readBack == expected)
            #expect(expected.v9.base.counts.profiles == 2 && expected.deviceModels.count == 2)

            // Every voice starts with no tags, read as none.
            let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
            #expect(profiles.count == 2 && profiles.allSatisfy { $0.tagIDs == nil })

            // Every redesign field starts nil, and reads through its accessor as the old behaviour.
            #expect(profiles.allSatisfy { $0.contactIdentifier == nil })
            let folders = try context.fetch(FetchDescriptor<Folder>())
            #expect(!folders.isEmpty)
            #expect(folders.allSatisfy { $0.kindRaw == nil && $0.spaceOrder == nil && $0.spaceRulesData == nil })
            #expect(folders.allSatisfy { $0.kind == .tag && !$0.isSpace && $0.spaceRules == SpaceRules() })
            let recordings = try context.fetch(FetchDescriptor<Recording>())
            #expect(recordings.count == 3)
            #expect(recordings.allSatisfy { $0.spaceID == nil && $0.spaceSetByHand == nil && !$0.isSpaceSetByHand })
            let speakers = try context.fetch(FetchDescriptor<RecordingSpeaker>())
            #expect(!speakers.isEmpty && speakers.allSatisfy { $0.discardedAt == nil && !$0.isDiscarded })
            let people = try context.fetch(FetchDescriptor<SharePerson>())
            #expect(!people.isEmpty && people.allSatisfy { $0.voiceProfileID == nil && $0.linkedVoiceProfileID == nil })

            // The account keeps every catch-up done so far.
            let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
            #expect(account.engineState == V9FixtureWriter.engineState && account.pausedReason == nil)
            #expect(account.accountHash == V9FixtureWriter.accountHash)
            #expect(account.catchUpsDone == V10FixtureWriter.catchUpsDone)

            // The sharing models and voices read through the current store API.
            let store = store(context, root: root)
            #expect(try store.people().map(\.id) == [ID.sam])
            #expect(try store.effectiveShares(recordingID: ID.recordingB) == [ID.sam: .audio])
            #expect(try store.stampCaptureChannels() == 0)
        }

        // The store on disk is now a V11 store, and reopening it changes nothing.
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v11VersionHashes()))
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        #expect(try Self.manifest(reopened.mainContext) == expected)
    }

    /// V11's synced voice field is a `SyncSchema.addedFields` entry, nil after the upgrade, so every record's projected
    /// hashes still equal the base hashes the V10 build agreed with the server: both voices, both device rows (with
    /// their model lists and choices) and the sharing models included. A full scan right after the upgrade queues only
    /// what was already pending.
    @Test func upgradeQueuesNothingToSync() async throws {
        let (root, storeURL, _) = try copyV10Fixture()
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
        #expect(compared[.profile] == 2 && compared[.device] == 2 && compared[.recording] == 2 && compared[.speaker] == 4)
        for id in [ID.liam, ID.karan] {
            let row = try #require(rows.first { $0.entityID == id })
            #expect(row.baseHashes[SyncSchema.Group.tags] == nil, "\(id)")
        }
        // No row's base or projection has a V11 redesign group (`schema-v11.md`).
        let v11Groups: Set<String> = [SyncSchema.Group.space, SyncSchema.Group.discard, SyncSchema.Group.kind,
                                      SyncSchema.Group.spaceOrder, SyncSchema.Group.spaceRules, SyncSchema.Group.voice]
        for row in rows {
            #expect(Set(row.baseHashes.keys).isDisjoint(with: v11Groups), "\(row.recordName)")
            guard let id = row.recordID, let e = projector.entity(id) else { continue }
            #expect(Set(RecordProjector.hashes(e, unresolved: row.unresolvedLinks).keys).isDisjoint(with: v11Groups),
                    "\(row.recordName)")
        }

        let detector = ChangeDetector(store: store, clock: .frozen(Seeds.Dates.d))
        let outcome = try await detector.fullScan()
        #expect(outcome.massDelete == nil)
        #expect(outcome.saves == [SyncRecordID(type: .sample, entityID: ID.liamMac)])
        #expect(outcome.deletes == [SyncRecordID(type: .sample, entityID: ID.deletedSample)])
        #expect(try context.fetchCount(FetchDescriptor<SyncRecordState>()) == 25)
    }

    /// The frozen V10 schema against V11: `VoiceProfile`, `Folder`, `Recording`, `RecordingSpeaker` and `SharePerson`
    /// gain optional fields only, and are the only entities that change; no entity or relationship is added.
    @Test func v11AddsOnlyOptionalFields() throws {
        let (root, storeURL, _) = try copyV10Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        do { _ = try ModelContainerFactory.make(inMemory: false, url: storeURL) }
        let hashes = try MigrationTests.versionHashes(at: storeURL)
        let v10 = try V10FixtureWriter.v10VersionHashes()
        #expect(hashes == (try Self.v11VersionHashes()))
        #expect(Set(hashes.keys) == Set(v10.keys))
        for (entity, hash) in v10 where !Self.changedEntities.contains(entity) { #expect(hashes[entity] == hash, "\(entity)") }
        for entity in Self.changedEntities { #expect(hashes[entity] != v10[entity], "\(entity)") }

        let fields = { (schema: Schema, entity: String) in
            Dictionary(uniqueKeysWithValues: (schema.entitiesByName[entity]?.attributes ?? []).map { ($0.name, $0.isOptional) })
        }
        let added: [String: [String: Bool]] = [
            "VoiceProfile": ["tagIDs": true, "contactIdentifier": true],
            "Folder": ["kindRaw": true, "spaceOrder": true, "spaceRulesData": true],
            "Recording": ["spaceID": true, "spaceSetByHand": true],
            "RecordingSpeaker": ["discardedAt": true],
            "SharePerson": ["voiceProfileID": true],
        ]
        #expect(Set(added.keys) == Self.changedEntities)
        for (entity, new) in added {
            let before = fields(Schema(versionedSchema: TranscribeSchemaV10.self), entity)
            let after = fields(Schema(versionedSchema: TranscribeSchemaV11.self), entity)
            #expect(after.filter { before[$0.key] == nil } == new, "\(entity)")
            #expect(after.filter { before[$0.key] != nil } == before, "\(entity)")
            let relationships = { (schema: Schema) in
                Set((schema.entitiesByName[entity]?.relationships ?? []).map(\.name))
            }
            #expect(relationships(Schema(versionedSchema: TranscribeSchemaV11.self))
                    == relationships(Schema(versionedSchema: TranscribeSchemaV10.self)), "\(entity)")
        }
    }

    /// The entities V11 changes (all by optional fields only).
    static let changedEntities: Set<String> = ["VoiceProfile", "Folder", "Recording", "RecordingSpeaker", "SharePerson"]

    // MARK: Backup and marker

    @Test func backupOnceAndMarkerV11() throws {
        let (root, storeURL, _) = try copyV10Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let fixtureBytes = try Data(contentsOf: try V10FixtureWriter.fixtureDirectory.appendingPathComponent("Library.store"))
        // A device that ran V2 to V10 has their markers and backups next to the store: all must stay untouched.
        let leftAlone: [(String, Data)] = [
            ("Library.schema-v2", Data("2.0.0\n".utf8)), ("Library.pre-v2-backup.store", Data("old v1 backup".utf8)),
            ("Library.schema-v3", Data("3.0.0\n".utf8)), ("Library.pre-v3-backup.store", Data("old v2 backup".utf8)),
            ("Library.schema-v4", Data("4.0.0\n".utf8)), ("Library.pre-v4-backup.store", Data("old v3 backup".utf8)),
            ("Library.schema-v5", Data("5.0.0\n".utf8)), ("Library.pre-v5-backup.store", Data("old v4 backup".utf8)),
            ("Library.schema-v6", Data("6.0.0\n".utf8)), ("Library.pre-v6-backup.store", Data("old v5 backup".utf8)),
            ("Library.schema-v7", Data("7.0.0\n".utf8)), ("Library.pre-v7-backup.store", Data("old v6 backup".utf8)),
            ("Library.schema-v8", Data("8.0.0\n".utf8)), ("Library.pre-v8-backup.store", Data("old v7 backup".utf8)),
            ("Library.schema-v9", Data("9.0.0\n".utf8)), ("Library.pre-v9-backup.store", Data("old v8 backup".utf8)),
            ("Library.schema-v10", Data("10.0.0\n".utf8)), ("Library.pre-v10-backup.store", Data("old v9 backup".utf8)),
            ("Library.pre-v10-backup.store-wal", Data("old v9 wal".utf8)),
        ]
        // The V10 marker says the store was opened by V10; it is not this build's marker, so the backup is still taken.
        for (name, bytes) in leftAlone { try bytes.write(to: root.appendingPathComponent(name)) }

        let backup = ModelContainerFactory.backupURL(storeURL: storeURL)
        let marker = ModelContainerFactory.markerURL(storeURL: storeURL)
        #expect(backup.lastPathComponent == "Library.pre-v11-backup.store" && marker.lastPathComponent == "Library.schema-v11")
        #expect(ModelContainerFactory.currentVersion == 11)
        #expect(!fm.fileExists(atPath: backup.path) && !fm.fileExists(atPath: marker.path))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 3)
        }
        #expect(try Data(contentsOf: backup) == fixtureBytes)
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-wal").path))
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-shm").path))
        // The backup is the V10 store as it was, still openable by a V10 build (0.7.0).
        #expect(try MigrationTests.versionHashes(at: backup) == (try V10FixtureWriter.v10VersionHashes()))
        #expect(try String(contentsOf: marker, encoding: .utf8) == "11.0.0\n")
        let backupAfterFirst = try Data(contentsOf: backup)

        // Opening again (now a V11 store) takes no new backup.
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
        let root = fm.temporaryDirectory.appendingPathComponent("v11-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        do { _ = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL) }
        #expect(try String(contentsOf: ModelContainerFactory.markerURL(storeURL: paths.storeURL), encoding: .utf8) == "11.0.0\n")
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL).path))
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL, suffix: "-wal").path))
        #expect(try MigrationTests.versionHashes(at: paths.storeURL) == (try Self.v11VersionHashes()))
    }

    // MARK: The new field

    /// Tags written to both voices of an upgraded store (one list, one emptied) read back exactly after a reopen, and
    /// every V10 row beside them is untouched.
    @Test func voiceTagsRoundTripInAnUpgradedStore() throws {
        let (root, storeURL, expected) = try copyV10Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let liamTags = [ID.work, ID.clients].sorted { $0.uuidString < $1.uuidString }
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext
            let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
            try #require(profiles.first { $0.id == ID.liam }).tagIDs = liamTags
            try #require(profiles.first { $0.id == ID.karan }).tagIDs = []
            try context.save()
        }

        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = reopened.mainContext
        let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
        #expect(profiles.first { $0.id == ID.liam }?.tagIDs == liamTags)
        #expect(profiles.first { $0.id == ID.karan }?.tagIDs == [])
        #expect(try Self.manifest(context) == expected)
    }

    /// Every redesign field written in an upgraded store (a space with order and rules, a recording filed by hand, a
    /// discarded speaker, a linked person, a voice's contact) reads back exactly after a reopen, and every V10 row beside
    /// them is untouched.
    @Test func redesignFieldsRoundTripInAnUpgradedStore() throws {
        let (root, storeURL, expected) = try copyV10Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let rules = SpaceRules(filingDeviceIDs: ["mac-device"], claudeCanRead: false)
        let discarded = Date(timeIntervalSince1970: 1_765_000_000)
        var spaceID: UUID?, recordingID: UUID?, speakerID: UUID?, personID: UUID?
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext
            let space = try #require(try context.fetch(FetchDescriptor<Folder>()).first)
            space.kind = .space
            space.spaceOrder = 0
            space.spaceRules = rules
            spaceID = space.id
            let recording = try #require(try context.fetch(FetchDescriptor<Recording>()).first)
            recording.setSpace(space.id, byHand: true)
            recordingID = recording.id
            // A voice without a name: a discard beside a name is not in force (`isDiscarded`), and a fetch's `.first`
            // is in no set order, so taking any speaker made this flaky (G3, 2026-12-16).
            let speaker = try #require(try context.fetch(FetchDescriptor<RecordingSpeaker>()).first { !$0.hasName })
            speaker.markDiscarded(at: discarded)
            speakerID = speaker.id
            let person = try #require(try context.fetch(FetchDescriptor<SharePerson>()).first)
            person.linkedVoiceProfileID = ID.karan
            personID = person.id
            try #require(try context.fetch(FetchDescriptor<VoiceProfile>()).first { $0.id == ID.liam }).contactIdentifier = "contact-1"
            try context.save()
        }

        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = reopened.mainContext
        let space = try #require(try context.fetch(FetchDescriptor<Folder>()).first { $0.id == spaceID })
        #expect(space.kind == .space && space.kindRaw == "space" && space.spaceOrder == 0 && space.spaceRules == rules)
        let recording = try #require(try context.fetch(FetchDescriptor<Recording>()).first { $0.id == recordingID })
        #expect(recording.spaceID == spaceID && recording.spaceSetByHand == true && recording.isSpaceSetByHand)
        let speaker = try #require(try context.fetch(FetchDescriptor<RecordingSpeaker>()).first { $0.id == speakerID })
        #expect(speaker.discardedAt == discarded && speaker.isDiscarded)
        let person = try #require(try context.fetch(FetchDescriptor<SharePerson>()).first { $0.id == personID })
        #expect(person.voiceProfileID == ID.karan && person.linkedVoiceProfileID == ID.karan)
        let liam = try #require(try context.fetch(FetchDescriptor<VoiceProfile>()).first { $0.id == ID.liam })
        #expect(liam.contactIdentifier == "contact-1")
        #expect(try Self.manifest(context) == expected)
    }

    // MARK: Manifest read with the current types

    /// The same rows `V10FixtureWriter.readManifest` reads with the V10 types, read through the current aliases.
    static func manifest(_ context: ModelContext) throws -> Manifest {
        var v9 = try MigrationV10Tests.manifest(context)
        v9.base.schemaVersion = "\(TranscribeSchemaV10.versionIdentifier)"
        let devices = try context.fetch(FetchDescriptor<LibraryDevice>()).sorted { $0.id.uuidString < $1.id.uuidString }
        return Manifest(v9: v9, deviceModels: devices.map {
            .init(id: $0.id, modelsData: $0.modelsData?.base64EncodedString(), choicesData: $0.choicesData?.base64EncodedString(),
                  choicesAccount: $0.choicesAccount)
        })
    }
}
