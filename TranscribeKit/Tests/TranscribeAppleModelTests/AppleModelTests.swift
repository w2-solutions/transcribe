import Foundation
import Testing
import TranscribeCore
import TranscribeAppleModel

/// The real on-device model, gated: `cd TranscribeKit && TRANSCRIBE_APPLE_MODEL=1 swift test --filter AppleModelTests`
/// on a Mac with Apple Intelligence on (`summaries-engine-status.md` "Testing"). Not part of the regular `swift test`. The
/// fixture is a synthetic 45-minute planning meeting of three fictional people. Each case prints what it measured,
/// for "Real-model runs".
@Suite("Apple model (gated)", .enabled(if: ProcessInfo.processInfo.environment["TRANSCRIBE_APPLE_MODEL"] == "1"),
       .serialized)
struct AppleModelTests {
    struct Fixture: Decodable {
        struct Turn: Decodable { let speaker: String; let text: String }
        let language: String?
        let durationSeconds: Int
        let turns: [Turn]
    }

    static func fixture() throws -> SummaryInput {
        let url = try #require(Bundle.module.url(forResource: "planning-meeting", withExtension: "json",
                                                 subdirectory: "Fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        return SummaryInput.make(turns: fixture.turns.map { ($0.speaker, $0.text) }, language: fixture.language)
    }

    static func generator() throws -> any TextGenerating {
        let provider = AppleLanguageProvider()
        let availability = provider.availability()
        print("AppleModelTests: availability \(availability)")
        #expect(availability == .available)
        return try provider.generator()
    }

    @Test func reportsContextAndVariant() throws {
        let info = try Self.generator().info
        print("AppleModelTests: model \(info.modelID), context \(info.contextSize), guided \(info.supportsGuidedGeneration)")
        #expect(info.kind == .apple)
        #expect(info.modelID.hasPrefix("apple."))
        #expect(info.contextSize >= 4_096)
        #expect(AppleLanguageProvider().supports(languageCode: "en"))
    }

    /// The chunker starts at 0.30 tokens per character and then uses the measured ratio × 1.05; a real ratio far from
    /// that would leave chunks half empty or make every first count go over.
    @Test func tokenCountRatioIsWithinTheEstimate() async throws {
        let generator = try Self.generator()
        let text = try Self.fixture().text
        let sample = String(text.prefix(6_000))
        let tokens = try await generator.countTokens(prompt: sample)
        let ratio = Double(tokens) / Double(sample.count)
        print("AppleModelTests: \(tokens) tokens for \(sample.count) characters, ratio \(ratio)")
        #expect(ratio > 0.1 && ratio <= TranscriptChunker.startRatio * 1.5)
        let instructions = try await generator.countTokens(instructions: SummaryPrompts.notesInstructions(language: "en"))
        print("AppleModelTests: notes instructions \(instructions) tokens")
        #expect(instructions > 0)
    }

    @Test(.timeLimit(.minutes(20))) func summarisesTheFixtureWithinContext() async throws {
        let generator = try Self.generator()
        let input = try Self.fixture()
        let clock = ContinuousClock()
        let start = clock.now
        let progress = ProgressLog()
        let outcome = try await ChunkedSummariser(generator: generator).run(input, seed: 0x2026_1203) {
            progress.add($0)
        }
        let elapsed = clock.now - start
        print("AppleModelTests: \(input.wordCount) words in \(elapsed), progress \(progress.steps)")
        switch outcome {
        case .ready(let draft, let method, let partial):
            print("AppleModelTests: ready, method \(method.rawValue), partial \(partial), title \(draft.title ?? "-")")
            print("AppleModelTests: overview \(draft.overview)")
            print("AppleModelTests: \(draft.keyPoints.count) points, \(draft.decisions.count) decisions, "
                  + "\(draft.actionItems.count) actions, owners \(draft.actionItems.compactMap(\.owner))")
            #expect(!draft.overview.isEmpty)
        case .declined(let reason, let method):
            Issue.record("declined: \(reason.rawValue), method \(method.rawValue)")
        }
    }
}

/// The progress steps of one run, for the printout.
final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ step: ChunkedSummariser.Progress) { lock.withLock { list.append("\(step)") } }
    var steps: String { lock.withLock { list.joined(separator: ", ") } }
}
