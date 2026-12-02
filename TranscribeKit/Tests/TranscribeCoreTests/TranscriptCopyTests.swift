import Foundation
import Testing
@testable import TranscribeCore

/// Copy, share and export (redesign §5.1): the exact text every copy path writes, with the spec's samples verbatim.
@Suite("TranscriptCopy")
struct TranscriptCopyTests {
    static let locale = Locale(identifier: "en_AU")
    static let timeZone = TimeZone(secondsFromGMT: 11 * 3600)!
    /// Wed 18 Nov 2026 14:29 (+11:00).
    static let start = ISO8601DateFormatter().date(from: "2026-11-18T14:29:00+11:00")!

    static func t(_ i: Int, _ key: SpeakerKey?, _ start: Double, _ text: String, override: SpeakerKey? = nil) -> Turn {
        let words = text.split(separator: " ").enumerated().map { j, w in
            TimedWord(text: String(w), range: TimeRange(start: start + Double(j) * 0.3, end: start + Double(j) * 0.3 + 0.25))
        }
        return Turn(id: Turn.stableID(index: i), speakerKey: key,
                    range: TimeRange(start: start, end: words.last?.range.end ?? start), words: words,
                    speakerKeyOverride: override)
    }

    static func document(_ turns: [Turn]) -> TranscriptDocument {
        TranscriptDocument(words: turns.flatMap(\.words), turns: turns, asrModelID: "test")
    }

    /// Liam 1.2 s, Speaker 2 (unnamed, suggested Karan) 7.0 s, Liam 75.5 s.
    static let sample = document([
        t(0, "S1", 1.2, "Hey, Karan. Um, I just want to test out if this transcription app works."),
        t(1, "S2", 7.0, "Uh yes, testing the transcription app."),
        t(2, "S1", 75.5, "Awesome."),
    ])

    /// What the caller's `name` returns: the display name, never the suggestion.
    static func name(_ key: SpeakerKey) -> String { ["S1": "Liam", "S2": "Speaker 2", "U1": "Priya"][key] ?? key }

    static let header = TranscriptCopy.Header(title: "Weekly sync", start: start, duration: 12 * 60 + 48,
                                              speakers: ["Liam", "Speaker 2"], tags: ["Ideas", "Work"])

    static let withSpeakersAndTimes = """
    Liam · 0:01
    Hey, Karan. Um, I just want to test out if this transcription app works.

    Speaker 2 · 0:07
    Uh yes, testing the transcription app.

    Liam · 1:16
    Awesome.
    """

    static let textOnly = """
    Hey, Karan. Um, I just want to test out if this transcription app works.

    Uh yes, testing the transcription app.

    Awesome.
    """

    static let export = """
    Weekly sync
    Wed 18 Nov 2026 · 2:29 pm · 12:48
    Speakers: Liam, Speaker 2
    Tags: Ideas, Work

    Liam · 0:01
    Hey, Karan. Um, I just want to test out if this transcription app works.

    Speaker 2 · 0:07
    Uh yes, testing the transcription app.

    Liam · 1:16
    Awesome.
    """

