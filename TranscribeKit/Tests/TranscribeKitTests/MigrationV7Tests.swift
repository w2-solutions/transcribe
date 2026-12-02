import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Schema V7 (the dictation word list) and the current version's own checks: the marker, a fresh install. An upgraded
/// library has no words and the one-off fetch of word records still to run (`dictationWordsReplayed` nil). Older
/// libraries reach V7 through `MigrationTests` and `MigrationV3Tests` to `MigrationV6Tests`.
@Suite("Store migration to V7")
@MainActor
struct MigrationV7Tests {
    /// The current schema's entity hashes.
    static func v7VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV7.self))
    }

    // MARK: Upgrade

    /// A library from before V7 opens with an empty word list and the replay marker unset: its change tokens came from
    /// a build without dictation words, so the one-off word fetch is still to run.
    @Test func anUpgradedLibraryHasNoWordsAndTheReplayStillToRun() throws {
        let (root, storeURL, _) = try MigrationV6Tests().copyV5Fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: storeURL)
            let context = container.mainContext
            let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
            #expect(account.engineState == V5FixtureWriter.engineState)
            #expect(account.dictationWordsReplayed == nil)
            #expect(try context.fetchCount(FetchDescriptor<DictationWord>()) == 0)
        }
        #expect(try MigrationTests.versionHashes(at: storeURL) == (try Self.v7VersionHashes()))
    }

    @Test func v7AddsTheWordEntityAndTheReplayMarker() throws {
        // The frozen V7 schema against the frozen V6 schema.
        let hashes = try Self.v7VersionHashes()
        let v6 = try MigrationV6Tests.v6VersionHashes()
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

    // MARK: Marker

    @Test func freshInstallTakesNoBackup() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("v7-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        #expect(ModelContainerFactory.currentVersion == 7)
        do { _ = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL) }
        #expect(try String(contentsOf: ModelContainerFactory.markerURL(storeURL: paths.storeURL), encoding: .utf8) == "7.0.0\n")
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL).path))
        #expect(!fm.fileExists(atPath: ModelContainerFactory.backupURL(storeURL: paths.storeURL, suffix: "-wal").path))
        #expect(try MigrationTests.versionHashes(at: paths.storeURL) == (try Self.v7VersionHashes()))
    }

    // MARK: The new model

    /// A word saved into an upgraded store reads back field for field, its aliases in learned order.
    @Test func dictationWordRoundTripsInAnUpgradedStore() throws {
        let (root, storeURL, _) = try MigrationV6Tests().copyV5Fixture()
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
}
