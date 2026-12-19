import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Chat while recording (glass build, decision 5): the live text's stamps and lines, the chat's transcript replaced
/// before a question (`TranscriptChat.replaceTranscript`), and the session that follows the running recording.
@MainActor @Suite("LiveChat")
struct LiveChatTests {
    // MARK: Stamps

    @Test func growingTextIsStampedAsItArrives() {
        var stamps = LiveTextStamps()
        #expect(stamps.coveredUpTo == 0 && stamps.lines().isEmpty)
        // 22 characters at 0:05: said up to 0:04 (the live step's lookahead), and no earlier than the start.
        let changed1 = stamps.note(confirmed: "Thanks for coming out.", elapsed: 5)
        #expect(changed1)
        #expect(stamps.chunks == [LiveTextStamps.Chunk(start: 0, length: 22, from: 0, to: 4)])
        #expect(stamps.coveredUpTo == 4 && stamps.time(at: 0) == 0)
        let changed2 = stamps.note(confirmed: "Thanks for coming out.", elapsed: 7)
        #expect(!changed2, "nothing new")
        #expect(stamps.coveredUpTo == 4)
        // 23 more at 0:09: they follow what was stamped before.
        let changed3 = stamps.note(confirmed: "Thanks for coming out. Security has the list.", elapsed: 9)
        #expect(changed3)
        #expect(stamps.chunks.last == LiveTextStamps.Chunk(start: 22, length: 23, from: 4, to: 8))
        #expect(stamps.time(at: 22) == 4)
        #expect(stamps.time(at: 45) == 8 && stamps.time(at: 500) == 8, "past the end reads the end")
        #expect(stamps.coveredUpTo == 8)
        #expect(stamps.text == "Thanks for coming out. Security has the list.")
    }

    /// Text that arrives after a silence is stamped when it was said, not when the silence began.
    @Test func aSilenceDoesNotStretchTheNextPiece() {
        var stamps = LiveTextStamps()
        stamps.note(confirmed: "Thanks for coming out.", elapsed: 5)
        stamps.note(confirmed: "Thanks for coming out. Good.", elapsed: 300)
        let said = stamps.time(at: 22)
        #expect(abs(said - 295.8) < 0.001, "6 characters: at most 6 / 5 + 2 seconds before 4:59")
        #expect(stamps.coveredUpTo == 299)
    }

    /// A chat opened mid-recording first sees all the text at once: it is spread over the time before it.
    @Test func textFirstSeenLateIsSpreadOverTheRecording() {
        var stamps = LiveTextStamps()
        stamps.note(confirmed: String(repeating: "word ", count: 1_200), elapsed: 721)
        #expect(stamps.chunks == [LiveTextStamps.Chunk(start: 0, length: 6_000, from: 0, to: 720)])
        #expect(stamps.time(at: 3_000) == 360)
        #expect(stamps.time(at: 1_500) == 180)
    }

    @Test func rewrittenTextKeepsTheStampsOfWhatStayed() {
        var stamps = LiveTextStamps()
        stamps.note(confirmed: "abc def", elapsed: 3)
        let changed4 = stamps.note(confirmed: "abc xyz and more", elapsed: 5)
        #expect(changed4)
        #expect(stamps.text == "abc xyz and more")
        #expect(stamps.chunks.count == 2)
        #expect(stamps.chunks[0].start == 0 && stamps.chunks[0].length == 4 && stamps.chunks[0].from == 0)
        #expect(stamps.chunks[1].start == 4 && stamps.chunks[1].length == 12 && stamps.chunks[1].to == 4)
        #expect(stamps.chunks[0].to == stamps.chunks[1].from)
        let times = (0...16).map { stamps.time(at: $0) }
        #expect(times == times.sorted(), "times never go back")
        // The text went away altogether (a new session's text): nothing is stamped.
        let changed5 = stamps.note(confirmed: "", elapsed: 10)
        #expect(changed5)
        #expect(stamps.chunks.isEmpty && stamps.coveredUpTo == 0 && stamps.lines().isEmpty)
        // A time that is not a number stamps at the last known one.
        stamps.note(confirmed: "abc", elapsed: .nan)
        #expect(stamps.coveredUpTo == 0)
    }

    // MARK: Lines

