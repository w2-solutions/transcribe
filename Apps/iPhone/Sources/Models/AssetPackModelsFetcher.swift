import BackgroundAssets
import Foundation
import os
import System
import TranscribeCore
import TranscribeFluid

/// Prototype (2026-11-30): the speech models as an Apple-hosted asset pack instead of files in the app bundle, so a
/// TestFlight or App Store update of the app does not download their 671 MB again (see
/// `.claude/rules/iphone-models-pack.md`).
///
/// A build made with `TRANSCRIBE_MODELS=pack` has no `BundledModels` folder and names its pack in Info.plist
/// (`TranscribeModelsPack`, e.g. "SpeechModels-1a2b3c4d": the id ends in a hash of the model files in
/// `scripts/models.lock`, so a build only ever loads the files it was built against). The pack holds one folder of
/// the same name with the three model folders inside, as in `BundledModels/`.
///
/// The system downloads the pack with the app's first install (download policy "essential"). This type is the
/// catch-all for when that did not happen: an update from a build that had the models inside, a pack with new
/// models, or an install whose download failed. Once the pack is on the device nothing here uses the network.
nonisolated struct AssetPackModelsFetcher: SpeechModelsFetcher {
    /// The asset pack's id, which is also the folder inside it that holds the models.
    let packID: String

    /// Info.plist: the pack this build loads its models from; empty or missing when they ship in the app.
    static let infoKey = "TranscribeModelsPack"

    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "models")

    /// The fetcher for this build, or nil when its models are in the app bundle.
    static func forThisBuild(_ bundle: Bundle = .main) -> AssetPackModelsFetcher? {
        guard let id = bundle.object(forInfoDictionaryKey: infoKey) as? String, !id.isEmpty else { return nil }
        return AssetPackModelsFetcher(packID: id)
    }

    func fetch(onProgress: @escaping @Sendable (Double?) -> Void) async throws -> URL {
        let manager = AssetPackManager.shared
        // On the device already (the usual case): no network, no progress.
        if manager.assetPackIsAvailableLocally(withID: packID), let root = installedRoot(manager) {
            return root
        }
        Self.log.notice("Speech models pack \(packID, privacy: .public) is not on this device; downloading")
        onProgress(nil)
        do {
            guard let pack = try await manager.manifest.assetPack(withID: packID) else {
                Self.log.error("The store offers no asset pack \(packID, privacy: .public) to this build")
                throw SpeechModelsFetchError.notOffered
            }
            let id = packID
            let watcher = Task {
                for await update in manager.statusUpdates(forAssetPackWithID: id) {
                    if case .downloading(_, let progress) = update { onProgress(progress.fractionCompleted) }
                }
            }
            defer { watcher.cancel() }
            try await manager.ensureLocalAvailability(of: pack)
        } catch let error as SpeechModelsFetchError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Self.log.error("Downloading the speech models pack failed: \(String(describing: error), privacy: .public)")
            throw SpeechModelsFetchError.downloadFailed
        }
        guard let root = installedRoot(manager) else {
            Self.log.error("Speech models pack \(packID, privacy: .public) downloaded but its files are incomplete")
            throw SpeechModelsFetchError.incomplete
        }
        Self.log.notice("Speech models pack \(packID, privacy: .public) is on this device")
        return root
    }

    /// The pack's models folder when every model file is there. The URL is only good for this process (Background
    /// Assets says not to keep it), which is how the engine uses it.
    private func installedRoot(_ manager: AssetPackManager) -> URL? {
        guard let url = try? manager.url(for: FilePath(packID)) else { return nil }
        return FluidModelPaths(root: url).allInstalled ? url : nil
    }
}
