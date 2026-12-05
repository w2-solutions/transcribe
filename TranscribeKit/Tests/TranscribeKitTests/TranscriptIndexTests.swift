import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Transcripts for the chat tests.
enum ChatFixtures {
    static let date = Date(timeIntervalSince1970: 1_795_000_000)

    static func transcript(_ lines: [(TimeInterval, String, String)], duration: TimeInterval? = nil,
                           language: String? = nil) -> ChatTranscript {
        ChatTranscript(id: "chat-test", title: "Planning", date: date,
                       duration: duration ?? ((lines.last?.0 ?? 0) + 10),
                       lines: lines.map { ChatTranscript.Line(start: $0.0, speaker: $0.1, text: $0.2) },
                       language: language)
    }

    /// A short meeting that fits any context whole.
    static let short = transcript([
        (4, "Karan", "The supplier quote comes on Friday."),
        (12, "Liam", "I'll send the drawings tomorrow."),
        (20, "Karan", "Great, then we can book the venue."),
    ])

    /// A long meeting (about 14,000 words) that fits no context whole: 700 turns of filler talk about the budget and
    /// the schedule, with one turn (at 25:00) that names the Harbourside Hall and its deposit.
    static let long: ChatTranscript = {
        let speakers = ["Priya", "Tom", "Ana"]
        var lines: [(TimeInterval, String, String)] = []
        for i in 0..<700 {
            let t = TimeInterval(i * 6)
            if i == 250 {
                lines.append((t, "Tom", "We are booking the Harbourside Hall and paying the deposit by the 14th of March."))
            } else {
                lines.append((t, speakers[i % 3], "Turn \(i) talks about the budget and the schedule for the launch, "
                              + "how the rooms are set up, and who brings the coffee on each morning."))
            }
        }
        return transcript(lines)
    }()
}

/// Our own keyword search over a chat transcript (`summaries-ui.md` "TranscriptIndex").
@Suite struct TranscriptIndexTests {
    @Test func passagesAreAboutAHundredAndTwentyWordsOfOneSpeaker() {
        let long = Array(repeating: "Ninety words go here and then some more.", count: 40).joined(separator: " ")
        let t = ChatFixtures.transcript([
            (0, "Karan", "Short one."),
            (2, "Karan", "Another short one from Karan."),
            (5, "Liam", long),
            (90, "Karan", "Back to Karan."),
        ])
        let index = TranscriptIndex(t)
        // Karan's two short turns join; Liam's 320-word turn is split at sentence ends; Karan again is new.
        #expect(index.passages.map(\.speaker) == ["Karan", "Liam", "Liam", "Liam", "Karan"])
        #expect(index.passages[0].lines.count == 2)
        #expect(index.passages.allSatisfy { $0.wordCount <= TranscriptIndex.passageWords })
        let pieces = index.passages.filter { $0.speaker == "Liam" }
        #expect(pieces.dropLast().allSatisfy { $0.lines[0].text.hasSuffix(".") && $0.wordCount >= 60 })
        #expect(pieces.map(\.wordCount).reduce(0, +) == 320)
        #expect(pieces.allSatisfy { $0.start == 5 })
        #expect(index.passages[0].start == 0 && index.passages[0].end == 2)
    }

    @Test func foldsCaseAndDiacriticsAsTheLibrarySearchDoes() {
        let index = TranscriptIndex(ChatFixtures.transcript([
            (0, "Karan", "José is bringing the CAFÉ order."), (5, "Liam", "Fine by me."),
        ]))
        #expect(index.search("jose cafe").map(\.speaker) == ["Karan"])
        #expect(index.search("JOSÉ").count == 1)
    }

    @Test func stopWordsAloneFindNothing() {
        let index = TranscriptIndex(ChatFixtures.short)
        #expect(index.search("what was the of and to").isEmpty)
        #expect(index.search("").isEmpty)
        #expect(!index.search("what was the quote").isEmpty)
    }

    @Test func rareTermsOutrankCommonOnes() {
        let index = TranscriptIndex(ChatFixtures.long)
        let top = index.search("budget deposit", limit: 1)
        #expect(top.first?.lines.first?.text.contains("Harbourside") == true)
    }