    @Test func copyWithSpeakersAndTimesSample() {
        #expect(TranscriptCopy.body(Self.sample, style: .withSpeakersAndTimes, hideFillers: false, longForm: false,
                                    name: Self.name) == Self.withSpeakersAndTimes)
    }

    @Test func copyTextOnlySample() {
        #expect(TranscriptCopy.body(Self.sample, style: .textOnly, hideFillers: false, longForm: false,
                                    name: Self.name) == Self.textOnly)
    }

    @Test func shareAndExportSample() {
        let text = TranscriptCopy.export(Self.sample, header: Self.header, hideFillers: false, locale: Self.locale,
                                         timeZone: Self.timeZone, name: Self.name)
        #expect(text == Self.export)
        #expect(TranscriptCopy.fileName(title: "Weekly sync", start: Self.start, timeZone: Self.timeZone) == "Weekly sync.txt")
    }

    @Test func hideFillersAppliesTheFillerFilter() {
        let text = TranscriptCopy.body(Self.sample, style: .withSpeakersAndTimes, hideFillers: true, longForm: false,
                                       name: Self.name)
        #expect(text.contains("Liam · 0:01\nHey, Karan. I just want to test out if this transcription app works.\n\n"))
        #expect(text.contains("Speaker 2 · 0:07\nYes, testing the transcription app.\n\n"))
        let plain = TranscriptCopy.body(Self.sample, style: .textOnly, hideFillers: true, longForm: false, name: Self.name)
        #expect(plain == """
        Hey, Karan. I just want to test out if this transcription app works.

        Yes, testing the transcription app.

        Awesome.
        """)
    }

    @Test func untitledExportStartsWithTheDateLine() {
        var header = Self.header
        header.title = nil
        let text = TranscriptCopy.export(Self.sample, header: header, hideFillers: false, locale: Self.locale,
                                         timeZone: Self.timeZone, name: Self.name)
        #expect(text.hasPrefix("Wed 18 Nov 2026 · 2:29 pm · 12:48\nSpeakers: Liam, Speaker 2\n"))
        #expect(TranscriptCopy.fileName(title: nil, start: Self.start, timeZone: Self.timeZone) == "Transcript 2026-11-18 14.29.txt")
        header.title = "   "
        #expect(TranscriptCopy.header(header, locale: Self.locale, timeZone: Self.timeZone).hasPrefix("Wed 18 Nov 2026"))
    }

    @Test func anHourOrMoreUsesTheLongFormOnEveryLine() {
        let doc = Self.document([Self.t(0, "S1", 1.2, "Hello."), Self.t(1, "S1", 3725, "Still here.")])
        let longForm = DisplayFormat.usesLongTimes(duration: 62 * 60 + 10)
        #expect(longForm)
        #expect(TranscriptCopy.body(doc, style: .withSpeakersAndTimes, hideFillers: false, longForm: longForm,
                                    name: Self.name) == "Liam · 0:00:01\nHello.\n\nLiam · 1:02:05\nStill here.")
        // Export decides from the header's duration.
        let header = TranscriptCopy.Header(title: "Long", start: Self.start, duration: 62 * 60 + 10, speakers: ["Liam"])
        let text = TranscriptCopy.export(doc, header: header, hideFillers: false, locale: Self.locale,
                                         timeZone: Self.timeZone, name: Self.name)
        #expect(text == "Long\nWed 18 Nov 2026 · 2:29 pm · 1:02:10\nSpeakers: Liam\n\nLiam · 0:00:01\nHello.\n\nLiam · 1:02:05\nStill here.")
    }

    @Test func copyTurn() {
        #expect(TranscriptCopy.turn(text: "Uh yes, testing the transcription app.", speakerName: "Liam", start: 7.0,
                                    longForm: false) == "Liam · 0:07\nUh yes, testing the transcription app.")
        #expect(TranscriptCopy.turn(text: "Hi.", speakerName: nil, start: 7.0, longForm: true) == "0:00:07\nHi.")
    }

    @Test func speakerlessTurnsAreHeadedByTheTimeAlone() {
        let doc = Self.document([
            Self.t(0, nil, 1.2, "Hey, Karan. Um, I just want to test out if this transcription app works."),
            Self.t(1, nil, 7.0, "Uh yes, testing the transcription app."),
        ])
        let text = TranscriptCopy.body(doc, style: .withSpeakersAndTimes, hideFillers: false, longForm: false, name: Self.name)
        #expect(text.hasPrefix("0:01\nHey, Karan"))
        #expect(text.contains("\n\n0:07\nUh yes, "))
    }

    @Test func turnOverridesNameTheTurnAndEmptyTurnsAreSkipped() {
        let doc = Self.document([Self.t(0, "S1", 0, "Um uh"), Self.t(1, "S1", 2, "Over to you.", override: "U1"),
                                 Self.t(2, "S2", 4, "Thanks.")])
        #expect(TranscriptCopy.body(doc, style: .withSpeakersAndTimes, hideFillers: true, longForm: false, name: Self.name)
                == "Priya · 0:02\nOver to you.\n\nSpeaker 2 · 0:04\nThanks.")
        #expect(TranscriptCopy.body(Self.document([]), style: .textOnly, hideFillers: false, longForm: false,
                                    name: Self.name) == "")
    }

    @Test func headerLeavesOutEmptySpeakersAndTags() {
        let header = TranscriptCopy.Header(title: "Weekly sync", start: Self.start, duration: 20)
        #expect(TranscriptCopy.header(header, locale: Self.locale, timeZone: Self.timeZone)
                == "Weekly sync\nWed 18 Nov 2026 · 2:29 pm · 0:20")
        #expect(TranscriptCopy.export(Self.document([]), header: header, hideFillers: false, locale: Self.locale,
                                      timeZone: Self.timeZone, name: Self.name) == "Weekly sync\nWed 18 Nov 2026 · 2:29 pm · 0:20")
    }

    @Test(arguments: [
        ("Weekly sync", "Weekly sync.txt"),
        ("Q4: plan/budget \\ draft", "Q4- plan-budget - draft.txt"),
        ("  Padded  ", "Padded.txt"),
        (String(repeating: "a", count: 100), String(repeating: "a", count: 80) + ".txt"),
    ])
    func fileNameReplacesSeparatorsTrimsAndCutsAt80(_ title: String, _ expected: String) {
        #expect(TranscriptCopy.fileName(title: title, start: Self.start, timeZone: Self.timeZone) == expected)
    }

    @Test func fileNameOfAnUntitledRecordingUsesTheGivenTimeZone() {
        #expect(TranscriptCopy.fileName(title: nil, start: Self.start, timeZone: TimeZone(secondsFromGMT: 0)!)
                == "Transcript 2026-11-18 03.29.txt")
        #expect(TranscriptCopy.fileName(title: "///", start: Self.start, timeZone: Self.timeZone) == "---.txt")
        #expect(TranscriptCopy.fileName(title: "", start: Self.start, timeZone: Self.timeZone) == "Transcript 2026-11-18 14.29.txt")
    }

    @Test func copyFormatTitlesAndStyles() {
        #expect(CopyFormat.allCases.map(\.title) == ["Off", "Text only", "With speakers and times"])
        #expect(CopyFormat.allCases.map(\.rawValue) == ["off", "textOnly", "withSpeakers"], "stored values unchanged")
        #expect(CopyFormat.off.style == nil)
        #expect(CopyFormat.textOnly.style == .textOnly)
        #expect(CopyFormat.withSpeakers.style == .withSpeakersAndTimes)
    }
}

@Suite("DisplayFormat: turn times")
struct TurnTimeTests {
    @Test(arguments: [
        (7.0, false, "0:07"), (768.0, false, "12:48"), (75.5, false, "1:16"), (75.49, false, "1:15"), (1.2, false, "0:01"),
        (7.0, true, "0:00:07"), (3725.0, true, "1:02:05"), (3725.0, false, "1:02:05"), (-2.0, false, "0:00"),
    ])
    func turnTimeRoundsToTheNearestSecond(_ t: Double, _ longForm: Bool, _ expected: String) {
        #expect(DisplayFormat.turnTime(t, longForm: longForm) == expected)
    }

    @Test func usesLongTimesFromAnHour() {
        #expect(!DisplayFormat.usesLongTimes(duration: 3599.9))
        #expect(DisplayFormat.usesLongTimes(duration: 3600))
        #expect(DisplayFormat.usesLongTimes(duration: 62 * 60))
    }
}
