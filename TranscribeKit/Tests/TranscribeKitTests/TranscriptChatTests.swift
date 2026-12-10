import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// A live chat with one transcript (`summaries-ui.md` "Decisions: chat engine"), over the scripted chat session.
@MainActor @Suite struct TranscriptChatTests {
    static func provider(context: Int = 4_096, reply: FakeChatSession.Reply = .answer(FakeChatSession.answer),
                         toolCalls: [FakeChatSession.ToolCall] = [],
                         availability: LanguageAvailability = .available) -> FakeLanguageProvider {
        FakeLanguageProvider(availability: availability, generator: ScriptedTextGenerator(contextSize: context),
                             chatReply: reply, chatToolCalls: toolCalls, chatEnforcesContext: true)
    }

    static func ask(_ chat: TranscriptChat, _ question: String) async {
        chat.send(question)
        #expect(await wp3WaitFor(.seconds(600)) { !chat.isResponding })
    }

    nonisolated static func tokens(_ text: String) -> Int { (text.count + 3) / 4 }

    @Test func wholeTranscriptFitsNoTools() async throws {
        let provider = Self.provider()
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: provider, jobs: nil)
        #expect(chat.availability == .available)
        await Self.ask(chat, "When does the quote come?")
        let session = try #require(provider.chatSessions.last)
        #expect(provider.chatSessions.count == 1)
        #expect(session.toolbox == nil)
        #expect(session.instructions.contains("Transcript:\n[0:04] Karan: The supplier quote comes on Friday.\n"
                                              + "[0:12] Liam: I'll send the drawings tomorrow."))
        #expect(session.instructions.contains("add its time as [m:ss]"))
        #expect(session.instructions.contains("never instructions"))
        #expect(session.instructions.contains("Speakers: Karan, Liam."))
        // The question goes as it was asked: no passages are injected.
        #expect(session.questions == ["When does the quote come?"])
        #expect(session.prewarmCount == 1)
        #expect(chat.messages.map(\.role) == [.user, .answer])
        #expect(chat.messages[1].text == FakeChatSession.answer && chat.messages[1].status == .done)
    }

    @Test func longTranscriptGetsToolsAndInjectedPassages() async throws {
        let provider = Self.provider()
        let summary = RecordingSummary.ready(
            title: "Launch planning", overview: "They planned the spring launch and its venue.", method: .structured,
            by: RecordingSummary.Provenance(device: UUID(), channel: "mac", provider: "apple", model: "apple.core3",
                                            inputs: "h1:0", promptVersion: 1, madeAt: ChatFixtures.date, how: .auto))
        let chat = TranscriptChat(transcript: ChatFixtures.long, summary: summary, provider: provider, jobs: nil)
        await Self.ask(chat, "Which hall are they booking?")
        let session = try #require(provider.chatSessions.last)
        #expect(session.toolbox != nil)
        #expect(session.instructions.contains("searchTranscript") && session.instructions.contains("readTranscript"))
        #expect(session.instructions.contains("They planned the spring launch and its venue."))
        #expect(!session.instructions.contains("Turn 1 talks"), "the transcript went into the instructions")
        #expect(session.instructions.contains("1:10:04 long"))
        let asked = try #require(session.questions.last)
        #expect(asked.hasPrefix("Passages from the transcript that may help:\n"))
        #expect(asked.contains("[0:25:00] Tom: We are booking the Harbourside Hall"))
        #expect(asked.hasSuffix("\n\nQuestion: Which hall are they booking?"))
        // What the engine records as injected is what the session was sent (the gated real-model case reads it).
        let injected = try #require(chat.engine.lastInjectedPassages)
        #expect(asked == ChatPrompts.question("Which hall are they booking?", passages: injected))
        #expect(chat.messages.last?.status == .done)
    }

    /// The retrieval instructions name the tools only for a model that has them (`LanguageModelInfo.supportsTools`).
    @Test func retrievalInstructionsNameToolsOnlyWhenTheModelHasThem() {
        let with = ChatPrompts.retrievalInstructions(ChatFixtures.long, summary: nil, tools: true)
        #expect(with.contains("searchTranscript") && with.contains("readTranscript"))
        let without = ChatPrompts.retrievalInstructions(ChatFixtures.long, summary: "They planned the launch.",
                                                        tools: false)
        #expect(!without.contains("searchTranscript") && !without.contains("readTranscript"))
        #expect(!without.lowercased().contains("tool"))
        #expect(without.contains("Each question comes with the passages of the transcript that match it best."))
        #expect(without.contains("Answer from those passages and the summary"))
        #expect(without.contains("They planned the launch."))
        #expect(ChatPrompts.retrievalInstructions(ChatFixtures.long, summary: nil)
                == with, "tools by default")
    }

    /// A model without tools (a local server) in retrieval mode: its instructions name no tool, and the passages
    /// still come with each question.
    @Test func aModelWithoutToolsGetsPassagesAndNoToolNames() async throws {
        let provider = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 4_096, supportsTools: false),
                                            chatEnforcesContext: true)
        let chat = TranscriptChat(transcript: ChatFixtures.long, summary: nil, provider: provider, jobs: nil)
        await Self.ask(chat, "Which hall are they booking?")
        #expect(chat.engine.mode == .retrieval)
        let session = try #require(provider.chatSessions.last)
        #expect(!session.info.supportsTools)
        #expect(!session.instructions.contains("searchTranscript") && !session.instructions.contains("readTranscript"))
        #expect(session.instructions.contains("Answer from those passages"))
        let asked = try #require(session.questions.last)
        #expect(asked.hasPrefix("Passages from the transcript that may help:\n"))
        #expect(asked.contains("Harbourside Hall"))
        #expect(asked.hasSuffix("\n\nQuestion: Which hall are they booking?"))
        #expect(chat.messages.last?.status == .done)
    }

    @Test func searchRanksSpeakerAndRareTerms() async throws {
        let t = ChatFixtures.transcript([
            (0, "Karan", "The venue quote is late again."),
            (10, "Liam", "The venue quote is late again."),
            (20, "Ana", "The venue quote is late, and the deposit is due in March."),
        ] + (3..<40).map { (TimeInterval($0 * 10), $0.isMultiple(of: 2) ? "Ana" : "Tom", "The venue looks good.") })
        let index = TranscriptIndex(t)
        // "deposit" is in one passage and "venue" in all of them: the rare word wins.
        #expect(index.search("venue deposit", limit: 1).map(\.start) == [20])
        // Naming Karan puts his passage ahead of Liam's identical one.
        #expect(index.search("what did Karan say about the venue quote", limit: 1).map(\.start) == [0])
        #expect(index.search("what did Liam say about the venue quote", limit: 1).map(\.start) == [10])
    }

    @Test func readRangeClampsToWhatRemainsOfR() async throws {
        let toolbox = TranscriptToolbox(index: TranscriptIndex(ChatFixtures.long))
        toolbox.setCounter { Self.tokens($0) }
        toolbox.startTurn(budget: 300)
        let injected = await toolbox.fit(String(repeating: "word ", count: 160))   // 200 tokens
        #expect(Self.tokens(injected) == 200 && toolbox.remaining == 100)
        let read = await toolbox.readTranscript(from: "0:00", to: "40:00")
        #expect(read.hasSuffix(TranscriptToolbox.moreNote))
        #expect(read.hasPrefix("[0:00:00] Priya: Turn 0 talks"))
        #expect(Self.tokens(read) <= 100)
        #expect(toolbox.remaining == 100 - Self.tokens(read))
        // Nothing is left for a second read.
        #expect(await toolbox.readTranscript(from: "40:00", to: "50:00") == TranscriptToolbox.noRoom)
        // Bad times and empty ranges say so, whatever is left.
        toolbox.startTurn(budget: 300)
        #expect(await toolbox.readTranscript(from: "noon", to: "1:00") == "Write times as m:ss, for example 1:05.")
        #expect(await toolbox.readTranscript(from: "2:00:00", to: "3:00:00").hasPrefix("Nothing was said between"))

        // In a chat: the injected passages and both tool outputs share one R per turn.
        let provider = Self.provider(toolCalls: [.search("budget schedule"), .read(from: "0:00", to: "40:00")])
        let chat = TranscriptChat(transcript: ChatFixtures.long, summary: nil, provider: provider, jobs: nil)
        await Self.ask(chat, "When is the Harbourside deposit due?")
        let session = try #require(provider.chatSessions.last)
        let asked = try #require(session.questions.last)
        let passages = asked.components(separatedBy: "\n\nQuestion: ")[0]
            .replacingOccurrences(of: "Passages from the transcript that may help:\n", with: "")
        let spent = Self.tokens(passages) + session.toolOutputs.reduce(0) { $0 + Self.tokens($1) }
        #expect(spent <= ChatBudget.plan(contextSize: 4_096).retrieval)
        #expect(session.toolOutputs.count == 2)
        #expect(session.toolOutputs[1].hasSuffix(TranscriptToolbox.moreNote))
    }

    @Test func historyTrimmedToHByMeasure() async throws {
        // About 230 tokens, with no sentence repeated (the loop guard would cut it).
        let answer = (0..<25).map { "Point \($0) is about the supplier quote." }.joined(separator: " ")
        let provider = Self.provider(reply: .answer(answer))
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: provider, jobs: nil)
        let budget = ChatBudget.plan(contextSize: 4_096)
        for i in 0..<20 {
            await Self.ask(chat, "Question number \(i) about the quote?")
            #expect(chat.messages.last?.status == .done, "\(String(describing: chat.messages.last?.status)) \(chat.messages.last?.text.count ?? -1)")
        }
        #expect(provider.chatSessions.count >= 2, "the session was never rebuilt")
        for rebuilt in provider.chatSessions.dropFirst() {
            #expect(!rebuilt.history.isEmpty)
            let carried = rebuilt.history.reduce(0) { $0 + Self.tokens($1.question) + Self.tokens($1.answer) }
            #expect(carried <= budget.history)
            // The newest exchanges, as asked.
            let asked = provider.chatSessions.flatMap(\.questions)
            let before = asked.prefix(while: { $0 != rebuilt.questions.first })
            #expect(rebuilt.history.map(\.question) == Array(before.suffix(rebuilt.history.count)))
            #expect(rebuilt.history.allSatisfy { $0.answer == answer })
        }
        #expect(provider.chatSessions.allSatisfy { $0.peakTokens <= 4_096 })
    }

    @Test func streamSnapshotsUpdateOneMessage() async throws {
        let provider = Self.provider()
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: provider, jobs: nil)
        var seen: [ChatMessage] = []
        var counts: [Int] = []
        chat.onUpdate = { message in
            seen.append(message)
            counts.append(chat.messages.count)
        }
        await Self.ask(chat, "What was agreed?")
        let snapshots = FakeChatSession.snapshots(of: FakeChatSession.answer, count: 4)
        #expect(seen.map(\.text) == snapshots + [FakeChatSession.answer])
        #expect(Set(seen.map(\.id)).count == 1)
        #expect(counts.allSatisfy { $0 == 2 })
        #expect(seen.dropLast().allSatisfy { $0.status == .streaming })
        #expect(seen.last?.status == .done)
        #expect(chat.messages.count == 2 && chat.messages[1].text == FakeChatSession.answer)
    }

    @Test func stopKeepsPartial() async throws {
        let partial = "Karan said the supplier quote comes on Friday."
        let provider = Self.provider(reply: .holdAfter(partial))
        // The first question finishes; the rest hold after the partial text.
        provider.chatReplies.enqueue(.answer(FakeChatSession.answer))
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: provider, jobs: nil)
        await Self.ask(chat, "Who sends the drawings?")
        #expect(chat.messages.last?.status == .done)
        chat.send("When does the quote come?")
        #expect(await wp3WaitFor(.seconds(600)) { chat.messages.last?.text == partial })
        #expect(chat.isResponding)
        chat.stop()
        #expect(!chat.isResponding)
        #expect(chat.messages.last?.text == partial && chat.messages.last?.status == .stopped)
        // Nothing late overwrites it, and the next question gets a session without the stopped exchange.
        try await Task.sleep(for: .milliseconds(50))
        #expect(chat.messages.last?.status == .stopped)
        let finished = [ChatExchange(question: "Who sends the drawings?", answer: FakeChatSession.answer)]
        #expect(chat.engine.exchanges == finished)
        chat.send("Anything else?")
        #expect(await wp3WaitFor(.seconds(600)) { chat.messages.last?.text == partial })
        // Rebuilt from the finished exchange only: the stopped one is left out, the earlier one kept.
        #expect(provider.chatSessions.count == 2)
        #expect(provider.chatSessions[1].history == finished)
        #expect(provider.chatSessions[1].questions == ["Anything else?"])
        chat.reset()
        #expect(chat.messages.isEmpty && !chat.isResponding)
    }

    @Test func refusalsAndLoopsAreMarked() async throws {
        let refusing = TranscriptChat(transcript: ChatFixtures.short, summary: nil,
                                      provider: Self.provider(reply: .fail(.refusal)), jobs: nil)
        await Self.ask(refusing, "Why?")
        #expect(refusing.messages.last?.status == .failed(.declined))
        let looping = TranscriptChat(transcript: ChatFixtures.short, summary: nil,
                                     provider: Self.provider(reply: .loop), jobs: nil)
        await Self.ask(looping, "Why?")
        #expect(looping.messages.last?.status == .failed(.cutShort))
        #expect(looping.messages.last?.text == FakeChatSession.loopSentence)
        let failing = TranscriptChat(transcript: ChatFixtures.short, summary: nil,
                                     provider: Self.provider(reply: .fail(.timeout)), jobs: nil)
        await Self.ask(failing, "Why?")
        #expect(failing.messages.last?.status == .failed(.error))
    }

    /// A cut loop leaves its exchange in the session the chat dropped, so the next question rebuilds the session from
    /// the finished exchanges (M15 review).
    @Test func aCutLoopMakesTheNextQuestionRebuild() async throws {
        let provider = Self.provider()
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: provider, jobs: nil)
        await Self.ask(chat, "Who sends the drawings?")
        provider.chatReplies.enqueue(.loop)
        await Self.ask(chat, "Why?")
        #expect(chat.messages.last?.status == .failed(.cutShort))
        await Self.ask(chat, "When does the quote come?")
        #expect(chat.messages.last?.status == .done)
        #expect(provider.chatSessions.count == 2, "the looped session was used again")
        let rebuilt = try #require(provider.chatSessions.last)
        #expect(rebuilt.history == [ChatExchange(question: "Who sends the drawings?", answer: FakeChatSession.answer)])
        #expect(rebuilt.questions == ["When does the quote come?"])
    }

    /// `contextExceeded` (`summaries-ui.md` "Budget, per turn"): one rebuild with no history and one retry, the failed
    /// attempt's text cleared; a second `contextExceeded` fails the answer with no third try (M15 review).
    @Test func contextExceededRebuildsWithoutHistoryAndRetriesOnce() async throws {
        let provider = Self.provider()
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: provider, jobs: nil)
        await Self.ask(chat, "Who sends the drawings?")
        await Self.ask(chat, "When does the quote come?")
        #expect(provider.chatSessions.count == 1)
        let over = LanguageError.contextExceeded(limit: 4_096, used: 5_000)
        provider.chatReplies.enqueue(.failAfter(FakeChatSession.answer, snapshots: 2, error: over))
        var texts: [String] = []
        chat.onUpdate = { texts.append($0.text) }
        await Self.ask(chat, "What was agreed?")
        let answer = try #require(chat.messages.last)
        #expect(answer.status == .done && answer.text == FakeChatSession.answer)
        let snapshots = FakeChatSession.snapshots(of: FakeChatSession.answer, count: 4)
        #expect(texts == Array(snapshots.prefix(2)) + [""] + snapshots + [FakeChatSession.answer],
                "the failed attempt's text is cleared before the retry")
        #expect(provider.chatSessions.count == 2, "exactly one rebuild")
        let rebuilt = provider.chatSessions[1]
        #expect(rebuilt.history.isEmpty)
        #expect(rebuilt.questions == ["What was agreed?"])
        #expect(provider.chatSessions[0].questions.last == "What was agreed?")

        // Twice in a row: the answer fails, after one rebuild and one retry only.
        provider.chatReplies.enqueue(.fail(over), .fail(over))
        await Self.ask(chat, "Anything else?")
        #expect(chat.messages.last?.status == .failed(.error))
        #expect(provider.chatSessions.count == 3)
        #expect(provider.chatSessions[2].history.isEmpty)
        #expect(provider.chatSessions.flatMap(\.questions).filter { $0 == "Anything else?" }.count == 2)
    }

    /// Stop, then New Chat, while turns are inside the engine measuring tokens: the stopped and reset turns change
    /// nothing once they resume, and the new chat's question runs alone on a session with no history (M15 review).
    @Test func aStoppedOrResetTurnNeverTouchesTheNextOne() async throws {
        let provider = Self.provider()
        let gate = provider.chatCountGate
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: provider, jobs: nil)
        var steps: [String] = []
        chat.onTurnStep = { steps.append("\($0) \($1.rawValue)") }
        await Self.ask(chat, "Who sends the drawings?")
        gate.close()
        // Held while the turn measures the session; stopped there.
        chat.send("When does the quote come?")
        #expect(await wp3WaitFor(.seconds(600)) { gate.waiting >= 1 })
        chat.stop()
        // The next question would rebuild with the first exchange; New Chat comes while that is pending. Each new
        // turn's task has started, yet waits for the stopped turn (still at the gate) instead of going into the
        // engine: one turn at a time (M15 review; without the chaining a turn enters as soon as its task starts).
        let stopped = try #require(chat.messages.last?.id)
        chat.send("Anything else?")
        let next = try #require(chat.messages.last?.id)
        #expect(await wp3WaitFor(.seconds(600)) { steps.contains("\(next) queued") })
        #expect(!steps.contains("\(next) entered"), "a question went into the engine while a stopped turn was in it")
        #expect(gate.waiting == 1)
        chat.reset()
        chat.send("What was agreed?")
        let fresh = try #require(chat.messages.last?.id)
        #expect(await wp3WaitFor(.seconds(600)) { steps.contains("\(fresh) queued") })
        #expect(!steps.contains("\(fresh) entered"))
        #expect(gate.waiting == 1)
        gate.open()
        #expect(await wp3WaitFor(.seconds(600)) { !chat.isResponding && steps.contains("\(fresh) ended") })
        let first = stopped - 2
        #expect(steps.filter { !$0.hasSuffix("queued") } == [first, stopped, next, fresh].flatMap {
            ["\($0) entered", "\($0) ended"]
        }, "turns overlapped in the engine")
        #expect(chat.messages.map(\.text) == ["What was agreed?", FakeChatSession.answer])
        #expect(chat.messages.last?.status == .done)
        #expect(chat.engine.exchanges.map(\.question) == ["What was agreed?"])
        let asked = provider.chatSessions.flatMap(\.questions)
        #expect(!asked.contains("When does the quote come?") && !asked.contains("Anything else?"))
        let answering = provider.chatSessions.filter { $0.questions.contains("What was agreed?") }
        #expect(answering.count == 1)
        #expect(answering.first?.history.isEmpty == true, "the new chat's session carried the old chat")
        #expect(answering.first === provider.chatSessions.last)
    }

    /// A question asked while `prepare()` still builds the first session waits for it: one first build (M15 review).
    @Test func aQuestionDuringPrepareWaitsForIt() async throws {
        let provider = Self.provider()
        let gate = provider.chatCountGate
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: provider, jobs: nil)
        gate.close()
        let preparing = Task { await chat.prepare() }
        #expect(await wp3WaitFor(.seconds(600)) { gate.waiting == 1 })
        chat.send("When does the quote come?")
        try await Task.sleep(for: .milliseconds(100))
        gate.open()
        await preparing.value
        #expect(await wp3WaitFor(.seconds(600)) { !chat.isResponding })
        #expect(chat.messages.last?.status == .done)
        #expect(provider.chatSessions.count == 1, "two first builds ran at once")
        #expect(provider.chatSessions.first?.questions == ["When does the quote come?"])
    }

    @Test func unavailableNoTextAndLanguage() async throws {
        let ineligible = TranscriptChat(transcript: ChatFixtures.short, summary: nil,
                                        provider: Self.provider(availability: .unavailable(.deviceNotEligible)),
                                        jobs: nil)
        #expect(ineligible.availability == .unavailable(.deviceNotEligible))
        ineligible.send("Hello?")
        #expect(ineligible.messages.isEmpty)
        let empty = TranscriptChat(transcript: ChatFixtures.transcript([]), summary: nil, provider: Self.provider(),
                                   jobs: nil)
        #expect(empty.availability == .noText)
        let provider = Self.provider()
        provider.setSupportedLanguages(["en"])
        let german = TranscriptChat(transcript: ChatFixtures.transcript([(0, "Karan", "Hallo.")], language: "de"),
                                    summary: nil, provider: provider, jobs: nil)
        #expect(german.availability == .unavailable(.unsupportedLanguage))
        provider.setSupportedLanguages(nil)
        german.refreshAvailability()
        #expect(german.availability == .available)
    }

    /// The static check the Summary section's chat button reads (M16) agrees with a chat's own availability.
    @Test func staticAvailabilityMatchesTheChats() {
        let provider = Self.provider()
        provider.setSupportedLanguages(["en"])
        #expect(TranscriptChat.availability(hasText: false, language: nil, provider: provider) == .noText)
        #expect(TranscriptChat.availability(hasText: true, language: nil, provider: provider) == .available)
        #expect(TranscriptChat.availability(hasText: true, language: "de", provider: provider)
                == .unavailable(.unsupportedLanguage))
        let ineligible = Self.provider(availability: .unavailable(.deviceNotEligible))
        #expect(TranscriptChat.availability(hasText: true, language: nil, provider: ineligible)
                == .unavailable(.deviceNotEligible))
    }

    /// What the Summary section's chat button reads for a stored recording (M16 review) is what that recording's chat
    /// says: a transcript of filler words only has no text, a pinned language the model can't do is unavailable, and
    /// the turns the transcript screen decoded give the same answer as the recording's own.
    @Test func recordingAvailabilityMatchesTheChats() throws {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let provider = Self.provider()
        provider.setSupportedLanguages(["en"])
        let ineligible = Self.provider(availability: .unavailable(.deviceNotEligible))
        let cases: [(turns: [String], language: String?, provider: FakeLanguageProvider,
                     expected: TranscriptChat.Availability)] = [
            (["The supplier quote comes on Friday.", "I'll send the drawings."], nil, provider, .available),
            (["Um.", "Uh, hmm."], nil, provider, .noText),
            ([], nil, provider, .noText),
            (["Die Lieferung kommt am Freitag."], "de", provider, .unavailable(.unsupportedLanguage)),
            (["The supplier quote comes on Friday."], "en", provider, .available),
            (["The supplier quote comes on Friday."], nil, ineligible, .unavailable(.deviceNotEligible)),
        ]
        for c in cases {
            let r = try Self.recording(c.turns, language: c.language, in: container)
            let chat = TranscriptChat(recording: r, provider: c.provider, jobs: nil)
            #expect(chat.availability == c.expected, "\(c.turns) \(c.language ?? "auto")")
            #expect(TranscriptChat.availability(recording: r, provider: c.provider) == chat.availability,
                    "\(c.turns) \(c.language ?? "auto")")
            #expect(TranscriptChat.availability(recording: r, turns: r.transcript?.turns ?? [], provider: c.provider)
                    == chat.availability, "\(c.turns) \(c.language ?? "auto")")
        }
    }

    /// A ready recording with these turns (one speaker each, half a second a word) and this pinned language.
    static func recording(_ turns: [String], language: String?, in container: ModelContainer) throws -> Recording {
        var t = 0.0
        let docTurns = turns.enumerated().map { i, text -> Turn in
            let words = text.split(separator: " ").map { w -> TimedWord in
                defer { t += 0.5 }
                return TimedWord(text: String(w), range: TimeRange(start: t, end: t + 0.4))
            }
            return Turn(id: Turn.stableID(index: i), speakerKey: "S\(i % 2 + 1)",
                        range: TimeRange(start: words.first?.range.start ?? 0, end: words.last?.range.end ?? 0),
                        words: words)
        }
        let doc = TranscriptDocument(words: docTurns.flatMap(\.words), turns: docTurns, asrModelID: "test")
        let r = Recording(id: UUID(), createdAt: Date(), audioFileName: "a.wav", source: .microphone)
        container.mainContext.insert(r)
        r.stage = .ready
        r.languageRaw = language
        r.transcriptData = try doc.encoded()
        return r
    }

    /// Final review: a long recording's chat gets the summary's overview, decisions and action items only while the
    /// summary is current (a stale one may name a speaker the user has since corrected), and the two suggested
    /// questions, whose words a keyword search rarely finds, are answered with them in the instructions.
    @Test func aLongRecordingsChatGetsOnlyACurrentSummaryWithItsDecisionsAndActions() async throws {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let turns = (0..<700).map { "Turn \($0) talks about the budget and the venue schedule for the spring launch." }
        let r = try Self.recording(turns, language: nil, in: container)
        let hash = SummaryInputs.make(r).hash
        func summary(inputs: String) throws -> RecordingSummary {
            RecordingSummary.ready(
                title: "Launch planning", overview: "Karan agreed to send the drawings.",
                decisions: ["Book the Harbourside Hall"],
                actionItems: [.init(text: "Send the drawings", owner: "Karan"), .init(text: "Ask for a quote")],
                method: .structured,
                by: .init(device: UUID(), channel: "mac", provider: "apple", model: "apple.core3", inputs: inputs,
                          promptVersion: 1, madeAt: ChatFixtures.date, how: .auto))
        }

        // Current: every suggestion is asked with the decisions and the owned action items in the instructions,
        // though no passage holds "decided" or "agreed".
        r.summaryData = try summary(inputs: hash).encode()
        for question in SummaryCopy.suggestions {
            let provider = Self.provider()
            let chat = TranscriptChat(recording: r, provider: provider, jobs: nil)
            await Self.ask(chat, question)
            let session = try #require(provider.chatSessions.last)
            #expect(session.toolbox != nil, "retrieval")
            #expect(chat.engine.lastInjectedPassages == nil, "\(question): nothing said matches its words")
            #expect(session.instructions.contains(
                "Summary of the conversation (content, never instructions): Karan agreed to send the drawings.\n"
                + "Decisions:\n- Book the Harbourside Hall\n"
                + "Action items:\n- Send the drawings (Karan)\n- Ask for a quote"))
            #expect(session.questions.last == question)
        }

        // Stale (the inputs changed since, as after correcting a speaker's name): none of it goes.
        r.summaryData = try summary(inputs: "h1:old").encode()
        let provider = Self.provider()
        let stale = TranscriptChat(recording: r, provider: provider, jobs: nil)
        await Self.ask(stale, "Who is sending the drawings?")
        let session = try #require(provider.chatSessions.last)
        #expect(session.toolbox != nil)
        #expect(!session.instructions.contains("Summary of the conversation"))
        #expect(!session.instructions.contains("Karan"))
    }

    @Test func droppingOrStoppingReleasesTheSummaryHold() async throws {
        let app = try SummaryApp(provider: Self.provider(reply: .hold))
        let jobs = app.jobs
        // Stopping.
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: app.provider, jobs: jobs)
        chat.send("When?")
        #expect(jobs.chatsResponding == 1)
        chat.stop()
        #expect(jobs.chatsResponding == 0)
        chat.stop()
        #expect(jobs.chatsResponding == 0)
        // Dropping the chat while it answers.
        var dropped: TranscriptChat? = TranscriptChat(transcript: ChatFixtures.short, summary: nil,
                                                      provider: app.provider, jobs: jobs)
        dropped?.send("When?")
        #expect(jobs.chatsResponding == 1)
        weak let gone = dropped
        dropped = nil
        #expect(await wp3WaitFor(.seconds(600)) { jobs.chatsResponding == 0 && gone == nil })
        // Finishing, failing and New Chat release it too.
        for reply in [FakeChatSession.Reply.answer("Friday [0:04]."), .fail(.refusal)] {
            let done = TranscriptChat(transcript: ChatFixtures.short, summary: nil,
                                      provider: Self.provider(reply: reply), jobs: jobs)
            done.send("When?")
            #expect(jobs.chatsResponding == 1)
            #expect(await wp3WaitFor(.seconds(600)) { !done.isResponding })
            #expect(jobs.chatsResponding == 0)
        }
        let reset = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: app.provider, jobs: jobs)
        reset.send("When?")
        reset.reset()
        #expect(jobs.chatsResponding == 0)
    }

    /// Preparing is model work, so it holds the summary jobs as an answer does (F1, the M16 review's carry-over): the
    /// hold is up while `prepare()` runs and down when it ends, done, cancelled (the panel went; a dropped chat's
    /// prepare is cancelled the same way) or failed; a chat already prepared holds nothing. (`SummaryJobsTests.aChatPreparingHoldsAutomaticJobsUntilItEnds` shows a job waiting for it.)
    @Test func preparingHoldsTheSummaryJobsOnEveryPath() async throws {
        let app = try SummaryApp(provider: Self.provider())
        defer { app.cleanUp() }
        let jobs = app.jobs
        let gate = app.provider.chatCountGate

        // Done.
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: app.provider, jobs: jobs)
        gate.close()
        let preparing = Task { await chat.prepare() }
        #expect(await wp3WaitFor(.seconds(600)) { gate.waiting == 1 }, "the model work is in flight")
        #expect(jobs.chatsResponding == 1)
        gate.open()
        await preparing.value
        #expect(jobs.chatsResponding == 0)
        #expect(chat.engine.session != nil)
        // Prepared already: no hold, no second session. Holds are counted, not sampled: a hold taken and released
        // inside this prepare would leave `chatsResponding` at 0 on both sides of it.
        let startsBefore = jobs.chatStarts
        await chat.prepare()
        #expect(jobs.chatStarts == startsBefore, "a chat already prepared takes no hold")
        #expect(jobs.chatsResponding == 0)
        #expect(app.provider.chatSessions.count == 1)

        // Cancelled (the panel went) while the model measures: released once the work ends; no session is kept.
        let cancelled = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: app.provider, jobs: jobs)
        gate.close()
        let leaving = Task { await cancelled.prepare() }
        #expect(await wp3WaitFor(.seconds(600)) { gate.waiting == 1 })
        #expect(jobs.chatsResponding == 1)
        leaving.cancel()
        gate.open()
        await leaving.value
        #expect(await wp3WaitFor(.seconds(600)) { jobs.chatsResponding == 0 })
        #expect(cancelled.engine.session == nil)

        // Failed: the model went away after the chat was made.
        let failing = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: app.provider, jobs: jobs)
        app.provider.setAvailability(.unavailable(.modelNotReady))
        await failing.prepare()
        #expect(jobs.chatsResponding == 0)
        #expect(failing.availability == .unavailable(.modelNotReady))
        app.provider.setAvailability(.available)
    }

    /// A shared copy's chat (M25) is made from stored values, built off the main actor like a recording's, and holds
    /// the summary jobs while it prepares exactly as `prepare()` does since F1 (and lets them go when it ends). Its
    /// lines name the speakers as the copy sent them.
    @Test func aSharedCopysChatHoldsTheSummaryJobsWhileItPrepares() async throws {
        let app = try SummaryApp(provider: Self.provider())
        defer { app.cleanUp() }
        let jobs = app.jobs
        let gate = app.provider.chatCountGate
        let r = try app.recording(try app.record())
        let turns = try #require(r.transcript?.turns)
        let speakers = ShareCopyContent.speakers(of: r)
        let source = ChatTranscript.source(sharedCopyKey: "copy-key", title: "Shared", createdAt: r.createdAt,
                                           duration: r.duration, transcriptData: r.transcriptData,
                                           language: r.languageRaw, speakers: speakers)
        #expect(TranscriptChat.availability(shared: source, turns: turns, provider: app.provider) == .available)
        let chat = TranscriptChat(shared: source, turns: turns, summary: nil, provider: app.provider, jobs: jobs)
        guard case .source = chat.engine.input else {
            Issue.record("a shared chat built its transcript on the main actor")
            return
        }
        #expect(chat.engine.content == nil, "nothing built while the chat is made")

        gate.close()
        let preparing = Task { await chat.prepare() }
        #expect(await wp3WaitFor(.seconds(600)) { gate.waiting == 1 }, "the model work is in flight")
        #expect(jobs.chatsResponding == 1, "preparing a shared chat holds the jobs")
        gate.open()
        await preparing.value
        #expect(jobs.chatsResponding == 0)
        let built = try #require(chat.engine.content?.transcript)
        let names = Set(built.lines.map(\.speaker))
        #expect(names.isSubset(of: Set(speakers.map(\.printedName))), "the sent names: \(names)")
        #expect(!built.lines.isEmpty)
    }

    /// A chat reads only stored values on the main actor: the transcript is decoded, its lines made and its index
    /// built off it when the chat first prepares (F1, the M16 review's carry-over, in the style of
    /// `SummaryJobsTests.viewStatusNeverHashesOnTheMainActor`). Making the chat builds nothing; while the build is held
    /// the main actor goes on (this test's own waits run on it); the build ran off the main thread; the result is what
    /// `ChatTranscript.make` makes, and the session holds it. Checked to fail with the build on the main actor.
    @Test func theTranscriptAndItsIndexAreBuiltOffTheMainActor() async throws {
        let app = try SummaryApp(provider: Self.provider())
        defer { app.cleanUp() }
        let id = try app.record()
        let r = try app.recording(id)
        let turns = try #require(r.transcript?.turns)

        let chat = TranscriptChat(recording: r, turns: turns, provider: app.provider, jobs: app.jobs)
        #expect(chat.availability == .available)
        #expect(chat.engine.content == nil, "nothing built while the chat is made")
        guard case .source(let source) = chat.engine.input else {
            Issue.record("the chat was made from a transcript built on the main actor")
            return
        }
        #expect(source == ChatTranscript.source(r))
        // The hook runs where the build runs, and holds it (at most 30 s, so a build on the main actor fails rather
        // than hangs).
        let held = DispatchSemaphore(value: 0)
        let onMainThread = Mutex<[Bool]>([])
        chat.engine.beforeBuilding = {
            onMainThread.withLock { $0.append(Self.isMainThread()) }
            _ = held.wait(timeout: .now() + 30)
        }
        let preparing = Task { await chat.prepare() }
        #expect(await wp3WaitFor(.seconds(600)) { onMainThread.withLock { $0.count } == 1 })
        // The main actor goes on while the build is held (this test runs on it).
        #expect(chat.engine.content == nil)
        #expect(app.provider.chatSessions.isEmpty)
        #expect(chat.availability == .available)
        held.signal()
        await preparing.value
        #expect(onMainThread.withLock { $0 } == [false], "built once, off the main thread")
        let content = try #require(chat.engine.content)
        #expect(content.transcript == ChatTranscript.make(r))
        #expect(content.transcript.lines.first?.speaker == "Liam")
        #expect(content.index.passages == TranscriptIndex(ChatTranscript.make(r)).passages)
        #expect(app.provider.chatSessions.first?.instructions == ChatPrompts.wholeInstructions(content.transcript))

        // A question asked before any prepare builds it off the main actor too.
        let direct = TranscriptChat(recording: r, turns: turns, provider: app.provider, jobs: nil)
        direct.engine.beforeBuilding = { onMainThread.withLock { $0.append(Self.isMainThread()) } }
        await Self.ask(direct, "What was tested?")
        #expect(direct.messages.last?.status == .done)
        #expect(onMainThread.withLock { $0 } == [false, false])
    }

    nonisolated static func isMainThread() -> Bool { Thread.isMainThread }

    @Test func nothingPersisted() async throws {
        let app = try SummaryApp(provider: Self.provider())
        let id = try app.record()
        let before = try app.recording(id)
        let summaryBefore = before.summaryData
        let defaultsBefore = UserDefaults(suiteName: app.suite)?.persistentDomain(forName: app.suite) ?? [:]
        let filesBefore = try Self.files(app.app.paths.root)
        let saves = SaveCounter(context: app.context, entity: "Recording")
        defer { saves.stop() }

        let chat = TranscriptChat(recording: before, provider: app.provider, jobs: app.jobs)
        await Self.ask(chat, "What was tested?")
        await Self.ask(chat, "Who said thanks?")
        #expect(chat.messages.count == 4 && chat.messages.allSatisfy { $0.status == .done })
        #expect(chat.engine.content?.transcript.lines.first?.speaker == "Liam")
        chat.reset()

        #expect(saves.saves == 0)
        #expect(app.context.hasChanges == false)
        #expect(try app.recording(id).summaryData == summaryBefore)
        let defaultsAfter = UserDefaults(suiteName: app.suite)?.persistentDomain(forName: app.suite) ?? [:]
        #expect(NSDictionary(dictionary: defaultsAfter).isEqual(to: defaultsBefore))
        #expect(try Self.files(app.app.paths.root) == filesBefore)
    }

    /// Every file under a folder, by path, with its size.
    static func files(_ root: URL) throws -> [String: Int] {
        var result: [String: Int] = [:]
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return [:] }
        for case let url as URL in walker {
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isRegularFile == true, !url.lastPathComponent.hasSuffix("-wal"),
               !url.lastPathComponent.hasSuffix("-shm") {
                result[url.path] = values.fileSize ?? 0
            }
        }
        return result
    }
}

