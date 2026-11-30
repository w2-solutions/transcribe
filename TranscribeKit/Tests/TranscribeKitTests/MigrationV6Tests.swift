import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Opens the committed V5 library (`Fixtures/V5Library`, written by `V5FixtureWriter`; 0.3.4 to 0.3.8 run V5 on the
/// iPhone and the Mac) under schema V6, where folders become tags. Nothing may be lost, the sync state must come
/// through byte for byte so the upgrade sends nothing, every folder reads as a tag and every recording in a folder as
/// tagged with it, and the upgrade writes no `tagIDs`. The one-time pre-V6 backup is taken exactly once. Older
/// libraries reach V6 through `MigrationTests`, `MigrationV3Tests`, `MigrationV4Tests` and `MigrationV5Tests`.
@Suite("Store migration to V6")
@MainActor
struct MigrationV6Tests {
    typealias Manifest = V5FixtureWriter.Manifest
    typealias ID = V5FixtureWriter.ID

    /// A temp folder holding a copy of the V5 fixture's store files, and its manifest.
    func copyV5Fixture() throws -> (root: URL, storeURL: URL, manifest: Manifest) {
        let fm = FileManager.default
        let source = try V5FixtureWriter.fixtureDirectory
        let root = fm.temporaryDirectory.appendingPathComponent("v6-migration-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let manifest = try V5FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        return (root, root.appendingPathComponent("Library.store"), manifest)
    }

    /// The current schema's entity hashes.
    static func v6VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV6.self))
    }

    func store(_ context: ModelContext, root: URL, channel: String = CaptureChannel.iphone) -> LibraryStore {
        LibraryStore(context: context, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("phone"),
                     clock: .frozen(Seeds.Dates.d), localChannel: channel)
    }

    func recordings(_ context: ModelContext) throws -> [UUID: Recording] {
        Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Recording>()).map { ($0.id, $0) })
    }

    // MARK: V5 → V6

    @Test func v5ToV6KeepsEveryRowAndSyncBaseHashes() throws {
        let (root, storeURL, expected) = try copyV5Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        // The copy really is a V5 store (not one a later schema already touched).
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try V5FixtureWriter.v5VersionHashes()))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext

            // Every manifest row round-trips through the current (V6) types, labels and sync rows included.
            let readBack = try Self.manifest(context)
            #expect(readBack == expected)
            #expect(expected.counts.syncRecords == 22 && expected.counts.folders == 3)

            // The typed accessors read the kept bookkeeping as before.
            let rows = try context.fetch(FetchDescriptor<SyncRecordState>())
            let mustMerge = try #require(rows.first { $0.entityID == ID.liamMac })
            #expect(mustMerge.mustMergeWithServer && mustMerge.pending == .save && !mustMerge.baseHashes.isEmpty)
            let d = try #require(rows.first { $0.entityID == ID.recordingD })
            #expect(d.unresolvedLinks == ["folderID": ID.unresolvedFolder.uuidString])
            #expect(rows.first { $0.entityID == ID.deletedSample }?.pending == .delete)
            let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
            #expect(account.engineState == V5FixtureWriter.engineState && account.pausedReason == nil)

            // The V5 field survives; the V6 field starts unwritten everywhere.
            let speakers = try context.fetch(FetchDescriptor<RecordingSpeaker>())
            #expect(speakers.first { $0.id == ID.speakerC1 }?.source == .system)
            #expect(try context.fetch(FetchDescriptor<Recording>()).allSatisfy { $0.tagIDs == nil })
            #expect(try store(context, root: root).stampCaptureChannels() == 0)
        }

        // The store on disk is now a V6 store, and reopening it changes nothing.
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v6VersionHashes()))
        let reopened = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        #expect(try Self.manifest(reopened.mainContext) == expected)
    }

    /// V6 adds a recording field that is nil for every V5 recording, so every record's projected hashes still equal the
    /// base hashes the V5 build agreed with the server (folders, the unresolved folder link and the system speaker
    /// included). A full scan right after the upgrade queues only what was already pending. When the recording's sync
    /// fields gain `tagIDs`, nil must not change them.
    @Test func upgradeQueuesNothingToSync() async throws {
        let (root, storeURL, _) = try copyV5Fixture()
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
        #expect(compared.values.reduce(0, +) == 21)
        #expect(compared[.recording] == 4 && compared[.folder] == 3 && compared[.speaker] == 6 && compared[.groupLabel] == 1)

        let detector = ChangeDetector(store: store(context, root: root), clock: .frozen(Seeds.Dates.d))
        let outcome = try await detector.fullScan()
        #expect(outcome.massDelete == nil)
        #expect(outcome.saves == [SyncRecordID(type: .sample, entityID: ID.liamMac)])
        #expect(outcome.deletes == [SyncRecordID(type: .sample, entityID: ID.deletedSample)])
        #expect(try context.fetchCount(FetchDescriptor<SyncRecordState>()) == 22)
    }

    @Test func onDiskHashesAreV6() throws {
        let (root, storeURL, _) = try copyV5Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        do { _ = try ModelContainerFactory.make(inMemory: false, url: storeURL) }
        let hashes = try MigrationTests.versionHashes(at: storeURL)
        let v5 = try V5FixtureWriter.v5VersionHashes()
        #expect(hashes == (try Self.v6VersionHashes()))
        #expect(Set(hashes.keys) == Set(v5.keys))
        // Only the recording (a new attribute) changed shape; the tag is the V5 folder entity exactly as it was.
        for (entity, hash) in v5 where entity != "Recording" { #expect(hashes[entity] == hash, "\(entity)") }
        #expect(hashes["Recording"] != v5["Recording"])
        #expect(hashes["Folder"] == v5["Folder"])
    }

    // MARK: Folders become tags

    @Test func foldersReadAsTagsAndTheUpgradeWritesNoTags() throws {
        let (root, storeURL, expected) = try copyV5Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = container.mainContext

        // Every folder is a tag, empty ones included.
        let tags = try context.fetch(FetchDescriptor<TranscribeKit.Tag>())
        #expect(Set(tags.map(\.id)) == Set(expected.folders.map(\.id)))
        #expect(Set(tags.map(\.name)) == ["Work", "Clients", "Empty"])

        let r = try recordings(context)
        let a = try #require(r[ID.recordingA]), b = try #require(r[ID.recordingB]), c = try #require(r[ID.recordingC])
        let d = try #require(r[ID.recordingD]), queued = try #require(r[ID.queued])
        // A recording that was in folder F reports tags [F], with F as its primary tag.
        #expect(a.tags.map(\.id) == [ID.work] && a.effectiveTagIDs == [ID.work] && a.primaryTag?.id == ID.work)
        #expect(c.tags.map(\.name) == ["Clients"] && c.tagIDSet == [ID.clients] && c.hasTag(ID.clients))
        // No folder, no tags; a folder that has not arrived shows no tag yet.
        #expect(b.tags.isEmpty && b.effectiveTagIDs.isEmpty)
        #expect(d.tags.isEmpty && d.tagIDSet.isEmpty)
        #expect(queued.tags.isEmpty)
        // Nothing was written: every recording's tags are derived from its folder.
        #expect(r.values.allSatisfy { $0.tagIDs == nil })
        #expect(!context.hasChanges)

        // Counts and grouping read the derived tags; the empty tag has no recordings and no section.
        let all = Array(r.values)
        #expect(LibraryQuery.tagCounts(all) == [ID.work: 1, ID.clients: 1])
        let sections = LibraryQuery.groupedByTag(LibraryQuery().apply(to: all), tags: tags)
        #expect(sections.map { $0.tag?.name } == ["Clients", "Work", nil])
        #expect(sections.last?.recordings.map(\.id) == [ID.queued, ID.recordingD, ID.recordingB])
        #expect(LibraryQuery(filter: .folder(ID.clients)).apply(to: all).map(\.id) == [ID.recordingC])

        // When D's folder arrives and its link resolves (sync sets the folder), D reads as tagged with it.
        let late = TranscribeKit.Tag(id: ID.unresolvedFolder, name: "Late", createdAt: V5FixtureWriter.date(day: 20, hour: 7, minute: 0))
        context.insert(late)
        d.folder = late
        #expect(d.tags.map(\.id) == [ID.unresolvedFolder] && d.tagIDs == nil)
    }

    @Test func tagIDsRoundTripAndAnEmptyListIsNotNil() throws {
        let (root, storeURL, _) = try copyV5Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let arriving = UUID(uuidString: "F6000000-0000-4000-8000-0000000000AA")!
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let r = try recordings(container.mainContext)
            r[ID.recordingA]?.tagIDs = [ID.clients, ID.work, arriving]
            r[ID.recordingC]?.tagIDs = []
            try container.mainContext.save()
        }
        let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let r = try recordings(container.mainContext)
        let a = try #require(r[ID.recordingA]), c = try #require(r[ID.recordingC])
        #expect(a.tagIDs == [ID.clients, ID.work, arriving])
        // A tag that has not arrived is kept and skipped when shown; tags show by name.
        #expect(a.tags.map(\.name) == ["Clients", "Work"])
        // [] is a real "no tags", even while the legacy folder still says Clients.
        #expect(c.tagIDs == [] && c.tags.isEmpty && c.folder?.id == ID.clients)
        #expect(r[ID.recordingB]?.tagIDs == nil)
    }

    @Test func theStoreTagsAnUpgradedLibrary() throws {
        let (root, storeURL, _) = try copyV5Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = container.mainContext
        let s = store(context, root: root, channel: CaptureChannel.mac)

        // Adding a tag to a derived recording writes the full set and keeps its folder as the primary tag.
        try s.addTag(ID.work, toRecording: ID.recordingC)
        var r = try recordings(context)
        #expect(r[ID.recordingC]?.tagIDs == [ID.work, ID.clients].sorted { $0.uuidString < $1.uuidString })
        #expect(r[ID.recordingC]?.folder?.id == ID.clients)
        // The folder that already exists is the tag: no duplicate is made.
        #expect(try s.createTag(name: " work ") == ID.work)
        #expect(try context.fetchCount(FetchDescriptor<TranscribeKit.Tag>()) == 3)
        // Deleting a tag that a derived recording is in clears its folder and leaves it unwritten.
        try s.deleteTag(id: ID.empty)
        try s.deleteTag(id: ID.work)
        r = try recordings(context)
        #expect(r[ID.recordingA]?.folder == nil && r[ID.recordingA]?.tagIDs == nil && r.count == 5)
        #expect(r[ID.recordingC]?.tagIDs == [ID.clients] && r[ID.recordingC]?.folder?.id == ID.clients)
    }

    /// D was put in a folder whose record has not arrived (its link waits in the sync row). A tag edit there keeps that
    /// folder as a tag and as the pending primary, so it is still sent as D's folder, and D carries both tags once the
    /// folder arrives and the fetch resolves the link (review 2026-11-30: the edit used to replace the folder).
    @Test func aTagEditKeepsAFolderThatHasNotArrived() async throws {
        let (root, storeURL, _) = try copyV5Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
        let context = container.mainContext
        let s = store(context, root: root)
        let g = try s.createTag(name: "G")
        try s.addTag(g, toRecording: ID.recordingD)
        let d = try #require(try recordings(context)[ID.recordingD])
        #expect(d.tagIDSet == [ID.unresolvedFolder, g])
        #expect(d.folder == nil)
        let detector = ChangeDetector(store: s, clock: .frozen(Seeds.Dates.d))
        let row = try #require(try detector.stateRow(named: SyncRecordID(type: .recording, entityID: ID.recordingD).recordName))
        #expect(row.unresolvedLinks["folderID"] == ID.unresolvedFolder.uuidString)
        let fields = RecordProjector.fields(.recording(d), unresolved: row.unresolvedLinks)
        #expect(fields["folderID"] == .string(ID.unresolvedFolder.uuidString))
        #expect(fields["tagIDs"] == .strings([ID.unresolvedFolder.uuidString, g.uuidString]))   // the primary first
        // Removing G again leaves the folder's tag, never nothing.
        try s.removeTag(g, fromRecording: ID.recordingD)
        #expect(d.tagIDSet == [ID.unresolvedFolder] && d.folder == nil)
        try s.addTag(g, toRecording: ID.recordingD)

        context.insert(TranscribeKit.Tag(id: ID.unresolvedFolder, name: "Late", createdAt: V5FixtureWriter.date(day: 20, hour: 7, minute: 0)))
        let applier = RemoteApplier(store: s, detector: detector, clock: .frozen(Seeds.Dates.d), modelKey: nil)
        try applier.finishFetch(touchedProfiles: [])
        #expect(d.folder?.id == ID.unresolvedFolder)
        #expect(Set(d.tags.map(\.name)) == ["Late", "G"])
        #expect(row.unresolvedLinks.isEmpty)
    }

    // MARK: Older libraries

    @Test func v4ToV6ReadsFoldersAsTags() throws {
        let (root, storeURL, expected) = try MigrationV5Tests().copyV4Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let all = try container.mainContext.fetch(FetchDescriptor<Recording>())
            #expect(all.count == expected.counts.recordings && all.allSatisfy { $0.tagIDs == nil })
            let a = try #require(all.first { $0.id == V4FixtureWriter.ID.recordingA })
            #expect(a.tags.map(\.name) == ["Work"])
        }
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v6VersionHashes()))
    }

    @Test func v3ToV6ReadsFoldersAsTags() throws {
        let (root, storeURL, expected) = try MigrationV4Tests().copyV3Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let all = try container.mainContext.fetch(FetchDescriptor<Recording>())
            #expect(all.count == expected.counts.recordings && all.allSatisfy { $0.tagIDs == nil })
            let foldered = expected.recordings.filter { $0.folderID != nil }
            #expect(!foldered.isEmpty)
            for row in foldered {
                #expect(all.first { $0.id == row.id }?.tags.map(\.id) == [row.folderID!])
            }
        }
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v6VersionHashes()))
    }

    // MARK: Backup and marker

    @Test func backupOnceAndMarkerV6() throws {
        let (root, storeURL, _) = try copyV5Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let fixtureBytes = try Data(contentsOf: try V5FixtureWriter.fixtureDirectory.appendingPathComponent("Library.store"))
        // A device that ran V2 to V5 has their markers and backups next to the store: all must stay untouched.
        let leftAlone: [(String, Data)] = [
            ("Library.schema-v2", Data("2.0.0\n".utf8)), ("Library.pre-v2-backup.store", Data("old v1 backup".utf8)),
            ("Library.schema-v3", Data("3.0.0\n".utf8)), ("Library.pre-v3-backup.store", Data("old v2 backup".utf8)),
            ("Library.schema-v4", Data("4.0.0\n".utf8)), ("Library.pre-v4-backup.store", Data("old v3 backup".utf8)),
            ("Library.schema-v5", Data("5.0.0\n".utf8)), ("Library.pre-v5-backup.store", Data("old v4 backup".utf8)),
            ("Library.pre-v5-backup.store-wal", Data("old v4 wal".utf8)),
        ]
        for (name, bytes) in leftAlone { try bytes.write(to: root.appendingPathComponent(name)) }

        let backup = ModelContainerFactory.backupURL(storeURL: storeURL)
        let marker = ModelContainerFactory.markerURL(storeURL: storeURL)
        #expect(backup.lastPathComponent == "Library.pre-v6-backup.store" && marker.lastPathComponent == "Library.schema-v6")
        #expect(ModelContainerFactory.currentVersion == 6)
        #expect(!fm.fileExists(atPath: backup.path) && !fm.fileExists(atPath: marker.path))

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 5)
        }
        #expect(try Data(contentsOf: backup) == fixtureBytes)
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-wal").path))
        #expect(fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: storeURL, suffix: "-shm").path))
        // The backup is the V5 store as it was, still openable by a V5 build (0.3.8).
        #expect(try MigrationTests.versionHashes(at: backup) == (try V5FixtureWriter.v5VersionHashes()))
        #expect(try String(contentsOf: marker, encoding: .utf8) == "6.0.0\n")
        let backupAfterFirst = try Data(contentsOf: backup)

        // Opening again (now a V6 store) takes no new backup.
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 5)
        }
        #expect(try Data(contentsOf: backup) == backupAfterFirst)
        #expect(fm.fileExists(atPath: marker.path))
        for (name, bytes) in leftAlone { #expect(try Data(contentsOf: root.appendingPathComponent(name)) == bytes, "\(name)") }
    }

    @Test func freshInstallTakesNoBackup() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("v6-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        do { _ = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL) }
        #expect(try String(contentsOf: ModelContainerFactory.markerURL(storeURL: paths.storeURL), encoding: .utf8) == "6.0.0\n")
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL).path))
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL, suffix: "-wal").path))
        #expect(try MigrationTests.versionHashes(at: paths.storeURL) == (try Self.v6VersionHashes()))
    }

    // MARK: Manifest read with the current types

    /// The same rows `V5FixtureWriter.readManifest` reads with the V5 types, read through the current (V6) aliases.
    static func manifest(_ context: ModelContext) throws -> Manifest {
        let base = try MigrationV5Tests.manifest(context)
        let speakers = try context.fetch(FetchDescriptor<RecordingSpeaker>()).sorted { $0.id.uuidString < $1.id.uuidString }
        return Manifest(
            schemaVersion: "\(TranscribeSchemaV5.versionIdentifier)",
            modelKey: base.modelKey, counts: base.counts, stages: base.stages, profiles: base.profiles,
            samples: base.samples, negatives: base.negatives,
            speakers: speakers.map {
                .init(id: $0.id, recordingID: $0.recording?.id, key: $0.key, ordinal: $0.ordinal, colourSlot: $0.colourSlot,
                      label: $0.labelRaw, profileID: $0.profile?.id, suggestedProfileID: $0.suggestedProfileID,
                      rejectedProfileIDs: $0.rejectedProfileIDs, nameSnapshot: $0.nameSnapshot, cleanSeconds: $0.cleanSeconds,
                      totalSeconds: $0.totalSeconds, turnCount: $0.turnCount, matchScore: $0.matchScore, matchMargin: $0.matchMargin,
                      vector: $0.vectorData?.base64EncodedString(), embeddingModelKey: $0.embeddingModelKey,
                      vectorCoherence: $0.vectorCoherence, matchTrace: $0.matchTraceData?.base64EncodedString(),
                      captureSource: $0.captureSource)
            },
            recordings: base.recordings, folders: base.folders, syncRecords: base.syncRecords,
            syncAccounts: base.syncAccounts, groupLabels: base.groupLabels)
    }
}