    @Test func namingTheSpeakerDoublesTheScore() {
        let index = TranscriptIndex(ChatFixtures.transcript([
            (0, "Karan Shah", "The venue needs a deposit."),
            (10, "Liam", "The venue needs a deposit."),
            (20, "Speaker 2", "The venue needs a deposit."),
        ]))
        let plain = index.scores("venue deposit")
        #expect(plain[0] == plain[1] && plain[1] == plain[2])
        let karan = index.scores("What did Karan say about the venue deposit?")
        #expect(karan[0] == (plain[0] + 1) * 2 && karan[1] == plain[1])
        let speaker = index.scores("What did speaker 2 say about the venue deposit?")
        #expect(speaker[2] == (plain[2] + 1) * 2 && speaker[0] == plain[0])
        // "Speaker" alone does not name Speaker 2.
        #expect(index.scores("speaker venue deposit")[2] == plain[2])
    }

    /// A question that is mostly a name finds that speaker's own passages, which seldom hold the name, not the
    /// passages where others address them (M15 review).
    @Test func aNameOnlyQuestionFindsThatSpeakersOwnPassages() {
        // Five turns with no speaker ("Speaker") come first: "Speaker 2" never names them (M15 review), or they would
        // tie with Speaker 2's own passage and, being earlier, fill the top 5.
        let unplaced: [(TimeInterval, String, String)] = (0..<5).flatMap { i in
            [(TimeInterval(i), "Speaker", "Sorry, line \(i) cut out."), (TimeInterval(i) + 0.5, "Ana", "Go on.")]
        }
        let index = TranscriptIndex(ChatFixtures.transcript(unplaced + [
            (5, "Liam", "Karan, what do you think of the venue?"),
            (10, "Karan", "It is too small for the launch."),
            (20, "Ana", "Thanks Karan, that helps."),
            (30, "Karan", "We should look at the Harbourside Hall instead."),
            (40, "Speaker 2", "I can call them tomorrow."),
            (50, "Liam", "Speaker two, sorry, I did not catch your name."),
        ]))
        #expect(index.search("What did Karan say?").map(\.start) == [10, 30])
        #expect(index.search("What did Speaker 2 say?").map(\.start) == [40])
        #expect(index.search("what did speaker 2 say").map(\.start) == [40])
        // With other words, the named speaker's matching passage comes first.
        #expect(index.search("What did Karan say about the hall?", limit: 1).map(\.start) == [30])
        // The bare "Speaker" is nobody's name: only the word is found.
        #expect(index.search("What did the Speaker say?").map(\.start) == [50])
    }

    /// A name that is also an ordinary word names its speaker only when written as a name, with a capital: "the max
    /// budget" is about the budget, and other speakers' passages about it are still found (M15 review).
    @Test func aNameThatIsAnOrdinaryWordNamesOnlyWithACapital() {
        var lines: [(TimeInterval, String, String)] = []
        for i in 0..<6 {
            lines.append((TimeInterval(i * 20), "Max", "Point \(i): the rooms look fine to me."))
            lines.append((TimeInterval(i * 20 + 10), "Bill", "Point \(i): I can bring the coffee."))
        }
        lines.append((200, "Liam", "The max budget is forty thousand."))
        lines.append((210, "Ana", "The bill for the catering came in on Friday."))
        let index = TranscriptIndex(ChatFixtures.transcript(lines))
        #expect(index.search("What's the max budget?", limit: 1).map(\.start) == [200])
        #expect(index.search("what is the max").map(\.start) == [200])
        #expect(index.search("What about the bill?").map(\.start) == [210])
        let plain = index.scores("max bill")
        #expect(index.scores("What about the max and the bill?") == plain, "a lower-case word named a speaker")
        // Written as names, they name the speakers.
        #expect(index.search("What did Max say?").map(\.speaker) == Array(repeating: "Max", count: 5))
        #expect(index.search("What did Bill say about the coffee?", limit: 1).map(\.speaker) == ["Bill"])
    }

    /// A one-word name that is a stop word ("Will") never names its speaker, capitalised or not (M15 review).
    @Test func aStopWordNameNeverNamesItsSpeaker() {
        var lines: [(TimeInterval, String, String)] = []
        for i in 0..<8 { lines.append((TimeInterval(i * 10), "Will", "Point \(i) about the rooms.")) }
        lines.append((100, "Liam", "The deposit is paid on the 14th of March."))
        let index = TranscriptIndex(ChatFixtures.transcript(lines))
        let plain = index.scores("deposit paid")
        #expect(index.scores("When will the deposit be paid?") == plain)
        #expect(index.scores("Will the deposit be paid?") == plain)
        #expect(index.search("When will the deposit be paid?").map(\.start) == [100])
        #expect(TranscriptIndex.namedSpeakers(in: "What did Will say?", among: ["Will", "Liam"]).isEmpty)
    }

