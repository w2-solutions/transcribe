import FluidAudio
import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFluid

// Dictation word boosting without models: the folder, the thresholds, the vocabulary handed to FluidAudio and the
// rescored text mapped back onto timed words. The model-backed tests are in DictationBoostingEngineTests.swift.

@Suite("Dictation boosting (no models)")
struct DictationBoostingTests {
    private func word(_ text: String, _ start: Double, _ end: Double) -> TimedWord {
        TimedWord(text: text, range: TimeRange(start: start, end: end))
    }

    @Test func theKeywordModelIsFoundOnlyInResourcesBundledKeywordModels() throws {
        #expect(DictationBoosting.bundledFolderName == "BundledKeywordModels")
        #expect(DictationBoosting.modelFolderName == "parakeet-ctc-110m-coreml")
        #expect(DictationBoosting.bundledModelsDirectory(in: .main) == nil, "the test runner ships no keyword model")
        let app = try TestAudio.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: app) }
        let bundle = try #require(Bundle(url: app))
        let folder = (bundle.resourceURL ?? bundle.bundleURL)
            .appendingPathComponent("BundledKeywordModels/parakeet-ctc-110m-coreml", isDirectory: true)
        #expect(DictationBoosting.bundledModelsDirectory(in: bundle) == nil)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(DictationBoosting.bundledModelsDirectory(in: bundle)?.standardizedFileURL == folder.standardizedFileURL)
    }

    @Test func thresholdsAreTheCautiousDictationPair() {
        #expect(DictationBoosting.thresholds == .init(cbw: 0, minSimilarity: 0.7))
    }

    @Test func eachTermGoesToFluidAudioWithItsAliases() {
        let context = DictationBoosting.context([
            VocabularyTerm(text: "Niamh", aliases: ["Neve", "Neave"]), VocabularyTerm(text: "TestFlight"),
        ])
        #expect(context.terms.map(\.text) == ["Niamh", "TestFlight"])
        #expect(context.terms.map(\.aliases) == [["Neve", "Neave"], nil])
    }

    @Test func aReplacedWordKeepsItsTimingAndTheOtherWordsAreUntouched() {
        let plain = [word("Karen", 0.2, 0.5), word("has", 0.6, 0.8), word("pushed", 0.9, 1.2), word("the", 1.3, 1.4),
                     word("fix.", 1.5, 1.9)]
        let words = DictationBoosting.words("Karan has pushed the fix.", aligningTo: plain)
        #expect(words.map(\.text) == ["Karan", "has", "pushed", "the", "fix."])
        #expect(words.map(\.range) == plain.map(\.range))
    }

    @Test func aRepeatedWordIsReplacedOnlyWhereTheRescorerReplacedIt() {
        let plain = [word("Karen", 0, 0.4), word("and", 0.5, 0.6), word("Karen", 0.7, 1.1)]
        let words = DictationBoosting.words("Karan and Karen", aligningTo: plain)
        #expect(words == [word("Karan", 0, 0.4), word("and", 0.5, 0.6), word("Karen", 0.7, 1.1)])
    }

    @Test func aTermStandingForSeveralWordsTakesTheirWholeSpan() {
        let plain = [word("ping", 0, 0.3), word("Test", 0.4, 0.6), word("Flight", 0.7, 1.0), word("now.", 1.1, 1.3)]
        let words = DictationBoosting.words("ping TestFlight now.", aligningTo: plain)
        #expect(words == [word("ping", 0, 0.3), word("TestFlight", 0.4, 1.0), word("now.", 1.1, 1.3)])
    }

    @Test func severalWordsStandingForOneShareItsSpanEvenly() {
        let plain = [word("open", 0, 0.25), word("testflight", 0.5, 1.5), word("now", 1.75, 2)]
        let words = DictationBoosting.words("open Test Flight now", aligningTo: plain)
        #expect(words == [word("open", 0, 0.25), word("Test", 0.5, 1), word("Flight", 1, 1.5), word("now", 1.75, 2)])
    }

    @Test func aWordWithNoPlainWordBehindItIsEmptyWhereThePreviousEnds() {
        let plain = [word("send", 0, 0.3), word("it", 0.4, 0.6)]
        #expect(DictationBoosting.words("send it now", aligningTo: plain) ==
                [word("send", 0, 0.3), word("it", 0.4, 0.6), word("now", 0.6, 0.6)])
        #expect(DictationBoosting.words("so send it", aligningTo: plain) ==
                [word("so", 0, 0), word("send", 0, 0.3), word("it", 0.4, 0.6)])
    }

    @Test func unchangedTextIsThePlainWords() {
        let plain = [word("Karen", 0, 0.4), word("sent", 0.5, 0.7), word("it.", 0.8, 1.0)]
        #expect(DictationBoosting.words("Karen sent it.", aligningTo: plain) == plain)
    }
}
