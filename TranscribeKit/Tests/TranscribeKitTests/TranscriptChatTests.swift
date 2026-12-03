import Foundation
import SwiftData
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
        let chat = TranscriptChat(transcript: ChatFixtures.short, summary: nil, provider: provider, jobs: nil)
        chat.send("When does the quote come?")
        #expect(await wp3WaitFor(.seconds(600)) { chat.messages.last?.text == partial })
        #expect(chat.isResponding)
        chat.stop()
        #expect(!chat.isResponding)
        #expect(chat.messages.last?.text == partial && chat.messages.last?.status == .stopped)
        // Nothing late overwrites it, and the next question gets a session without the stopped exchange.
        try await Task.sleep(for: .milliseconds(50))
        #expect(chat.messages.last?.status == .stopped)
        #expect(chat.engine.exchanges.isEmpty)
        chat.send("Anything else?")
        #expect(await wp3WaitFor(.seconds(600)) { chat.messages.last?.text == partial })
        #expect(provider.chatSessions.count == 2 && provider.chatSessions[1].history.isEmpty)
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
        #expect(chat.engine.transcript.lines.first?.speaker == "Liam")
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