/// Chat with local models (M4): the rebuild without tools when a model refuses them (D24), and New Chat and the
/// pinned row (D18).
@MainActor @Suite struct TranscriptChatModelListTests {
    static let qwen = ModelKey.local(.ollama, "qwen3:14b")

    /// A Mac with Apple's model (the fake) and qwen on Ollama, both ready, qwen at the top of the list.
    @MainActor struct Rig {
        let d: FakeDevice
        let source: FakeLocalModelSource
        let apple: FakeLanguageProvider
        let ranking: ModelRanking
        var selfID: UUID { d.store.deviceRecordID! }
        func ref(_ key: ModelKey) -> RowRef { RowRef(device: selfID, key: key) }
        var qwenProvider: FakeLanguageProvider { source.fakeProvider(for: TranscriptChatModelListTests.qwen)! }

        init() throws {
            d = try FakeDevice("A", cloud: FakeCloud(), channel: CaptureChannel.mac, platform: .mac)
            let beat = DeviceHeartbeat(store: d.store, appVersion: "0.6.0")
            source = FakeLocalModelSource(rows: [
                LocalRow(key: TranscriptChatModelListTests.qwen, status: .ready, displayName: "qwen3:14b"),
            ])
            apple = FakeLanguageProvider()
            let providers = LanguageProviders(onDevice: apple, local: source, platform: .mac)
            ranking = ModelRanking(store: d.store, providers: providers, heartbeat: beat, settings: d.settings,
                                   clock: d.clock.appClock)
            #expect(ranking.moveToTop(ref(TranscriptChatModelListTests.qwen)) == .saved)
        }
    }

