import FluidAudio
import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFluid

/// Dictation word boosting with the real models on the Mac host. Runs only when `TRANSCRIBE_MODELS_DIR` is a complete
/// `BundledModels` folder, `TRANSCRIBE_KEYWORD_MODELS_DIR` a complete parakeet-ctc-110m-coreml folder (nothing is
/// written into either), and the boost clips from `scripts/make-fixtures.sh` exist:
///
///   cd TranscribeKit && TRANSCRIBE_MODELS_DIR=$PWD/../BundledModels \
///     TRANSCRIBE_KEYWORD_MODELS_DIR=<parakeet-ctc-110m-coreml folder> swift test --filter DictationBoostingEngineTests
///
/// The clips are synthetic speech (`say`): they show the wiring and how the thresholds treat these two sentences,
/// not accuracy on real dictation. Timings and memory are logged, not asserted.
@Suite("Dictation boosting (gated)", .serialized,
       .enabled(if: BoostGate.isEnabled,
                "Set TRANSCRIBE_MODELS_DIR and TRANSCRIBE_KEYWORD_MODELS_DIR and run scripts/make-fixtures.sh"))
struct DictationBoostingEngineTests {
    static let karan = [VocabularyTerm(text: "Karan")]

    /// One engine for the suite: prepared once, with its keyword model loaded.
    static let shared = Task<FluidSpeechEngine, any Error> {
        let engine = FluidSpeechEngine(modelsRoot: BoostGate.modelsRoot,
                                       keywordModelsDirectory: BoostGate.keywordModelsDirectory)
        try await engine.prepareModels()
        let footprint = Memory.footprintMB()
        let clock = ContinuousClock()
        let start = clock.now
        guard await engine.awaitKeywordModels() else {
            throw EngineError.failed("The keyword model did not load from TRANSCRIBE_KEYWORD_MODELS_DIR")
        }
        log("keyword model ready \(clock.now - start) after the prepare; footprint \(footprint.rounded()) → \(Memory.footprintMB().rounded()) MB")
        return engine
    }

    static func log(_ message: String) { print("[DictationBoostingEngineTests] \(message)") }

    /// The plain and the boosted transcription of `clip`, each timed in the log.
    private func both(_ engine: FluidSpeechEngine, _ clip: URL,
                      vocabulary: [VocabularyTerm]) async throws -> (plain: [TimedWord], boosted: [TimedWord]) {
        let clock = ContinuousClock()
        let start = clock.now
        let plain = try await engine.transcribe(clip, language: .language("en")) { _ in }
        let middle = clock.now
        let boosted = try await engine.transcribe(clip, language: .language("en"), vocabulary: vocabulary) { _ in }
        Self.log("\(clip.lastPathComponent): plain \(middle - start) \"\(Self.text(plain))\"; boosted \(clock.now - middle) \"\(Self.text(boosted))\"")
        return (plain, boosted)
    }

    static func text(_ words: [TimedWord]) -> String { words.map(\.text).joined(separator: " ") }

    @Test func aMisheardTermIsPutRightAndTheWordsKeepTheirTimings() async throws {
        let engine = try await Self.shared.value
        let (plain, boosted) = try await both(engine, BoostGate.term, vocabulary: Self.karan)
        try #require(plain.first?.text == "Karen", "Parakeet must still mishear the clip, or this proves nothing")
        #expect(boosted.map(\.text) == ["Karan"] + plain.dropFirst().map(\.text))
        #expect(boosted.map(\.range) == plain.map(\.range))
    }

    @Test func aSoundAlikeThatWasSaidIsLeftAlone() async throws {
        let engine = try await Self.shared.value
        let (plain, boosted) = try await both(engine, BoostGate.control, vocabulary: Self.karan)
        try #require(plain.first?.text == "Karen")
        #expect(boosted == plain)
    }

    @Test func noTermsIsThePlainTranscription() async throws {
        let engine = try await Self.shared.value
        let (plain, boosted) = try await both(engine, BoostGate.term, vocabulary: [])
        #expect(boosted == plain)
    }

    @Test func theSessionIsBuiltAgainOnlyWhenTheWordListChanges() async throws {
        let engine = try await Self.shared.value
        let first = [VocabularyTerm(text: "Karan"), VocabularyTerm(text: "Niamh", aliases: ["Neve"])]
        let second = [VocabularyTerm(text: "Karan", aliases: ["Karen"])]
        var builds: [Int] = []
        for list in [first, first, second, first] {
            _ = try await engine.transcribe(BoostGate.control, language: .language("en"), vocabulary: list) { _ in }
            builds.append(await engine.boostingSessionBuilds)
        }
        let deltas = zip(builds, builds.dropFirst()).map { $1 - $0 }
        #expect(deltas == [0, 1, 1], "the same list reuses the session; each change builds one")
    }

    /// A keyword folder that does not load leaves dictation unboosted for the process.
    @Test func aKeywordModelThatFailsToLoadLeavesBoostingOff() async throws {
        let empty = try TestAudio.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: empty) }
        let engine = FluidSpeechEngine(modelsRoot: BoostGate.modelsRoot, keywordModelsDirectory: empty)
        try await engine.prepareModels()
        #expect(await engine.awaitKeywordModels() == false)
        let (plain, boosted) = try await both(engine, BoostGate.term, vocabulary: Self.karan)
        #expect(boosted == plain)
    }
}

/// The boosting suite's gate: `FluidGate`'s models variable, a complete keyword model folder and the two boost clips.
enum BoostGate {
    static var modelsRoot: URL {
        URL(fileURLWithPath: FluidGate.modelsDirectory ?? NSTemporaryDirectory(), isDirectory: true)
    }
    static var keywordModelsDirectory: URL? {
        ProcessInfo.processInfo.environment["TRANSCRIBE_KEYWORD_MODELS_DIR"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
        }
    }
    static let term = FluidGate.fixture("boost-term.wav")
    static let control = FluidGate.fixture("boost-control.wav")
    static var isEnabled: Bool {
        guard FluidGate.modelsDirectory != nil, let keyword = keywordModelsDirectory, CtcModels.modelsExist(at: keyword)
        else { return false }
        return [term, control].allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }
}