    /// When one named name holds another ("Karan" and "Karan Shah"), only the longer is named.
    @Test func theLongerOfTwoNamesWins() {
        #expect(TranscriptIndex.namedSpeakers(in: "What did Karan Shah say?", among: ["Karan", "Karan Shah"])
                == ["Karan Shah"])
        #expect(TranscriptIndex.namedSpeakers(in: "What did Speaker 2 say?", among: ["Speaker", "Speaker 2"])
                == ["Speaker 2"])
        #expect(TranscriptIndex.namedSpeakers(in: "Ask Zoë", among: ["Zoë"]) == ["Zoë"])
    }

    /// A range inside one long turn reads that turn, and a range that starts during a turn includes it (M15 review).
    @Test func aRangeInsideALongTurnReadsIt() async {
        let t = ChatTranscript(id: "long-turn", title: "Planning", date: ChatFixtures.date, duration: 900, lines: [
            ChatTranscript.Line(start: 600, end: 630, speaker: "Liam", text: "Over to you."),
            ChatTranscript.Line(start: 630, end: 840, speaker: "Karan", text: "The venue plan, in full."),
            ChatTranscript.Line(start: 850, end: 860, speaker: "Liam", text: "Thanks."),
        ], language: nil)
        let index = TranscriptIndex(t)
        #expect(index.lines(from: 720, to: 780).map(\.speaker) == ["Karan"])
        #expect(index.lines(from: 700, to: 855).map(\.start) == [630, 850])
        #expect(index.lines(from: 841, to: 849).isEmpty)
        #expect(index.passages.map(\.end) == [630, 840, 860])
        let toolbox = TranscriptToolbox(index: index)
        toolbox.startTurn(budget: 300)
        #expect(await toolbox.readTranscript(from: "12:00", to: "13:00") == "[10:30] Karan: The venue plan, in full.")
        #expect(await toolbox.readTranscript(from: "14:01", to: "14:09").hasPrefix("Nothing was said between"))
    }

    @Test func topFiveInTimeOrder() {
        var lines: [(TimeInterval, String, String)] = []
        for i in 0..<12 {
            let mentions = Array(repeating: "quote", count: i + 1).joined(separator: " ")
            lines.append((TimeInterval(i * 10), i.isMultiple(of: 2) ? "Karan" : "Liam", "The \(mentions) again."))
        }
        let index = TranscriptIndex(ChatFixtures.transcript(lines))
        let found = index.search("quote")
        #expect(found.count == TranscriptIndex.topCount)
        // The five with the most mentions (the last five turns), earliest first.
        #expect(found.map(\.start) == [70, 80, 90, 100, 110])
    }

    @Test func timesParseAsTheTranscriptWritesThem() {
        #expect(ChatTranscript.parseTime("1:05") == 65)
        #expect(ChatTranscript.parseTime("[12:34]") == 754)
        #expect(ChatTranscript.parseTime("1:02:03") == 3723)
        #expect(ChatTranscript.parseTime("90") == 90)
        #expect(ChatTranscript.parseTime("1:75") == nil)
        #expect(ChatTranscript.parseTime("12:34pm") == nil)
        #expect(ChatTranscript.parseTime("") == nil)
        #expect(ChatFixtures.short.render(ChatFixtures.short.lines[0]) == "[0:04] Karan: The supplier quote comes on Friday.")
        let hour = ChatFixtures.transcript([(7, "Karan", "Hi.")], duration: 3_700)
        #expect(hour.render(hour.lines[0]) == "[0:00:07] Karan: Hi.")
    }

    @Test @MainActor func aRecordingsTranscriptNamesSpeakersAsTheSummaryInputs() throws {
        let h = try WP3Harness()
        let id = try h.readyRecording(turns: SeedContent.conversationB,
                                      drafts: [WP3Docs.draft("S1", 1, clean: 12, vector: nil),
                                               WP3Docs.draft("S2", 2, clean: 8, vector: nil)])
        _ = try h.store.nameSpeaker(recordingID: id, key: "S1", as: .newPerson(name: "Liam"), remember: false)
        let r = try h.store.recording(id)
        let t = ChatTranscript.make(r)
        let inputs = SummaryInputs.make(r)
        #expect(t.lines.map(\.speaker) == inputs.lines.map(\.speaker))
        #expect(t.lines.map(\.text) == inputs.lines.map(\.text))
        #expect(t.lines.map(\.start) == r.transcript?.turns.map(\.range.start))
        #expect(t.lines.map(\.end) == r.transcript?.turns.map(\.range.end))
        #expect(t.speakers == ["Liam", "Speaker 2"])
        #expect(t.title == r.displayTitle && t.id == id.uuidString && t.duration == r.duration)
        #expect(!t.lines[0].text.contains("Um,"))
    }
}
