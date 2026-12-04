import Foundation
import os
import SwiftData

/// Opens `Sharing.store` (`SharingSchemaV1`): in memory for UI tests and tests, else `AppPaths.sharingStoreURL`.
/// Unlike `Library.store` there is no backup copy before an upgrade: everything in it is a cache or a copy that can be
/// fetched again. The store files are excluded from backups at every open (SQLite may make its `-wal` and `-shm`
/// again), and a marker `Sharing.schema-v1` is written beside the store once it is opened.
public enum SharingContainerFactory {
    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "sharing")

    static let currentVersion = 1
    static let markerName = "Sharing.schema-v\(currentVersion)"
    /// The configuration's name, apart from the library's.
    static let configurationName = "Sharing"

    @MainActor public static func make(inMemory: Bool, url: URL?) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SharingSchemaV1.self)
        let config: ModelConfiguration
        if inMemory || url == nil {
            config = ModelConfiguration(configurationName, schema: schema, isStoredInMemoryOnly: true,
                                        cloudKitDatabase: .none)
        } else {
            config = ModelConfiguration(configurationName, schema: schema, url: url!, cloudKitDatabase: .none)
        }
        let container = try ModelContainer(for: schema, migrationPlan: SharingMigrationPlan.self,
                                           configurations: [config])
        if !inMemory, let url {
            excludeFromBackup(storeURL: url)
            writeMarker(storeURL: url)
        }
        return container
    }

    static func markerURL(storeURL: URL) -> URL {
        storeURL.deletingLastPathComponent().appendingPathComponent(markerName, isDirectory: false)
    }

    /// The store and its `-wal` and `-shm`, whichever exist.
    static func storeFiles(storeURL: URL) -> [URL] {
        ["", "-wal", "-shm"].map { URL(fileURLWithPath: storeURL.path + $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func excludeFromBackup(storeURL: URL) {
        for file in storeFiles(storeURL: storeURL) {
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            do {
                try url.setResourceValues(values)
            } catch {
                log.error("Could not exclude \(file.lastPathComponent, privacy: .public) from backups: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func writeMarker(storeURL: URL) {
        let marker = markerURL(storeURL: storeURL)
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        do {
            try Data("\(currentVersion).0.0\n".utf8).write(to: marker, options: .atomic)
        } catch {
            log.error("Could not write the sharing store marker: \(error.localizedDescription, privacy: .public)")
        }
    }
}
