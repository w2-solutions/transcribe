import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Writes `Fixtures/V12Library`: a store made by the V12 schema (0.13.0, contact links that sync), committed so that
/// later schema versions can prove they open a V12 library without losing anything. It is `Fixtures/V11Library` opened
/// under V12 (through `PlanToV12`, the migration plan as it stood before V13) plus one V12 field, Karan's synced
/// `contactKeys`, written as a V12 build that had already sent them would hold them: his `vp.` row's base hashes gain the
/// `contact` group's hash, so the fixture still has nothing new to send. `manifest.json` is the V11 manifest unchanged
/// plus the fingerprints.
///
/// The writer runs only when `TRANSCRIBE_WRITE_V12_FIXTURE` names a folder:
///
///     cd TranscribeKit && TRANSCRIBE_WRITE_V12_FIXTURE=$PWD/Tests/TranscribeKitTests/Fixtures/V12Library \
///         swift test --filter V12FixtureWriter
///
/// It names every model as `TranscribeSchemaV12.X`, so it keeps writing a true V12 store after the aliases move on.
@Suite("V12 fixture writer")
@MainActor
struct V12FixtureWriter {
    nonisolated static let envKey = "TRANSCRIBE_WRITE_V12_FIXTURE"
    nonisolated static var outputFolder: String? {
        ProcessInfo.processInfo.environment[envKey].flatMap { $0.isEmpty ? nil : $0 }
    }

    typealias ID = V9FixtureWriter.ID

    /// Karan's fingerprints: the first canvas contact's, as `ContactKeys` makes them.
    static var karanKeys: [String] { ContactKeys.make(FakeContacts.canvasPeople[0]) }

    /// The migration plan up to V12, as build 0.13.0 has it.
    enum PlanToV12: SchemaMigrationPlan {
        static var schemas: [any VersionedSchema.Type] { Array(TranscribeMigrationPlan.schemas.prefix(12)) }
        static var stages: [MigrationStage] { Array(TranscribeMigrationPlan.stages.prefix(11)) }
    }

    struct Manifest: Codable, Equatable {
        var v11: V11FixtureWriter.Manifest
        /// V12: each voice's contact fingerprints, by `id.uuidString` (voices without any left out).
        var contactKeys: [String: [String]]
    }

    static var expectedKeys: [String: [String]] { [ID.karan.uuidString: karanKeys] }

    /// What `MigrationV11Tests.manifest` reads from the V12 fixture: the V11 manifest, with the one sync row the writer
    /// changed (Karan's, whose base hashes gained the `contact` group's hash).
    static func expectedV10(_ manifest: Manifest) throws -> V10FixtureWriter.Manifest {
        var expected = manifest.v11.v10
        let name = SyncRecordID(type: .profile, entityID: ID.karan).recordName
        let i = try #require(expected.v9.base.syncRecords.firstIndex { $0.recordName == name })
        var base = try JSONDecoder().decode([String: String].self, from: Data(expected.v9.base.syncRecords[i].baseHashesJSON.utf8))
        base[SyncSchema.Group.contact] = SyncSchema.hashes(["contactKeys": .strings(karanKeys)], type: .profile)[SyncSchema.Group.contact]
        expected.v9.base.syncRecords[i].baseHashesJSON = String(decoding: SyncSchema.sortedJSON(base), as: UTF8.self)
        return expected
    }

    /// The frozen V12 schema's entity hashes.
    static func v12VersionHashes() throws -> [String: Data] { try MigrationV12Tests.v12VersionHashes() }

    // MARK: Writer (gated)

    @Test(.enabled(if: V12FixtureWriter.outputFolder != nil, "set TRANSCRIBE_WRITE_V12_FIXTURE to a folder to write the fixture"))
    func writeV12Fixture() throws {
        let fm = FileManager.default
        let output = URL(fileURLWithPath: try #require(Self.outputFolder), isDirectory: true)
        let work = fm.temporaryDirectory.appendingPathComponent("v12-fixture-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let source = try V11FixtureWriter.fixtureDirectory
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: work.appendingPathComponent(name))
        }
        let v11 = try V11FixtureWriter.manifest()
        let storeURL = work.appendingPathComponent("Library.store")

        try autoreleasepool {
            let container = try Self.v12Container(at: storeURL)
            let context = container.mainContext
            let karan = try #require(try context.fetch(FetchDescriptor<TranscribeSchemaV12.VoiceProfile>()).first { $0.id == ID.karan })
            karan.contactKeys = Self.karanKeys
            // As sent: the row's base gains the `contact` group's hash, so nothing is pending.
            let name = SyncRecordID(type: .profile, entityID: ID.karan).recordName
            let row = try #require(try context.fetch(FetchDescriptor<TranscribeSchemaV12.SyncRecordState>()).first { $0.recordName == name })
            var base = (try? JSONDecoder().decode([String: String].self, from: row.baseHashesJSON)) ?? [:]
            let hashes = SyncSchema.hashes(["contactKeys": .strings(Self.karanKeys)], type: .profile)
            base[SyncSchema.Group.contact] = try #require(hashes[SyncSchema.Group.contact])
            row.baseHashesJSON = SyncSchema.sortedJSON(base)
            try context.save()
        }
        let keys = try autoreleasepool { try Self.readKeys(at: storeURL) }
        let manifest = Manifest(v11: v11, contactKeys: keys)

        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: output.path) where name.hasPrefix("Library.store") || name == "manifest.json" {
            try fm.removeItem(at: output.appendingPathComponent(name))
        }
        for name in try fm.contentsOfDirectory(atPath: work.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: work.appendingPathComponent(name), to: output.appendingPathComponent(name))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(to: output.appendingPathComponent("manifest.json"), options: .atomic)

        #expect(manifest.contactKeys == Self.expectedKeys)
        #expect(try MigrationTests.versionHashes(at: output.appendingPathComponent("Library.store")) == (try Self.v12VersionHashes()))
    }

    // MARK: Committed fixture check (always runs, except while the writer is replacing it)

    @Test(.enabled(if: V12FixtureWriter.outputFolder == nil))
    func committedFixtureIsV12() throws {
        let fm = FileManager.default
        let source = try Self.fixtureDirectory
        let manifest = try Self.manifest()
        let root = fm.temporaryDirectory.appendingPathComponent("v12-fixture-check-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let storeURL = root.appendingPathComponent("Library.store")
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v12VersionHashes()))
        #expect(manifest.contactKeys == Self.expectedKeys)
        #expect(try autoreleasepool { try Self.readKeys(at: storeURL) } == Self.expectedKeys)
        #expect(manifest.v11 == (try V11FixtureWriter.manifest()))
    }

    static var fixtureDirectory: URL {
        get throws { try #require(Bundle.module.url(forResource: "V12Library", withExtension: nil, subdirectory: "Fixtures")) }
    }

    static func manifest() throws -> Manifest {
        try V4FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: fixtureDirectory.appendingPathComponent("manifest.json")))
    }

    // MARK: V12 types

    static func v12Container(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TranscribeSchemaV12.self)
        return try ModelContainer(for: schema, migrationPlan: PlanToV12.self,
                                  configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
    }

    static func readKeys(at url: URL) throws -> [String: [String]] {
        let container = try v12Container(at: url)
        var out: [String: [String]] = [:]
        for p in try container.mainContext.fetch(FetchDescriptor<TranscribeSchemaV12.VoiceProfile>()) {
            if let k = p.contactKeys { out[p.id.uuidString] = k }
        }
        return out
    }
}
