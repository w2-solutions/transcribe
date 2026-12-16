import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// `Sharing.store` (`SharingSchemaV1`, `sharing.md`): its own schema apart from the library's, on disk beside
/// `Library.store` with a marker, excluded from backups, and in memory for tests and UI tests; sharing's folders.
@Suite("Sharing: schema")
@MainActor
struct SharingSchemaTests {
    static let modelNames: Set<String> = ["OwnedZone", "OwnedCopy", "SharedDatabaseCursor", "SharedSender", "SharedCopy",
                                          "SharingInstall"]

    func tempRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("sharing-schema-\(UUID().uuidString)",
                                                                      isDirectory: true)
    }

    func excludedFromBackup(_ url: URL) throws -> Bool {
        try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
    }

    @Test func theSchemaIsV1WithItsSixModels() {
        #expect(SharingSchemaV1.versionIdentifier == Schema.Version(1, 0, 0))
        #expect(Set(Schema(versionedSchema: SharingSchemaV1.self).entities.map(\.name)) == Self.modelNames)
        #expect(SharingMigrationPlan.schemas.count == 1 && SharingMigrationPlan.stages.isEmpty)
        #expect(SharingContainerFactory.markerName == "Sharing.schema-v1")
    }

    /// The exclusion is structural: no sharing model is in the library's schema, and no library model in sharing's,
    /// so a copy can never be a `Recording` (voice matching, processing, `Library` sync and Claude access read those).
    @Test func noSharingModelIsInTheLibrarySchema() {
        let library = Set(Schema(versionedSchema: TranscribeSchemaV11.self).entities.map(\.name))
        let sharing = Set(Schema(versionedSchema: SharingSchemaV1.self).entities.map(\.name))
        #expect(library.isDisjoint(with: sharing))
        #expect(library.contains("Recording") && !sharing.contains("Recording"))
    }

    /// On disk: the store keeps its rows across opens, writes `Sharing.schema-v1` beside itself once, and its files
    /// are excluded from backups at every open (a restore must not bring back a withdrawn copy).
    @Test func anOnDiskStoreKeepsItsRowsWritesItsMarkerAndIsExcludedFromBackups() throws {
        let paths = AppPaths(root: tempRoot())
        try paths.prepare()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let url = paths.sharingStoreURL
        #expect(url.lastPathComponent == "Sharing.store" && url.deletingLastPathComponent() == paths.root)
        #expect(url != paths.storeURL)
        let salt: String
        do {
            let store = SharingStore(container: try SharingContainerFactory.make(inMemory: false, url: url),
                                     clock: .frozen(Date(timeIntervalSince1970: 1_764_000_000)))
            salt = try store.writerSalt()
            try store.updateSender(SharingScope(accountHash: "acct", environment: "Production"), ownerKey: "owner",
                                   zoneName: "Share-X") { $0.senderName = "Sam" }
            // Within the first session, after its writes: SQLite's `-wal` and `-shm` exist and are excluded too
            // (made when the store opened, before the exclusion ran), so a backup taken now holds no copy.
            for suffix in ["", "-wal", "-shm"] {
                let file = URL(fileURLWithPath: url.path + suffix)
                #expect(FileManager.default.fileExists(atPath: file.path), "\(file.lastPathComponent)")
                #expect((try? excludedFromBackup(file)) == true, "\(file.lastPathComponent)")
            }
        }
        let marker = SharingContainerFactory.markerURL(storeURL: url)
        #expect(try String(contentsOf: marker, encoding: .utf8) == "1.0.0\n")
        #expect(try excludedFromBackup(url))

        // A second open finds the rows, and every store file there is (again) excluded.
        let store = SharingStore(container: try SharingContainerFactory.make(inMemory: false, url: url), clock: .system)
        #expect(try store.writerSalt() == salt)
        #expect(try store.senders(SharingScope(accountHash: "acct", environment: "Production")).map(\.senderName) == ["Sam"])
        let files = SharingContainerFactory.storeFiles(storeURL: url)
        #expect(files.contains(url))
        for file in files { #expect(try excludedFromBackup(file), "\(file.lastPathComponent)") }
        // The library's store is a different file, untouched by this.
        #expect(!FileManager.default.fileExists(atPath: paths.storeURL.path))
    }

    /// Final review: a store that cannot be opened (junk bytes, as after a crash during a write with a full disk) is
    /// moved aside, never deleted, and a fresh one opens; `make` alone still throws on it.
    @Test func aDamagedStoreIsMovedAsideAndOpenedFresh() throws {
        let paths = AppPaths(root: tempRoot())
        try paths.prepare()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let url = paths.sharingStoreURL
        let junk = Data(repeating: 0x5A, count: 8192)
        try junk.write(to: url)
        #expect(throws: (any Error).self) { _ = try SharingContainerFactory.make(inMemory: false, url: url) }
        let opened = try #require(SharingContainerFactory.openOrReplace(inMemory: false, url: url))
        #expect(!opened.inMemoryOnly, "a fresh store on disk")
        let store = SharingStore(container: opened.container, clock: .system)
        try store.updateSender(SharingScope(accountHash: "acct", environment: "Production"), ownerKey: "owner",
                               zoneName: "Share-X") { $0.senderName = "Sam" }
        #expect(try store.senders(SharingScope(accountHash: "acct", environment: "Production")).count == 1)
        #expect(try Data(contentsOf: SharingContainerFactory.asideURL(url)) == junk, "moved aside, not deleted")
        #expect(try excludedFromBackup(url))
    }

    /// Final review: when even a fresh store cannot open (its folder is a file here), the store is kept in memory for
    /// the run (so the owner's coordinator exists and Remove iCloud Copy still deletes the share zones), it works, and
    /// nothing that is not a store file is moved.
    @Test func aStoreThatCannotOpenEvenFreshIsKeptInMemory() throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let notAFolder = root.appendingPathComponent("file")
        try Data("x".utf8).write(to: notAFolder)
        let url = notAFolder.appendingPathComponent("Sharing.store")
        #expect(throws: (any Error).self) { _ = try SharingContainerFactory.make(inMemory: false, url: url) }
        let opened = try #require(SharingContainerFactory.openOrReplace(inMemory: false, url: url))
        #expect(opened.inMemoryOnly)
        let store = SharingStore(container: opened.container, clock: .system)
        let scope = SharingScope(accountHash: "acct", environment: "Production")
        try store.updateSender(scope, ownerKey: "owner", zoneName: "Share-X") { $0.senderName = "Sam" }
        #expect(try store.senders(scope).count == 1)
        #expect(try Data(contentsOf: notAFolder) == Data("x".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["file"])
    }

    /// Final review: an app whose `Sharing.store` cannot open on disk at all (here a link to a place no file can be
    /// made) still has sharing, kept in memory, and Remove iCloud Copy deletes every share zone with the `Library`
    /// zone. Before, sharing was nil for the run and the share zones stayed readable by the people they were shared with.
    @Test func removeICloudCopyDeletesShareZonesWhenTheSharingStoreIsInMemory() async throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "sharing-in-memory-\(UUID().uuidString)"
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let paths = AppPaths(root: root)
        try FileManager.default.createSymbolicLink(atPath: paths.sharingStoreURL.path,
                                                   withDestinationPath: "/dev/null/Sharing.store")
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine], environment: [:])
        let cloud = FakeCloud()
        let library = FakeTransport(cloud: cloud, account: "account-1")
        let audio = AudioSyncDependencies(transfer: FakeAudioTransfer(cloud: cloud, transport: library),
                                          encoder: CopyAudioEncoder(), conditions: FakeDeviceConditions(),
                                          platform: .mac)
        let shares = FakeShareTransport(cloud: cloud, account: "account-1", installID: "in-memory")
        let app = try AppEnvironment(config: config,
                                     engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                     background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("in-memory"),
                                     seeder: nil, syncTransport: library, audio: audio, paths: paths,
                                     defaults: UserDefaults(suiteName: suite)!, shareTransport: shares)
        #expect(app.sharingInMemoryOnly && !app.sharingUnavailable)
        let sync = try #require(app.sync)
        #expect(app.sharingStore != nil && app.sharedWithMe != nil && sync.sharing != nil)
        #expect(!FileManager.default.fileExists(atPath: SharingContainerFactory.asideURL(paths.sharingStoreURL).path))

        await sync.enable()
        let zone = ShareZoneName.zoneName(personID: UUID())
        try await shares.ensureZone(zone)
        #expect(await cloud.shareZoneNames(owner: "account-1") == [zone])
        try await sync.disable(removeCloudCopy: true)
        #expect(await cloud.shareZoneNames(owner: "account-1").isEmpty, "the share zone went with the iCloud copy")
        #expect(await !cloud.zoneExists(account: "account-1"))
        #expect(!app.settings.syncEnabled)
    }

    /// Final review: an app whose `Sharing.store` is damaged still opens, with sharing on a fresh store, and a launch
    /// shows no error; the library is untouched.
    @Test func anAppWithADamagedSharingStoreStillOpens() async throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "sharing-damaged-\(UUID().uuidString)"
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let paths = AppPaths(root: root)
        try Data(repeating: 0x5A, count: 8192).write(to: paths.sharingStoreURL)
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine], environment: [:])
        let cloud = FakeCloud()
        let library = FakeTransport(cloud: cloud, account: "account-1")
        let audio = AudioSyncDependencies(transfer: FakeAudioTransfer(cloud: cloud, transport: library),
                                          encoder: CopyAudioEncoder(), conditions: FakeDeviceConditions(),
                                          platform: .mac)
        let app = try AppEnvironment(config: config,
                                     engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                     background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("damaged"),
                                     seeder: nil, syncTransport: library, audio: audio, paths: paths,
                                     defaults: UserDefaults(suiteName: suite)!,
                                     shareTransport: FakeShareTransport(cloud: cloud, account: "account-1",
                                                                        installID: "damaged"))
        #expect(app.sharingStore != nil && app.sharedWithMe != nil && !app.sharingUnavailable && !app.sharingInMemoryOnly)
        #expect(FileManager.default.fileExists(atPath: SharingContainerFactory.asideURL(paths.sharingStoreURL).path))
        #expect(try app.container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 0, "the library opened")
    }

    /// In memory (tests, UI tests): nothing is written, not even with a URL given.
    @Test func inMemoryWritesNothing() throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Sharing.store")
        let store = SharingStore(container: try SharingContainerFactory.make(inMemory: true, url: url), clock: .system)
        _ = try store.writerSalt()
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    /// `SharedAudio/` and the two scratch folders sit beside the library's, outside `Audio/`, all excluded from
    /// backups; the library's `prepare()` makes none of them; clearing scratch never touches `SharedAudio/`.
    @Test func sharingFoldersAreOutOfBackupsAndScratchClearsAlone() throws {
        let paths = AppPaths(root: tempRoot())
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.prepare()
        let fm = FileManager.default
        let dirs = [paths.sharedAudioDirectory, paths.sharedIncomingDirectory, paths.shareOutgoingDirectory]
        #expect(dirs.map(\.lastPathComponent) == ["SharedAudio", "SharedIncoming", "ShareOutgoing"])
        for dir in dirs {
            #expect(!fm.fileExists(atPath: dir.path))
            #expect(dir.deletingLastPathComponent() == paths.root)
        }
        try paths.prepareSharing()
        for dir in dirs { #expect(try excludedFromBackup(dir), "\(dir.lastPathComponent)") }

        let kept = paths.sharedAudioURL(fileName: "\(UUID().uuidString).m4a")
        #expect(kept.deletingLastPathComponent() == paths.sharedAudioDirectory)
        let scratch = [paths.sharedIncomingDirectory.appendingPathComponent("a.m4a.part"),
                       paths.shareOutgoingDirectory.appendingPathComponent("b.m4a")]
        let library = paths.audioURL(fileName: "c.wav")
        for file in [kept, library] + scratch { try Data("x".utf8).write(to: file) }
        paths.clearSharingScratch()
        for file in scratch { #expect(!fm.fileExists(atPath: file.path)) }
        #expect(fm.fileExists(atPath: kept.path) && fm.fileExists(atPath: library.path))
        for dir in dirs { #expect(fm.fileExists(atPath: dir.path)) }
    }
}