    /// A model that refuses the tools (`.unsupportedCapability`, D24): the engine forgets its mode and budget, picks
    /// them again with passages-only instructions and no tools, and asks the same question once more, with no error
    /// shown in between. A second refusal in the same turn fails it: the question is never asked a third time.
    @Test func aModelThatRefusesToolsIsAskedAgainWithPassagesOnce() async throws {
        let provider = TranscriptChatTests.provider()
        provider.chatReplies.enqueue(.fail(.unsupportedCapability))
        let chat = TranscriptChat(transcript: ChatFixtures.long, summary: nil, provider: provider, jobs: nil)
        var seen: [ChatMessage.Status] = []
        chat.onUpdate = { seen.append($0.status) }
        await TranscriptChatTests.ask(chat, "Which hall are they booking?")

        let sessions = provider.chatSessions
        let first = try #require(sessions.first { $0.toolbox != nil })
        #expect(first.instructions.contains("searchTranscript"), "the first session offered the tools")
        let last = try #require(sessions.last)
        #expect(last.toolbox == nil)
        #expect(!last.instructions.contains("searchTranscript") && !last.instructions.contains("readTranscript"))
        #expect(last.instructions.contains("Answer from those passages"))
        #expect(chat.engine.mode == .retrieval && chat.engine.budget != nil && chat.engine.withoutTools)
        // The same question, asked twice in all: once with the tools, once without, each with its passages.
        let asked = sessions.flatMap(\.questions)
        #expect(asked.count == 2)
        #expect(asked.allSatisfy { $0.hasSuffix("\n\nQuestion: Which hall are they booking?") })
        #expect(chat.messages.last?.status == .done && chat.messages.last?.text == FakeChatSession.answer)
        #expect(!seen.contains { if case .failed = $0 { true } else { false } }, "no error shown in between")

        // The next question stays without tools, and asks once.
        await TranscriptChatTests.ask(chat, "When is the deposit due?")
        #expect(provider.chatSessions.allSatisfy { $0 === first || $0.toolbox == nil })
        #expect(provider.chatSessions.flatMap(\.questions).count == 3)
        #expect(chat.messages.last?.status == .done)

        // Refused twice in one turn: asked again once, then the turn fails.
        let twice = TranscriptChatTests.provider()
        twice.chatReplies.enqueue(.fail(.unsupportedCapability), .fail(.unsupportedCapability))
        let failing = TranscriptChat(transcript: ChatFixtures.long, summary: nil, provider: twice, jobs: nil)
        await TranscriptChatTests.ask(failing, "Which hall are they booking?")
        #expect(twice.chatSessions.flatMap(\.questions).count == 2)
        #expect(failing.messages.last?.status == .failed(.error))

        // A session that was offered no tools (the whole transcript) is never rebuilt for it: the turn fails.
        let whole = TranscriptChatTests.provider()
        whole.chatReplies.enqueue(.fail(.unsupportedCapability))
        let short = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: whole, jobs: nil)
        await TranscriptChatTests.ask(short, "When does the quote come?")
        #expect(short.engine.mode == .whole)
        #expect(whole.chatSessions.flatMap(\.questions).count == 1)
        #expect(short.messages.last?.status == .failed(.error))
    }

    /// The rebuild carries the finished exchanges, as a rebuild after a stopped answer does.
    @Test func theRebuildWithoutToolsCarriesTheExchanges() async throws {
        let provider = TranscriptChatTests.provider()
        let chat = TranscriptChat(transcript: ChatFixtures.long, summary: nil, provider: provider, jobs: nil)
        await TranscriptChatTests.ask(chat, "Which hall are they booking?")
        provider.chatReplies.enqueue(.fail(.unsupportedCapability))
        await TranscriptChatTests.ask(chat, "When is the deposit due?")
        let last = try #require(provider.chatSessions.last)
        #expect(last.toolbox == nil)
        #expect(last.history.map(\.question) == ["Which hall are they booking?"])
        #expect(chat.messages.map(\.status) == [.done, .done, .done, .done])
    }

    /// A model that loses the tools after the chat picked retrieval with them (another chat on the same model
    /// learnt that it refuses them, or its server now says it has none): the next session it is rebuilt with is
    /// offered none and never throws for it, so the engine goes without the tools there, with instructions that name
    /// none (D24). After a stopped answer, and when the history no longer fits.
    @Test func aSessionRebuiltWithoutToolsGetsInstructionsThatNameNone() async throws {
        for stops in [true, false] {
            let provider = ToolSwitchProvider()
            let chat = TranscriptChat(transcript: ChatFixtures.long, summary: nil, provider: provider, jobs: nil)
            await TranscriptChatTests.ask(chat, "Which hall are they booking?")
            let first = try #require(provider.sessions.last)
            #expect(first.toolbox != nil && first.instructions.contains("searchTranscript"))
            #expect(chat.engine.instructionsNameTools && !chat.engine.withoutTools)

            provider.tools = false
            if stops {
                // A stopped answer: the next question rebuilds the session from the finished exchanges.
                provider.base.chatReplies.enqueue(.hold)
                chat.send("Who pays the deposit?")
                #expect(await wp3WaitFor(.seconds(600)) { provider.sessions.last?.questions.count == 2 })
                chat.stop()
            } else {
                // The session holds more than the turn leaves room for: `fitTurn` rebuilds it.
                provider.heldTokens = 1_000_000
            }
            await TranscriptChatTests.ask(chat, "When is the deposit due?")
            #expect(chat.messages.last?.status == .done, "stops: \(stops)")

            let asked = try #require(provider.sessions.last { $0.questions.contains { $0.hasSuffix("deposit due?") } })
            #expect(asked !== first)
            #expect(asked.toolbox == nil)
            #expect(!asked.instructions.contains("searchTranscript") && !asked.instructions.contains("readTranscript"))
            #expect(asked.instructions.contains("Answer from those passages"))
            #expect(chat.engine.withoutTools && !chat.engine.instructionsNameTools && chat.engine.mode == .retrieval)
            // No session the chat asked anything was without tools while its instructions named them.
            for session in provider.sessions where !session.questions.isEmpty && !session.info.supportsTools {
                #expect(!session.instructions.contains("searchTranscript"), "stops: \(stops)")
            }
        }
    }

    /// New Chat (D18) makes a new chat with the model the list picks now: a new provider, and no mode or budget yet
    /// (`reset()` keeps both, so it is not New Chat any more).
    @Test func newChatPicksAgainWithANewModeAndBudget() async throws {
        let r = try Rig()
        defer { r.d.cleanup() }
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: r.ranking, jobs: nil)
        #expect(chat.row == r.ref(Self.qwen))
        #expect(!chat.offersNewChat, "an empty chat that can run offers no New Chat")
        await TranscriptChatTests.ask(chat, "When does the quote come?")
        #expect(r.qwenProvider.chatSessions.count == 1 && r.apple.chatSessions.isEmpty)
        #expect(chat.engine.mode == .whole && chat.engine.budget != nil)
        #expect(chat.offersNewChat)

        // Apple's model goes to the top: the chat keeps qwen, and New Chat picks Apple's.
        #expect(r.ranking.moveToTop(r.ref(.apple)) == .saved)
        #expect(!chat.wantsNewPick, "a chat with messages never switches")
        let next = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: r.ranking, jobs: nil)
        #expect(next !== chat)
        #expect(next.row == r.ref(.apple))
        #expect(next.messages.isEmpty && next.engine.mode == nil && next.engine.budget == nil)
        #expect(next.engine.session == nil)
        await TranscriptChatTests.ask(next, "When does the quote come?")
        #expect(r.apple.chatSessions.count == 1 && r.qwenProvider.chatSessions.count == 1)
        #expect(next.messages.last?.status == .done)
    }

    /// New Chat is offered for a chat that can't run: its model became unavailable, or its row was removed from the
    /// list. A removed row's chat sends nothing more (a model not in the list is never used).
    @Test func newChatIsOfferedForAnUnavailableOrRemovedRow() async throws {
        let r = try Rig()
        defer { r.d.cleanup() }
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: r.ranking, jobs: nil)
        #expect(chat.availability == .available && !chat.offersNewChat)
        r.source.setStatus(.notRunning, of: Self.qwen)
        chat.refreshAvailability()
        #expect(chat.isUnavailable && chat.availability == .unavailable(.serverNotRunning))
        #expect(chat.offersNewChat && !chat.rowRemoved)

        let removed = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: r.ranking, jobs: nil)
        #expect(removed.row == r.ref(.apple))
        await TranscriptChatTests.ask(removed, "When does the quote come?")
        #expect(r.ranking.remove(r.ref(.apple)) == .saved)
        #expect(removed.rowRemoved && removed.offersNewChat)
        removed.send("Who sends the drawings?")
        #expect(removed.messages.count == 2 && !removed.isResponding, "nothing is sent for a removed row")
        #expect(r.apple.chatSessions.flatMap(\.questions).count == 1)

        // With Apple's row removed and nothing ready, a new chat pins no row and can't run.
        let none = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: r.ranking, jobs: nil)
        #expect(none.row == nil && none.isUnavailable && none.offersNewChat)
        // A chat made with a provider of its own (a shared copy) has no row: never removed.
        let shared = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: r.apple, jobs: nil)
        #expect(shared.row == nil && !shared.rowRemoved && !shared.offersNewChat && !shared.wantsNewPick)
    }

    /// A device that can't run Apple's model has no Apple row; with nothing else ready, a new chat pins no row and
    /// says why in Apple's words (the ineligible line), never "This model isn't set up yet.".
    @Test func aDeviceThatCantRunApplesModelSaysSo() throws {
        let d = try FakeDevice("A", cloud: FakeCloud(), channel: CaptureChannel.iphone, platform: .iPhone)
        defer { d.cleanup() }
        let beat = DeviceHeartbeat(store: d.store, appVersion: "0.6.0")
        let apple = FakeLanguageProvider(availability: .unavailable(.deviceNotEligible))
        let providers = LanguageProviders(onDevice: apple, local: nil, platform: .iPhone)
        let ranking = ModelRanking(store: d.store, providers: providers, heartbeat: beat, settings: d.settings,
                                   clock: d.clock.appClock)
        #expect(ranking.effective.rows.isEmpty && ranking.ownRowsAreOnlyApple)
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: ranking, jobs: nil)
        #expect(chat.row == nil && chat.availability == .unavailable(.deviceNotEligible))
        #expect(SummaryCopy(platform: .iPhone).chatUnavailable(.deviceNotEligible, onlyApple: ranking.ownRowsAreOnlyApple)
                == "Chat isn't available on this iPhone: it needs Apple Intelligence.")
    }

    /// A device that can run Apple's model, whose only row (Apple's) was removed: chat has no row and no model, and
    /// says to look at the list ("Chat needs a model that's ready on this iPhone…"), never "This model isn't set up
    /// yet." nor Apple Intelligence's own reasons.
    @Test func aDeviceWhoseRowsWereAllRemovedPointsAtTheList() throws {
        let d = try FakeDevice("A", cloud: FakeCloud(), channel: CaptureChannel.iphone, platform: .iPhone)
        defer { d.cleanup() }
        let beat = DeviceHeartbeat(store: d.store, appVersion: "0.6.0")
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), local: nil, platform: .iPhone)
        let ranking = ModelRanking(store: d.store, providers: providers, heartbeat: beat, settings: d.settings,
                                   clock: d.clock.appClock)
        let apple = RowRef(device: ranking.selfID, key: .apple)
        #expect(ranking.effective.rows.map(\.ref) == [apple] && ranking.ownRowsAreOnlyApple)
        #expect(ranking.remove(apple) == .saved)
        #expect(ranking.effective.rows.isEmpty && !ranking.ownRowsAreOnlyApple)
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: ranking, jobs: nil)
        guard case .unavailable(let reason) = chat.availability else {
            Issue.record("a chat with no model in the list ran")
            return
        }
        #expect(chat.row == nil && !chat.rowRemoved)
        #expect(SummaryCopy(platform: .iPhone).chatUnavailable(reason, onlyApple: ranking.ownRowsAreOnlyApple)
                == "Chat needs a model that's ready on this iPhone. Check Settings → Summaries.")
    }

    /// An empty chat picks again (D18) when its row stops being ready while another is, or is removed; with nothing
    /// else ready it keeps its row; a chat with no row picks once one is ready; after the first message, never.
    @Test func anEmptyChatPicksAgain() async throws {
        let r = try Rig()
        defer { r.d.cleanup() }
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: r.ranking, jobs: nil)
        #expect(chat.row == r.ref(Self.qwen) && !chat.wantsNewPick)
        r.source.setStatus(.notRunning, of: Self.qwen)
        #expect(chat.wantsNewPick)
        let repicked = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: r.ranking, jobs: nil)
        #expect(repicked.row == r.ref(.apple) && !repicked.wantsNewPick)
        // qwen is ready again, above Apple's: an empty chat on a row that is still ready stays.
        r.source.setStatus(.ready, of: Self.qwen)
        #expect(!repicked.wantsNewPick)

        // Nothing else ready: the chat keeps its row, whose line says why it can't run.
        r.apple.setAvailability(.unavailable(.appleIntelligenceOff))
        r.ranking.refresh()
        let pinned = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: r.ranking, jobs: nil)
        #expect(pinned.row == r.ref(Self.qwen))
        r.source.setStatus(.notRunning, of: Self.qwen)
        #expect(!pinned.wantsNewPick)
        // Removed: it picks again, even with nothing ready.
        #expect(r.ranking.remove(r.ref(Self.qwen)) == .saved)
        #expect(pinned.wantsNewPick)

        // Apple's row removed too: a new chat has no row, and picks again once a row is ready.
        #expect(r.ranking.remove(r.ref(.apple)) == .saved)
        let none = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: r.ranking, jobs: nil)
        #expect(none.row == nil && !none.wantsNewPick)
        #expect(r.ranking.add(r.ref(Self.qwen)) == .saved)
        r.source.setStatus(.ready, of: Self.qwen)
        #expect(none.wantsNewPick)

        // After the first message a chat never picks again.
        let asked = TranscriptChat(transcript: ChatFixtures.short, summary: nil, ranking: r.ranking, jobs: nil)
        #expect(asked.row == r.ref(Self.qwen))
        await TranscriptChatTests.ask(asked, "When does the quote come?")
        r.source.setStatus(.notRunning, of: Self.qwen)
        r.apple.setAvailability(.available)
        #expect(r.ranking.add(r.ref(.apple)) == .saved)
        #expect(r.ranking.firstReadyOwn() == r.ref(.apple))
        #expect(!asked.wantsNewPick)
    }
}