    @Test func sentencesAreGroupedIntoLinesWithTheirTimes() {
        var stamps = LiveTextStamps()
        let sentences = (1...40).map { "Sentence number \($0) is said here." }
        let text = sentences.joined(separator: " ")
        stamps.note(confirmed: text, elapsed: 121)
        let lines = stamps.lines()
        #expect(lines.count > 1)
        #expect(lines.map { $0.text }.joined(separator: " ") == text, "nothing lost, nothing added")
        #expect(lines.allSatisfy { $0.text.hasSuffix(".") }, "cut at sentence ends")
        // Every line but the last is about `lineLength` long.
        #expect(lines.dropLast().allSatisfy { $0.text.count >= 200 && $0.text.count <= LiveTextStamps.longestLine })
        #expect(lines.first?.start == 0)
        let starts = lines.map { $0.start }
        #expect(starts == starts.sorted())
        #expect(lines.allSatisfy { $0.end >= $0.start })
        #expect(lines.last?.end == 120)
        // Each line starts where the one before it ended.
        for (a, b) in zip(lines, lines.dropFirst()) { #expect(abs(a.end - b.start) < 0.000_001) }
    }

    @Test func textWithNoSentenceEndIsCutAtASpace() {
        var stamps = LiveTextStamps()
        let text = String(repeating: "word ", count: 200)
        stamps.note(confirmed: text, elapsed: 400)
        let lines = stamps.lines()
        #expect(lines.count == 3)
        #expect(lines.map { $0.text.count } == [439, 439, 119], "440, 440 and 120 characters, each without its last space")
        #expect(lines.map { $0.text }.joined(separator: " ") + " " == text)
        var short = LiveTextStamps()
        short.note(confirmed: "  Hello there.  ", elapsed: 3)
        #expect(short.lines().map { $0.text } == ["Hello there."])
    }

    // MARK: The context

    static let id = UUID()
    static let started = Date(timeIntervalSince1970: 1_797_000_000)

    @Test func theContextMakesAChatTranscriptWithNoNames() {
        let context = LiveChatContext(recordingID: Self.id, title: "Recording in progress", startedAt: Self.started,
                                      language: "en")
        #expect(context.transcript().isEmpty && context.revision == 0 && context.coveredUpTo == 0)
        let said = "Thanks for coming out, Karan. Security has the list of who needs a card."
        context.note(confirmed: said, elapsed: 12)
        #expect(context.revision == 1 && context.coveredUpTo == 11)
        context.note(confirmed: said, elapsed: 14)
        #expect(context.revision == 1 && context.coveredUpTo == 11, "the same text is no change")

        let transcript = context.transcript()
        #expect(transcript.id == Self.id.uuidString && transcript.title == "Recording in progress")
        #expect(transcript.date == Self.started && transcript.language == "en")
        #expect(transcript.duration == 14, "the recording's length so far")
        #expect(transcript.speakers == ["Speaker"], "never a person's name")
        #expect(LiveChatContext.speakerLabel == "Speaker")
        #expect(transcript.render(transcript.lines) == "[0:00] Speaker: " + said)
        #expect(ChatPrompts.wholeInstructions(transcript).contains("Speakers: Speaker."))

        context.note(confirmed: said + " Good.", elapsed: 20)
        #expect(context.revision == 2 && context.coveredUpTo == 19)
        #expect(context.transcript().duration == 20)
    }

    @Test func fillerWordsGoAsInEveryChat() {
        let context = LiveChatContext(recordingID: Self.id, title: "t", startedAt: Self.started, language: nil)
        context.note(confirmed: "Um", elapsed: 3)
        #expect(context.transcript().isEmpty, "only a filler word: no line")
        #expect(context.transcript().language == nil)
    }

    // MARK: Replacing a chat's transcript

    static func live(_ lines: [(TimeInterval, String)]) -> ChatTranscript {
        ChatFixtures.transcript(lines.map { ($0.0, LiveChatContext.speakerLabel, $0.1) })
    }

    @Test func aReplacedTranscriptKeepsTheMessagesAndCarriesTheExchanges() async throws {
        let provider = TranscriptChatTests.provider()
        let chat = TranscriptChat(transcript: Self.live([(4, "The supplier quote comes on Friday.")]), summary: nil,
                                  provider: provider, jobs: nil)
        await TranscriptChatTests.ask(chat, "When does the quote come?")
        #expect(provider.chatSessions.count == 1)
        #expect(!provider.chatSessions[0].instructions.contains("drawings"))

        let grown = Self.live([(4, "The supplier quote comes on Friday."), (12, "I'll send the drawings tomorrow.")])
        #expect(chat.replaceTranscript(grown))
        #expect(chat.engine.transcriptReplaced)
        #expect(chat.messages.count == 2 && chat.messages[1].status == .done, "the messages stay")
        #expect(provider.chatSessions.count == 1, "nothing is built until the next question")

        await TranscriptChatTests.ask(chat, "Who sends the drawings?")
        #expect(!chat.engine.transcriptReplaced)
        let session = try #require(provider.chatSessions.last)
        #expect(provider.chatSessions.count > 1)
        #expect(session.instructions.contains("[0:12] Speaker: I'll send the drawings tomorrow."))
        #expect(session.history == [ChatExchange(question: "When does the quote come?", answer: FakeChatSession.answer)])
        #expect(session.questions == ["Who sends the drawings?"])
        #expect(chat.messages.map(\.role) == [.user, .answer, .user, .answer])
        #expect(chat.messages.last?.status == .done)
        #expect(chat.engine.exchanges.map(\.question) == ["When does the quote come?", "Who sends the drawings?"])
        // With nothing replaced the next question keeps the session, as in any chat.
        let count = provider.chatSessions.count
        await TranscriptChatTests.ask(chat, "Anything else?")
        #expect(provider.chatSessions.count == count)
    }

    @Test func aTranscriptReplacedBeforeTheFirstQuestionIsTheOneRead() async throws {
        let provider = TranscriptChatTests.provider()
        let chat = TranscriptChat(transcript: Self.live([(4, "The supplier quote comes on Friday.")]), summary: nil,
                                  provider: provider, jobs: nil)
        await chat.prepare()
        #expect(chat.engine.session != nil)
        #expect(chat.replaceTranscript(Self.live([(4, "The supplier quote comes on Friday."),
                                                  (12, "I'll send the drawings tomorrow.")])))
        await TranscriptChatTests.ask(chat, "Who sends the drawings?")
        let session = try #require(provider.chatSessions.last)
        #expect(session.instructions.contains("I'll send the drawings tomorrow."))
        #expect(session.history.isEmpty && session.questions == ["Who sends the drawings?"])
        #expect(chat.messages.last?.status == .done)
    }

    @Test func aReplacementIsRefusedWhileAnAnswerIsMade() async throws {
        let partial = "The quote comes on Friday."
        let provider = TranscriptChatTests.provider(reply: .holdAfter(partial))
        let first = Self.live([(4, "The supplier quote comes on Friday.")])
        let grown = Self.live([(4, "The supplier quote comes on Friday."), (12, "I'll send the drawings tomorrow.")])
        let chat = TranscriptChat(transcript: first, summary: nil, provider: provider, jobs: nil)
        chat.send("When does the quote come?")
        #expect(await wp3WaitFor(.seconds(600)) { chat.messages.last?.text == partial })
        #expect(chat.isResponding)
        #expect(!chat.replaceTranscript(grown), "refused while responding")
        #expect(!chat.engine.transcriptReplaced)
        if case .transcript(let held) = chat.engine.input { #expect(held == first) } else { Issue.record("not a transcript") }
        chat.stop()
        #expect(chat.replaceTranscript(grown))
        if case .transcript(let held) = chat.engine.input { #expect(held == grown) } else { Issue.record("not a transcript") }
        #expect(chat.messages.count == 2 && chat.messages.last?.status == .stopped)
    }

    @Test func aChatWithNoWordsYetBecomesAvailableWhenTextArrives() {
        let provider = TranscriptChatTests.provider()
        let empty = Self.live([])
        let chat = TranscriptChat(transcript: empty, summary: nil, provider: provider, jobs: nil)
        #expect(chat.availability == .noText)
        #expect(chat.replaceTranscript(Self.live([(4, "The supplier quote comes on Friday.")])))
        #expect(chat.availability == .available)
        #expect(chat.replaceTranscript(empty))
        #expect(chat.availability == .noText)
    }

    // MARK: The session

    @Test func theSessionChatsOnlyAboutARunningRecording() async throws {
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting],
                                  environment: [LaunchConfig.envSpeed: FakeSpeed.instant.rawValue])
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("livechat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "livechat-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let env = try AppEnvironment(config: config,
                                     engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                     background: NoopBackgroundTaskBridge(),
                                     deviceIdentity: FixedDeviceIdentity("live-chat"), seeder: nil,
                                     paths: AppPaths(root: root), defaults: defaults, platform: .mac,
                                     languageProvider: FakeLanguageProvider())
        let session = LiveChatSession(env: env)
        session.open()
        #expect(session.chat == nil && session.coveredUpTo == 0, "no recording runs")
        session.refreshBeforeSend()
        session.newChat()
        #expect(session.chat == nil)

        await env.onLaunch()
        try await env.recorder.start()
        #expect(env.recorder.isActive)
        session.open()
        let chat = try #require(session.chat)
        session.open()
        #expect(session.chat === chat, "made once")
        session.follow()
        session.refreshBeforeSend()
        #expect(session.chat === chat)
        #expect(env.recorder.isActive, "the chat never touches the recording")
        session.newChat()
        #expect(session.chat != nil && session.chat !== chat)

        await env.recorder.discard()
        session.follow()
        #expect(session.chat == nil && session.coveredUpTo == 0, "the chat ends with the recording")
    }

    // MARK: Words

    @Test func words() {
        #expect(LiveChatCopy.title == "Chat while recording")
        #expect(LiveChatCopy.live(upTo: "12:01") == "Live · up to 12:01")
        #expect(LiveChatCopy.live(upToSeconds: 721) == "Live · up to 12:01")
        #expect(LiveChatCopy.intro == "Ask about what has been said so far. Answers follow the recording as it grows.")
        #expect(LiveChatCopy.namesLater == "Names come after you stop, when speakers are separated.")
        #expect(LiveChatCopy.suggestions == ["Summarise so far", "Any open questions?", "What should I ask next?"])
        #expect(LiveChatCopy.footnote.contains("Recording carries on while you chat."))
        #expect(LiveChatCopy.footnote.contains("chats aren’t saved"))
        #expect(!LiveChatCopy.footnote.contains("stays open"), "the live chat ends with the recording")
        #expect(!LiveChatCopy.footnote.contains("on this Mac"), "the model may be Claude with the user's key")
    }
}
