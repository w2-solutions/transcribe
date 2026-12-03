import Foundation
import Synchronization
import Testing
import TranscribeCore
import TranscribeFakes

/// The scripted language fakes behave as the engine tests (M08 on) rely on.
@Suite struct LanguageFakesTests {
    static func request(_ purpose: GenerationPurpose = .notes, prompt: String = "Karan: the quote comes on Friday.",
                        maxResponseTokens: Int? = 300) -> GenerationRequest {
        GenerationRequest(purpose: purpose, instructions: "Write notes.", prompt: prompt,
                          maxResponseTokens: maxResponseTokens)
    }

    @Test func oneTokenPerFourCharactersRoundedUp() async throws {
        let g = ScriptedTextGenerator(contextSize: 8192)
        #expect(g.info.contextSize == 8192)
        #expect(g.info.kind == .fake)
        #expect(try await g.countTokens(prompt: "") == 0)
        #expect(try await g.countTokens(prompt: "abcd") == 1)
        #expect(try await g.countTokens(prompt: "abcde") == 2)
        #expect(try await g.countTokens(instructions: String(repeating: "x", count: 4_001)) == 1_001)
        #expect(await g.countedPrompts == ["", "abcd", "abcde"])
        #expect(await g.countedInstructions.count == 1)
    }

    @Test func queuedRepliesComeFirstThenTheResponder() async throws {
        let g = ScriptedTextGenerator(responder: { _ in .text("from the responder") })
        await g.enqueue(.text("first"), .fail(.refusal))
        #expect(try await g.generate(Self.request(), guard: .standard).text == "first")
        await #expect(throws: LanguageError.refusal) { try await g.generate(Self.request(), guard: .standard) }
        #expect(try await g.generate(Self.request(), guard: .standard).text == "from the responder")
        #expect(await g.requests.count == 3)
        #expect(await g.maxInFlight == 1)
    }

    @Test func aLoopIsCutByTheCallersGuard() async throws {
        let loop = Array(repeating: "The supplier quote comes on Friday, Karan said.", count: 12)
            .joined(separator: " ")
        let g = ScriptedTextGenerator(wordsPerSnapshot: 3, responder: { _ in .text(loop) })
        let result = try await g.generate(Self.request(), guard: .standard)
        #expect(result == GenerationResult(text: "The supplier quote comes on Friday, Karan said.", repetition: .sentence))
        let delivered = try #require(await g.snapshotsDelivered.first)
        let total = ScriptedTextGenerator.snapshots(of: loop, wordsPerSnapshot: 3).count
        #expect(delivered < total)
        // With the guard off the whole text comes back.
        let whole = try await g.generate(Self.request(), guard: .off)
        #expect(whole == GenerationResult(text: loop))
    }

    @Test func snapshotsGrowByWordsAndEndWithTheText() {
        let s = ScriptedTextGenerator.snapshots(of: "one two three four five", wordsPerSnapshot: 2)
        #expect(s == ["one two", "one two three four", "one two three four five"])
    }

    @Test func draftsNeedGuidedGeneration() async throws {
        let plain = ScriptedTextGenerator(supportsGuidedGeneration: false)
        await #expect(throws: LanguageError.unsupportedCapability) { try await plain.generateDraft(Self.request(.draft)) }
        let guided = ScriptedTextGenerator()
        let draft = try await guided.generateDraft(Self.request(.draft))
        #expect(draft.title == "Conversation summary")
        #expect(!draft.isEmpty)
        await guided.enqueue(.text("not a draft"))
        await #expect(throws: LanguageError.decoding) { try await guided.generateDraft(Self.request(.draft)) }
    }