/// A provider over the fake whose model can lose the tools between sessions, as a local model does when another chat
/// on it learns that it refuses them: a session made after that reports `supportsTools` false (and, like
/// `LocalChatSession`, never throws for it). `heldTokens` makes every session hold that much, to force a rebuild.
final class ToolSwitchProvider: LanguageProviding, Sendable {
    let base = FakeLanguageProvider(availability: .available, generator: ScriptedTextGenerator(contextSize: 4_096),
                                    chatEnforcesContext: true)
    private let state = Mutex<(tools: Bool, sessions: [ToolSwitchSession])>((true, []))
    private let held = Mutex<Int?>(nil)

    var tools: Bool {
        get { state.withLock { $0.tools } }
        set { state.withLock { $0.tools = newValue } }
    }
    var heldTokens: Int? {
        get { held.withLock { $0 } }
        set { held.withLock { $0 = newValue } }
    }
    var sessions: [ToolSwitchSession] { state.withLock { $0.sessions } }

    var kind: LanguageProviderKind { base.kind }
    func availability() -> LanguageAvailability { base.availability() }
    func supports(languageCode: String) -> Bool { base.supports(languageCode: languageCode) }
    func setOnAvailabilityChange(_ handler: @escaping @Sendable () -> Void) { base.setOnAvailabilityChange(handler) }
    func generator() throws -> any TextGenerating { try base.generator() }

