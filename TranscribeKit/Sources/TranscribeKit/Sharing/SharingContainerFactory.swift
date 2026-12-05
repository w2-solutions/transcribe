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

    /// What `openOrReplace` opened.
    public struct Opened {
        public let container: ModelContainer
        /// True when neither the store nor a fresh one would open on disk, so this run keeps sharing's state in memory
        /// only (forgotten at quit, fetched again at the next launch).
        public let inMemoryOnly: Bool
    }

    /// The app's open (final review): `make`, and when that throws (a damaged file after a crash with a full disk, a
    /// store from a later build after going back to an older one), the store and its `-wal` and `-shm` are moved aside
    /// (`<file>.aside`, replacing an older aside copy; never deleted) and a fresh store is opened once, since
    /// everything in it can be fetched again (the next launch clean-up frees the shared audio no copy names, and both
    /// coordinators fetch from nil). When that fails too (a full disk, a folder that cannot be written), the store is
    /// opened in memory for the run, so sharing still runs, and above all Remove iCloud Copy still deletes every share
    /// zone (a run without the owner's coordinator would leave them readable; final review). Nil only when even an
    /// in-memory store will not open. Logs the error's type and code only (never a path).
    @MainActor public static func openOrReplace(inMemory: Bool, url: URL?) -> Opened? {
        do {
            return Opened(container: try make(inMemory: inMemory, url: url), inMemoryOnly: inMemory || url == nil)
        } catch {
            log.error("Could not open the sharing store: \(String(describing: type(of: error)), privacy: .public) \((error as NSError).code, privacy: .public)")
        }
        if !inMemory, let url {
            moveAside(storeURL: url)
            do {
                let container = try make(inMemory: false, url: url)
                log.notice("The sharing store was moved aside and opened fresh: its copies are fetched again")
                return Opened(container: container, inMemoryOnly: false)
            } catch {
                log.error("Could not open a fresh sharing store either: \(String(describing: type(of: error)), privacy: .public) \((error as NSError).code, privacy: .public). Keeping it in memory for this run")
            }
        }
        do {
            return Opened(container: try make(inMemory: true, url: nil), inMemoryOnly: true)
        } catch {
            log.error("Could not open the sharing store even in memory: \(String(describing: type(of: error)), privacy: .public) \((error as NSError).code, privacy: .public). Sharing is off for this run")
            return nil
        }
    }

    /// Where a store file is moved aside.
    static func asideURL(_ file: URL) -> URL { URL(fileURLWithPath: file.path + ".aside") }

    /// Moves the store and its `-wal` and `-shm` aside, replacing older aside copies.
    static func moveAside(storeURL: URL) {
        let fm = FileManager.default
        for file in storeFiles(storeURL: storeURL) {
            let aside = asideURL(file)
            try? fm.removeItem(at: aside)
            do {
                try fm.moveItem(at: file, to: aside)
            } catch {
                log.error("Could not move \(file.lastPathComponent, privacy: .public) aside: \(String(describing: type(of: error)), privacy: .public) \((error as NSError).code, privacy: .public)")
            }
        }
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
