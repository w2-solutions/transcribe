import Foundation

/// A copy of fetched speech models in a folder of the app's own that stays the same from launch to launch
/// (prototype, 2026-11-30; `.claude/rules/iphone-models-pack.md`).
///
/// Why: loaded straight from an asset pack's folder, the models were compiled for the Neural Engine again on every
/// launch (28.5 s on an iPhone 15, where a build with the models in its bundle relaunches in about a second).
/// Background Assets only promises that folder for the life of one process. This is the experiment that tests
/// whether a folder with a lasting path makes relaunches warm again. It does nothing about the setup after an
/// install or update, which iOS always runs cold wherever the files are.
///
/// Layout: `<base>/<id>/` holds the three model folders, as `BundledModels/` does; `id` is the asset pack's id, so
/// new models get a new folder. `adopt` copies with `FileManager.copyItem`, which on APFS makes copy-on-write
/// clones when source and destination are on one volume: no second 671 MB on disk, and it takes milliseconds. On
/// another volume it would be a real copy.
///
/// `base` belongs in the caches folder: never backed up, and if the system clears it the next launch adopts the
/// models again from the pack.
public struct StableModelsFolder: Sendable {
    public let base: URL
    public let id: String
    private let isComplete: @Sendable (URL) -> Bool

    /// `isComplete` says whether a folder holds every model file (tests replace it).
    public init(base: URL, id: String,
                isComplete: @escaping @Sendable (URL) -> Bool = { FluidModelPaths(root: $0).allInstalled }) {
        self.base = base
        self.id = id
        self.isComplete = isComplete
    }

    /// `<caches>/SpeechModels`.
    public static func defaultBase(fileManager: FileManager = .default) -> URL {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return caches.appendingPathComponent("SpeechModels", isDirectory: true)
    }

    /// Where this id's models live.
    public var url: URL { base.appendingPathComponent(id, isDirectory: true) }

    /// The folder when every model file is in it, else nil.
    public func installed() -> URL? {
        isComplete(url) ? url : nil
    }

    /// Copies `source` (a complete models root) into place and returns the folder. The copy is made beside its
    /// final place and moved in one step, so a launch never sees half of it; anything left by an interrupted copy
    /// and every other id's folder is removed. Throws when `source` is incomplete or the copy fails.
    @discardableResult
    public func adopt(from source: URL, fileManager: FileManager = .default) throws -> URL {
        if let existing = installed() { return existing }
        guard isComplete(source) else { throw CocoaError(.fileReadCorruptFile) }
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
        // Everything else in the base is an older id's models or the rest of an interrupted copy.
        for item in (try? fileManager.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] {
            try? fileManager.removeItem(at: item)
        }
        let staging = base.appendingPathComponent(".incoming-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.copyItem(at: source, to: staging)
            try fileManager.moveItem(at: staging, to: url)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
        guard isComplete(url) else {
            try? fileManager.removeItem(at: url)
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }
}