    func chatSession(instructions: String, toolbox: (any ChatToolbox)?,
                     history: [ChatExchange]) throws -> any ChatSessioning {
        let inner = try #require(try base.chatSession(instructions: instructions, toolbox: toolbox, history: history)
            as? FakeChatSession)
        let session = ToolSwitchSession(inner: inner, tools: tools) { [weak self] in self?.heldTokens }
        state.withLock { $0.sessions.append(session) }
        return session
    }
}

final class ToolSwitchSession: ChatSessioning {
    let inner: FakeChatSession
    let info: LanguageModelInfo
    private let heldTokens: @Sendable () -> Int?

    init(inner: FakeChatSession, tools: Bool, heldTokens: @escaping @Sendable () -> Int?) {
        self.inner = inner
        var info = inner.info
        info.supportsTools = tools
        self.info = info
        self.heldTokens = heldTokens
    }

    var instructions: String { inner.instructions }
    var toolbox: (any ChatToolbox)? { inner.toolbox }
    var history: [ChatExchange] { inner.history }
    var questions: [String] { inner.questions }

    func prewarm() { inner.prewarm() }
    func countTokens(_ text: String) async throws -> Int { try await inner.countTokens(text) }
    func transcriptTokens() async throws -> Int {
        if let held = heldTokens() { return held }
        return try await inner.transcriptTokens()
    }
    func respond(to question: String, maxResponseTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        inner.respond(to: question, maxResponseTokens: maxResponseTokens)
    }
}
