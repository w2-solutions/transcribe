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
        let finished = Flag()
        let task = Task {
            defer { finished.set() }
            return try await g.generate(Self.request(), guard: .standard)
        }
        // The call has taken its reply (no call delay, so recording the request and taking the reply happen in one
        // step on the actor) and is still running.
        try await Self.waitUntil { await g.requests.count == 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!finished.value)
        task.cancel()
        await #expect(throws: LanguageError.cancelled) { try await task.value }
    }

    /// Two calls both in their delay are both in flight, even when one is cancelled there and never takes a reply.
    @Test func callsWaitingInTheirDelayCountAsInFlight() async throws {
        let g = ScriptedTextGenerator(callDelay: .milliseconds(300))
        let first = Task { try await g.generate(Self.request(), guard: .standard) }
        let second = Task { try await g.generate(Self.request(), guard: .standard) }
        try await Self.waitUntil { await g.requests.count == 2 }
        first.cancel()
        await #expect(throws: LanguageError.cancelled) { try await first.value }
        _ = try await second.value
        #expect(await g.maxInFlight == 2)
    }

    /// A call in its delay while another streams is in flight with it, even when it is cancelled there.
    @Test func aCallInItsDelayWhileAnotherStreamsCountsAsInFlight() async throws {
        let g = ScriptedTextGenerator(callDelay: .milliseconds(300), snapshotDelay: .milliseconds(100))
        let long = (1...20).map { (1...$0).map { "w\($0)" }.joined(separator: " ") }
        await g.enqueue(.snapshots(long))
        let streaming = Task { try await g.generate(Self.request(), guard: .off) }
        try await Self.waitUntil { await g.requests.count == 1 }
        try await Task.sleep(for: .milliseconds(400))   // past its delay, about 1.9 s of snapshots left
        let waiting = Task { try await g.generate(Self.request(), guard: .off) }
        try await Self.waitUntil { await g.requests.count == 2 }
        waiting.cancel()
        await #expect(throws: LanguageError.cancelled) { try await waiting.value }
        #expect(try await streaming.value.text == long.last)
        #expect(await g.maxInFlight == 2)
    }

    @Test func aCallThatThrowsLeavesTheInFlightCount() async throws {
        let g = ScriptedTextGenerator(contextSize: 1_000, callDelay: .milliseconds(100))
        let cancelled = Task { try await g.generate(Self.request(), guard: .standard) }
        try await Self.waitUntil { await g.requests.count == 1 }
        cancelled.cancel()
        await #expect(throws: LanguageError.cancelled) { try await cancelled.value }
        await #expect(throws: LanguageError.contextExceeded(limit: 1_000, used: 1_303)) {
            try await g.generate(Self.request(prompt: String(repeating: "x", count: 4_000)), guard: .standard)
        }
        _ = try await g.generate(Self.request(), guard: .standard)
        #expect(await g.maxInFlight == 1)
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
        #expect(FakeLanguageProvider.Behaviour(rawValue: behaviour.rawValue) == behaviour)
        // Only `.slow` and `.lingering` are slow: 1 s per call (8 s lingering) and per snapshot, chat included (3 s a
        // chat snapshot lingering, M16).
        let delay: Duration = behaviour == .slow || behaviour == .lingering ? .seconds(1) : .zero
        #expect(p.textGenerator.callDelay == (behaviour == .lingering ? .seconds(8) : delay))
        #expect(p.textGenerator.snapshotDelay == delay)
        #expect(p.chatSnapshotDelay == (behaviour == .lingering ? .seconds(3) : delay))

        let unavailable: LanguageUnavailableReason? = switch behaviour {
        case .ineligible: .deviceNotEligible
        case .notEnabled: .appleIntelligenceOff
        case .notReady: .modelNotReady
        case .available, .refuse, .loop, .slow, .lingering, .fail, .hold: nil
        }
        if let unavailable {
            #expect(p.availability() == .unavailable(unavailable))
            #expect(throws: LanguageError.unavailable(unavailable)) { _ = try p.generator() }
            #expect(throws: LanguageError.unavailable(unavailable)) {
                _ = try p.chatSession(instructions: "", toolbox: nil)
            }
            return
        }
        #expect(p.availability() == .available)
        let g = try p.generator()
        let chat = try p.chatSession(instructions: "Answer from the transcript.", toolbox: nil)

        switch behaviour {
        case .available, .slow, .lingering:
            #expect(p.chatReply == .answer(FakeChatSession.answer))
            guard behaviour == .available else { break }   // the slow ones take seconds per call; their delays are above
            let result = try await g.generate(Self.request(), guard: .standard)
            #expect(result.repetition == nil && !result.text.isEmpty)
            #expect(!(try await g.generateDraft(Self.request(.draft))).isEmpty)
            #expect(try await Self.lastSnapshot(chat.respond(to: "Q", maxResponseTokens: nil)) == FakeChatSession.answer)
        case .refuse:
            await #expect(throws: LanguageError.refusal) { try await g.generate(Self.request(), guard: .standard) }
            await #expect(throws: LanguageError.refusal) { try await g.generateDraft(Self.request(.draft)) }
            await #expect(throws: LanguageError.refusal) {
                _ = try await Self.lastSnapshot(chat.respond(to: "Q", maxResponseTokens: nil))
            }
        case .fail:
            await #expect(throws: FakeLanguageProvider.failure) { try await g.generate(Self.request(), guard: .standard) }
            await #expect(throws: FakeLanguageProvider.failure) { try await g.generateDraft(Self.request(.draft)) }
            await #expect(throws: FakeLanguageProvider.failure) {
                _ = try await Self.lastSnapshot(chat.respond(to: "Q", maxResponseTokens: nil))
            }
        case .loop:
            let result = try await g.generate(Self.request(), guard: .standard)
            #expect(result.repetition == .sentence)
            await #expect(throws: LanguageError.repetition) { try await g.generateDraft(Self.request(.draft)) }
            #expect(p.chatReply == .loop)
            var seen = 0
            for try await snapshot in chat.respond(to: "Q", maxResponseTokens: nil) {
                seen += 1
                if RepetitionGuard.standard.check(snapshot) != nil || seen > 10 { break }
            }
            #expect(seen == 3)
        case .hold:
            #expect(p.chatReply == .hold)
            let scripted = try #require(g as? ScriptedTextGenerator)
            let finished = Flag()
            let call = Task {
                defer { finished.set() }
                return try await g.generate(Self.request(), guard: .standard)
            }
            try await Self.waitUntil { await scripted.requests.count == 1 }
            let answer = Task {
                defer { finished.set() }
                return try await Self.lastSnapshot(chat.respond(to: "Q", maxResponseTokens: nil))
            }
            try await Task.sleep(for: .milliseconds(100))
            #expect(!finished.value)
            call.cancel()
            answer.cancel()
            await #expect(throws: LanguageError.cancelled) { try await call.value }
            await #expect(throws: LanguageError.cancelled) { try await answer.value }
        case .ineligible, .notEnabled, .notReady:
            Issue.record("handled above")
        }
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

    @Test func aStoppedAnswerIsNotAFinishedExchange() async throws {
        let session = FakeChatSession(instructions: "Answer from the transcript.")
        let before = try await session.transcriptTokens()
        var seen: [String] = []
        for try await snapshot in session.respond(to: "What was decided?", maxResponseTokens: nil) {
            seen.append(snapshot)
            break
        }
        #expect(seen.count == 1 && seen[0] != FakeChatSession.answer)
        #expect(session.exchanges.isEmpty)
        #expect(try await session.transcriptTokens() == before)
        #expect(session.questions == ["What was decided?"])
        // Read to the end, the same answer is a finished exchange.
        #expect(try await Self.lastSnapshot(session.respond(to: "Again?", maxResponseTokens: nil))
                == FakeChatSession.answer)
        #expect(session.exchanges == [ChatExchange(question: "Again?", answer: FakeChatSession.answer)])
        #expect(try await session.transcriptTokens() > before)
    }

    // MARK: Helpers

    static func lastSnapshot(_ stream: AsyncThrowingStream<String, any Error>) async throws -> String? {
        var last: String?
        for try await snapshot in stream { last = snapshot }
        return last
    }

    /// Polls `condition` every 10 ms for up to 5 s.
    static func waitUntil(_ condition: @Sendable () async -> Bool) async throws {
        for _ in 0..<500 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("condition never held")
    }
}

private final class Flag: Sendable {
    private let state = Mutex(false)
    func set() { state.withLock { $0 = true } }
    var value: Bool { state.withLock { $0 } }
}

private final class ChangeCount: Sendable {
    private let count = Mutex(0)
    func bump() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}