    @Test func theContextIsEnforced() async throws {
        let g = ScriptedTextGenerator(contextSize: 100)
        let prompt = String(repeating: "x", count: 300)   // 75 tokens + 3 instructions + 30 response = 108
        await #expect(throws: LanguageError.contextExceeded(limit: 100, used: 108)) {
            try await g.generate(Self.request(prompt: prompt, maxResponseTokens: 30), guard: .standard)
        }
        _ = try await g.generate(Self.request(prompt: prompt, maxResponseTokens: 20), guard: .standard)
    }

    @Test func aHeldCallEndsOnlyWhenCancelled() async throws {
        let g = ScriptedTextGenerator(responder: { _ in .hold })
        let task = Task { try await g.generate(Self.request(), guard: .standard) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: LanguageError.cancelled) { try await task.value }
    }

    @Test func theProviderReportsAvailabilityChangesOnce() throws {
        let p = FakeLanguageProvider(availability: .unavailable(.modelNotReady))
        let changes = ChangeCount()
        p.setOnAvailabilityChange { changes.bump() }
        #expect(throws: LanguageError.unavailable(.modelNotReady)) { _ = try p.generator() }
        #expect(throws: LanguageError.unavailable(.modelNotReady)) { _ = try p.chatSession(instructions: "", toolbox: nil) }
        p.setAvailability(.available)
        p.setAvailability(.available)
        #expect(changes.value == 1)
        #expect((try p.generator() as? ScriptedTextGenerator) === p.textGenerator)
        #expect(p.generatorCalls == 1)
        p.setSupportedLanguages(["en", "fr"])
        #expect(p.supports(languageCode: "en-AU") && p.supports(languageCode: "FR"))
        #expect(!p.supports(languageCode: "de"))
    }

    @Test(arguments: FakeLanguageProvider.Behaviour.allCases)
    func behavioursMatchTheLaunchHook(_ behaviour: FakeLanguageProvider.Behaviour) async throws {
        let p = FakeLanguageProvider(behaviour: behaviour)
        switch behaviour {
        case .ineligible: #expect(p.availability() == .unavailable(.deviceNotEligible))
        case .notEnabled: #expect(p.availability() == .unavailable(.appleIntelligenceOff))
        case .notReady: #expect(p.availability() == .unavailable(.modelNotReady))
        case .available, .slow:
            #expect(p.availability() == .available)
        case .refuse:
            await #expect(throws: LanguageError.refusal) {
                try await p.generator().generate(Self.request(), guard: .standard)
            }
        case .fail:
            await #expect(throws: FakeLanguageProvider.failure) {
                try await p.generator().generateDraft(Self.request(.draft))
            }
        case .loop:
            let result = try await p.generator().generate(Self.request(), guard: .standard)
            #expect(result.repetition == .sentence)
            await #expect(throws: LanguageError.repetition) { try await p.generator().generateDraft(Self.request(.draft)) }
        case .hold:
            #expect(p.availability() == .available)
        }
        #expect(FakeLanguageProvider.Behaviour(rawValue: behaviour.rawValue) == behaviour)
    }

    @Test func chatStreamsTheFixedAnswerInFourSnapshots() async throws {
        let p = FakeLanguageProvider()
        let session = try p.chatSession(instructions: "Answer from the transcript.", toolbox: nil)
        session.prewarm()
        let before = try await session.transcriptTokens()
        var snapshots: [String] = []
        for try await snapshot in session.respond(to: "What was decided?", maxResponseTokens: 400) {
            snapshots.append(snapshot)
        }
        #expect(snapshots.count == 4)
        #expect(snapshots.last == FakeChatSession.answer)
        #expect(zip(snapshots, snapshots.dropFirst()).allSatisfy { $1.hasPrefix($0) })
        let fake = try #require(p.chatSessions.first)
        #expect(fake.questions == ["What was decided?"])
        #expect(fake.prewarmCount == 1)
        #expect(try await session.transcriptTokens() > before)
    }

    @Test func aRefusingChatFailsAndAStoppedChatEnds() async throws {
        let refusing = FakeChatSession(instructions: "", reply: .fail(.refusal))
        await #expect(throws: LanguageError.refusal) {
            for try await _ in refusing.respond(to: "Q", maxResponseTokens: nil) {}
        }
        let looping = FakeChatSession(instructions: "", reply: .loop)
        var seen = 0
        for try await snapshot in looping.respond(to: "Q", maxResponseTokens: nil) {
            seen += 1
            if RepetitionGuard.standard.check(snapshot) != nil { break }
        }
        #expect(seen == 3)
        #expect(looping.exchanges.isEmpty)
    }
}

private final class ChangeCount: Sendable {
    private let count = Mutex(0)
    func bump() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}
