import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Writes `Fixtures/V11Library`: a store made by the V11 schema (0.11.0 and 0.12.0), committed so that later schema
/// versions can prove they open a V11 library without losing anything. It is `Fixtures/V10Library` opened under V11
/// (through `PlanToV11`, the migration plan as it stood before V12) plus one V11 field, Karan's local-only
/// `contactIdentifier` (a link made on the iPhone before V12): the field V12's fingerprints sit beside. Nothing synced is
/// written, so the V10 fixture's agreed base hashes stay the hashes a V11 build agreed (V11's added fields are all nil,
/// and nil added fields hash as missing), and `manifest.json` is the V10 manifest unchanged plus the contact link.
///
/// The writer runs only when `TRANSCRIBE_WRITE_V11_FIXTURE` names a folder:
///
///     cd TranscribeKit && TRANSCRIBE_WRITE_V11_FIXTURE=$PWD/Tests/TranscribeKitTests/Fixtures/V11Library \
///         swift test --filter V11FixtureWriter
///
/// It names every model as `TranscribeSchemaV11.X`, so it keeps writing a true V11 store after the aliases move on.
@Suite("V11 fixture writer")
@MainActor
struct V11FixtureWriter {
    nonisolated static let envKey = "TRANSCRIBE_WRITE_V11_FIXTURE"
    nonisolated static var outputFolder: String? {
        ProcessInfo.processInfo.environment[envKey].flatMap { $0.isEmpty ? nil : $0 }
    }

    typealias ID = V9FixtureWriter.ID

    /// Karan's contact on the device that wrote the fixture (an iPhone-style `CNContact.identifier`).
    static let karanContact = "410FE041-5C4E-48DA-B4DE-04C15EA3DBAC"

    /// The migration plan up to V11, as builds 0.11.0 and 0.12.0 had it.
    enum PlanToV11: SchemaMigrationPlan {
        static var schemas: [any VersionedSchema.Type] { Array(TranscribeMigrationPlan.schemas.prefix(11)) }
        static var stages: [MigrationStage] { Array(TranscribeMigrationPlan.stages.prefix(10)) }
    }

    struct Manifest: Codable, Equatable {
        var v10: V10FixtureWriter.Manifest
        /// V11: each voice's local contact identifier, by `id.uuidString` (voices without one left out).
        var contactIdentifiers: [String: String]
    }

    static var expectedContacts: [String: String] { [ID.karan.uuidString: karanContact] }

    // MARK: Writer (gated)

    @Test(.enabled(if: V11FixtureWriter.outputFolder != nil, "set TRANSCRIBE_WRITE_V11_FIXTURE to a folder to write the fixture"))
    func writeV11Fixture() throws {
        let fm = FileManager.default
        let output = URL(fileURLWithPath: try #require(Self.outputFolder), isDirectory: true)
        let work = fm.temporaryDirectory.appendingPathComponent("v11-fixture-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let source = try V10FixtureWriter.fixtureDirectory
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: work.appendingPathComponent(name))
        }
        let v10 = try V4FixtureWriter.decoder.decode(V10FixtureWriter.Manifest.self,
                                                     from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        let storeURL = work.appendingPathComponent("Library.store")

        try autoreleasepool {
            let container = try Self.v11Container(at: storeURL)
            let context = container.mainContext
            let karan = try #require(try context.fetch(FetchDescriptor<TranscribeSchemaV11.VoiceProfile>()).first { $0.id == ID.karan })
            karan.contactIdentifier = Self.karanContact
            try context.save()
        }
        let contacts = try autoreleasepool { try Self.readContacts(at: storeURL) }
        let manifest = Manifest(v10: v10, contactIdentifiers: contacts)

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

        #expect(manifest.contactIdentifiers == Self.expectedContacts)
        #expect(try MigrationTests.versionHashes(at: output.appendingPathComponent("Library.store")) == (try MigrationV11Tests.v11VersionHashes()))
    }

    // MARK: Committed fixture check (always runs, except while the writer is replacing it)

    @Test(.enabled(if: V11FixtureWriter.outputFolder == nil))
    func committedFixtureIsV11() throws {
        let fm = FileManager.default
        let source = try Self.fixtureDirectory
        let manifest = try Self.manifest()
        let root = fm.temporaryDirectory.appendingPathComponent("v11-fixture-check-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let storeURL = root.appendingPathComponent("Library.store")
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try MigrationV11Tests.v11VersionHashes()))
        #expect(manifest.contactIdentifiers == Self.expectedContacts)
        #expect(try autoreleasepool { try Self.readContacts(at: storeURL) } == Self.expectedContacts)
        // The V10 content as the V10 fixture's manifest says.
        let v10 = try V4FixtureWriter.decoder.decode(V10FixtureWriter.Manifest.self,
                                                     from: Data(contentsOf: V10FixtureWriter.fixtureDirectory.appendingPathComponent("manifest.json")))
        #expect(manifest.v10 == v10)
    }

    static var fixtureDirectory: URL {
        get throws { try #require(Bundle.module.url(forResource: "V11Library", withExtension: nil, subdirectory: "Fixtures")) }
    }

    static func manifest() throws -> Manifest {
        try V4FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: fixtureDirectory.appendingPathComponent("manifest.json")))
    }

    // MARK: V11 types

    static func v11Container(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TranscribeSchemaV11.self)
        return try ModelContainer(for: schema, migrationPlan: PlanToV11.self,
                                  configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
    }

    static func readContacts(at url: URL) throws -> [String: String] {
        let container = try v11Container(at: url)
        var out: [String: String] = [:]
        for p in try container.mainContext.fetch(FetchDescriptor<TranscribeSchemaV11.VoiceProfile>()) {
            if let c = p.contactIdentifier { out[p.id.uuidString] = c }
        }
        return out
    }
}
