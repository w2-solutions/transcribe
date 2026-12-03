import FluidAudio
import Foundation
import Testing

/// `scripts/keyword-models.lock` pins the keyword model the Mac app alone ships in `BundledKeywordModels/`:
/// FluidAudio's Parakeet CTC 110M, which dictation's vocabulary boosting loads with `CtcModels.loadDirect(from:)`.
/// A FluidAudio bump fails these tests until the lock is regenerated with `./scripts/fetch-models.sh --update-lock`
/// (which rewrites both locks), and so does a FluidAudio whose CTC loader needs a file the lock does not ship.
@Suite("Keyword model lock")
struct KeywordModelsLockTests {
    static let lockURL = BundledModelsLockTests.repoRoot.appendingPathComponent("scripts/keyword-models.lock")
    /// Copied verbatim into the Mac app as `Contents/Resources/BundledKeywordModels`.
    static let bundledKeywordModels = BundledModelsLockTests.repoRoot
        .appendingPathComponent("BundledKeywordModels", isDirectory: true)
    static let repo = CtcModelVariant.ctc110m.repo
    /// `VocabularyBoostingSession` reads it from the folder `loadDirect` loaded from (`CtcTokenizer.load(from:)`).
    static let tokenizerFile = "tokenizer.json"

    @Test func lockPinsOneRepoAtOneRevision() throws {
        let lock = try BundledModelsLockTests.loadLock(at: Self.lockURL)
        #expect(lock.malformed.isEmpty, "malformed lines: \(lock.malformed)")
        #expect(!lock.rows.isEmpty)
        #expect(Set(lock.rows.map(\.folder)) == [Self.repo.folderName])
        #expect(lock.rows.allSatisfy { $0.repo == Self.repo.remotePath }, "every row comes from \(Self.repo.remotePath)")
        #expect(Set(lock.rows.map(\.revision)).count == 1, "pinned to one revision")
        if Self.repo.revision != "main" {
            #expect(lock.rows.allSatisfy { $0.revision == Self.repo.revision },
                    "rows must be at FluidAudio's pinned revision \(Self.repo.revision)")
        }
        for row in lock.rows {
            #expect(BundledModelsLockTests.isHex(row.revision, count: 40), "\(row.localPath): revision is a full commit")
            #expect(BundledModelsLockTests.isHex(row.sha256, count: 64), "\(row.localPath): sha256")
            #expect(row.localPath == "\(row.folder)/\(row.remotePath)")
            #expect(!row.localPath.split(separator: "/", omittingEmptySubsequences: false).contains { $0.isEmpty || $0.hasPrefix(".") },
                    "\(row.localPath): no hidden or empty path components")
        }
    }

    /// Exactly what boosting reads, and nothing else: the two compiled models and `vocab.json` that
    /// `CtcModels.loadDirect(from:)` loads, and the tokenizer.
    @Test func lockShipsExactlyWhatVocabularyBoostingReads() throws {
        let lock = try BundledModelsLockTests.loadLock(at: Self.lockURL)
        let topLevel = Set(lock.rows.compactMap { $0.localPath.split(separator: "/").dropFirst().first.map(String.init) })
        #expect(topLevel == ModelNames.CTC.requiredFiles.union([Self.tokenizerFile]))
        for model in ModelNames.CTC.requiredModels {
            #expect(lock.row("\(Self.repo.folderName)/\(model)/coremldata.bin") != nil, "\(model) is a compiled model")
        }
    }

    /// The speech lock's FluidAudio version is checked against `Package.resolved`; both locks come from one run.
    @Test func lockWasMadeForThisFluidAudio() throws {
        let keyword = try BundledModelsLockTests.loadLock(at: Self.lockURL)
        let speech = try BundledModelsLockTests.loadLock()
        #expect(keyword.metadata["fluidaudio"] != nil)
        #expect(keyword.metadata["fluidaudio"] == speech.metadata["fluidaudio"],
                "regenerate both locks after a FluidAudio bump: ./scripts/fetch-models.sh --update-lock")
    }

    @Test(.enabled(if: FileManager.default.fileExists(
        atPath: KeywordModelsLockTests.bundledKeywordModels.appendingPathComponent(KeywordModelsLockTests.repo.folderName).path),
        "Run ./scripts/fetch-models.sh to fill BundledKeywordModels/"))
    func fetchedFolderIsComplete() {
        let folder = Self.bundledKeywordModels.appendingPathComponent(Self.repo.folderName, isDirectory: true)
        #expect(CtcModels.modelsExist(at: folder))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(Self.tokenizerFile).path))
    }
}
