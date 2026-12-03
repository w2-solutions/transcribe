import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeKit

/// A recording's summary inputs and their hash (`summaries.md` "Inputs"): what every device renders from the same
/// synced data, so the hash agrees everywhere.
@Suite("Summary inputs")
@MainActor
struct SummaryInputTests {
    static let start = ISO8601DateFormatter().date(from: "2026-12-03T09:30:00+11:00")!

    static func t(_ i: Int, _ key: SpeakerKey?, _ text: String, override: SpeakerKey? = nil) -> Turn {
        let begin = Double(i) * 5
        let words = text.split(separator: " ").enumerated().map { j, w in
            TimedWord(text: String(w), range: TimeRange(start: begin + Double(j) * 0.3, end: begin + Double(j) * 0.3 + 0.25))
        }
        return Turn(id: Turn.stableID(index: i), speakerKey: key, range: TimeRange(start: begin, end: begin + 4),
                    words: words, speakerKeyOverride: override)
    }

    /// Liam named, Karan auto-labelled, Speaker 3 unnamed, Speaker 4 suggested as Karan; fillers, a filler-only turn,
    /// a turn moved to Speaker 3 and a turn with no speaker.
    final class Fixture {
        let container: ModelContainer
        let recording: Recording
        let liam: VoiceProfile
        @MainActor init(turns: [Turn]? = nil) throws {
            container = try ModelContainerFactory.make(inMemory: true, url: nil)
            let context = container.mainContext
            let r = Recording(id: UUID(), createdAt: SummaryInputTests.start, audioFileName: "a.wav", source: .microphone)
            context.insert(r)
            liam = VoiceProfile(name: "Liam", colourSlot: 0, embeddingModelKey: "test", now: SummaryInputTests.start)
            let karan = VoiceProfile(name: "Karan", colourSlot: 1, embeddingModelKey: "test", now: SummaryInputTests.start)
            context.insert(liam)
            context.insert(karan)
            let s1 = RecordingSpeaker(key: "S1", ordinal: 1, colourSlot: 0)
            s1.profile = liam
            s1.label = .named
            let s2 = RecordingSpeaker(key: "S2", ordinal: 2, colourSlot: 1)
            s2.profile = karan
            s2.label = .autoLabelled
            let s3 = RecordingSpeaker(key: "S3", ordinal: 3, colourSlot: 2)
            let s4 = RecordingSpeaker(key: "S4", ordinal: 4, colourSlot: 3)
            s4.label = .suggested
            s4.suggestedProfileID = karan.id
            for s in [s1, s2, s3, s4] { context.insert(s) }
            r.speakers = [s1, s2, s3, s4]
            let turns = turns ?? [
                SummaryInputTests.t(0, "S1", "Hey, Karan. Um, can you hear me?"),
                SummaryInputTests.t(1, "S2", "Uh yes, loud and clear."),
                SummaryInputTests.t(2, "S3", "Um."),
                SummaryInputTests.t(3, "S4", "We should ship on Friday."),
                SummaryInputTests.t(4, "S1", "Thanks, all.", override: "S3"),
                SummaryInputTests.t(5, nil, "Okay."),
            ]
            r.transcriptData = try TranscriptDocument(words: turns.flatMap(\.words), turns: turns, asrModelID: "test").encoded()
            recording = r
            try context.save()
        }

        func setTurns(_ edit: (inout [Turn]) -> Void) throws {
            var doc = try #require(recording.transcript)
            edit(&doc.turns)
            recording.transcriptData = try doc.encoded()
        }
    }

    static let goldenText = """
    Liam: Hey, Karan. Can you hear me?
    Karan: Yes, loud and clear.
    Speaker 4: We should ship on Friday.
    Speaker 3: Thanks, all.
    Speaker: Okay.
    """

    @Test func golden() throws {
        let f = try Fixture()
        let input = SummaryInputs.make(f.recording)
        #expect(input.text == Self.goldenText)
        #expect(input.language == nil)
        #expect(SummaryInput.version == 1)
        // sha256("v1\n" + "" + "\n" + lines), first 32 hex digits (worked out outside Swift).
        #expect(input.hash == "h1:0dfea9ccc68090719dc9b1a071ff0881")
    }

    @Test func theSourceRendersOffTheMainActor() async throws {
        let f = try Fixture()
        let source = SummaryInputs.source(f.recording)
        // The hash cache decodes and renders off the main actor: the same lines and hash as the golden.
        let input = await Task.detached { SummaryInputs.make(source) }.value
        #expect(input.text == Self.goldenText)
        #expect(input.hash == "h1:0dfea9ccc68090719dc9b1a071ff0881")
    }

    @Test func fillerWordsAreAlwaysRemovedWhateverTheSetting() throws {
        let withFillers = try Fixture()
        let without = try Fixture(turns: [
            Self.t(0, "S1", "Hey, Karan. Can you hear me?"),
            Self.t(1, "S2", "Yes, loud and clear."),
            Self.t(3, "S4", "We should ship on Friday."),
            Self.t(4, "S1", "Thanks, all.", override: "S3"),
            Self.t(5, nil, "Okay."),
        ])
        // The inputs never read the user's filler setting: the text with fillers hashes as the text without them.
        #expect(SummaryInputs.make(withFillers.recording).hash == SummaryInputs.make(without.recording).hash)
        #expect(!SummaryInputs.make(withFillers.recording).text.localizedCaseInsensitiveContains("um"))
        // A turn left with no text (only a filler) is left out.
        #expect(SummaryInputs.make(withFillers.recording).lines.count == 5)
    }

    @Test func theTitleIsNotAnInput() throws {
        let f = try Fixture()
        let before = SummaryInputs.make(f.recording).hash
        f.recording.title = "Weekly sync"
        f.recording.autoTitle = "Launch plan"
        #expect(SummaryInputs.make(f.recording).hash == before)
    }

    @Test func aRenameChangesTheHash() throws {
        let f = try Fixture()
        let before = SummaryInputs.make(f.recording).hash
        f.liam.name = "William"
        let after = SummaryInputs.make(f.recording)
        #expect(after.hash != before)
        #expect(after.lines.first?.rendered == "William: Hey, Karan. Can you hear me?")
    }

    @Test func aTurnReassignmentChangesTheHash() throws {
        let f = try Fixture()
        let before = SummaryInputs.make(f.recording).hash
        try f.setTurns { $0[3].speakerKeyOverride = "S2" }
        let after = SummaryInputs.make(f.recording)
        #expect(after.hash != before)
        #expect(after.lines[2].rendered == "Karan: We should ship on Friday.")
    }

    @Test func thePinnedLanguageChangesTheHash() throws {
        let f = try Fixture()
        f.recording.languageRaw = "fr"
        let input = SummaryInputs.make(f.recording)
        #expect(input.language == "fr")
        #expect(input.hash == "h1:7b6a9fb93ac40f61abf6d2466f54cf72")
    }

    @Test func speakerNIsNeverLocalised() throws {
        let f = try Fixture()
        let lines = SummaryInputs.make(f.recording).lines.map(\.speaker)
        // Unnamed and suggested speakers are the fixed English "Speaker N" (a suggestion is never used), and a turn
        // with no speaker is "Speaker", in any locale.
        #expect(lines == ["Liam", "Karan", "Speaker 4", "Speaker 3", "Speaker"])
        #expect(SummaryInputs.unknownSpeakerName == "Speaker")
    }

    @Test func linesAreInCanonicalComposition() throws {
        let f = try Fixture()
        f.liam.name = "Sine\u{301}ad"                  // decomposed é
        let first = try #require(SummaryInputs.make(f.recording).lines.first)
        #expect(Array(first.rendered.unicodeScalars.prefix(6)).map(\.value) == Array("Sinéad".unicodeScalars).map(\.value))
        let composed = try Fixture()
        composed.liam.name = "Sinéad"
        #expect(SummaryInputs.make(f.recording).hash == SummaryInputs.make(composed.recording).hash)
    }

    /// Two speakers on one key (two devices separated the recording again at once and sync kept both sets): the one
    /// with the smallest id names it, whatever order the store holds them in, and naming, the transcript, copied text
    /// and the summary's inputs all take that same one (M11 review).
    @Test(arguments: [false, true], [false, true])
    func twoSpeakersOnOneKeyResolveToTheSmallestIDWhateverTheOrder(duplicateIsSmaller: Bool, duplicateFirst: Bool) throws {
        let f = try Fixture()
        let context = f.container.mainContext
        let original = try #require(f.recording.speakers.first { $0.key == "S1" })
        // The original keeps its random id; the duplicate's is below or above every possible one.
        let id = duplicateIsSmaller ? UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
                                    : UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
        let bo = VoiceProfile(name: "Bo", colourSlot: 2, embeddingModelKey: "test", now: Self.start)
        context.insert(bo)
        let duplicate = RecordingSpeaker(id: id, key: "S1", ordinal: original.ordinal, colourSlot: 0)
        duplicate.profile = bo
        duplicate.label = .named
        context.insert(duplicate)
        f.recording.speakers = duplicateFirst ? [duplicate] + f.recording.speakers : f.recording.speakers + [duplicate]
        try context.save()

        let winner = duplicateIsSmaller ? duplicate : original
        let expected = duplicateIsSmaller ? "Bo" : "Liam"
        #expect(f.recording.speaker("S1")?.id == winner.id)
        #expect(SummaryInputs.make(f.recording).lines.first?.speaker == expected)
        #expect(SummaryInputs.source(f.recording).names["S1"] == expected)
        #expect(RecordingText.names(f.recording)("S1") == expected)
        let view = TranscriptViewState(recording: f.recording, document: f.recording.transcript, profileNames: [:])
        #expect(view.speaker("S1")?.name == expected)
        #expect(view.speaker(forTurn: 0)?.name == expected)

        // The same recording with the speakers the other way round renders the same lines and hash.
        let before = SummaryInputs.make(f.recording)
        f.recording.speakers = Array(f.recording.speakers.reversed())
        try context.save()
        #expect(SummaryInputs.make(f.recording) == before)
        #expect(f.recording.speaker("S1")?.id == winner.id)

        // Renaming the speaker that names the key (what naming resolves) changes the inputs.
        try #require(f.recording.speaker("S1")).profile?.name = "Sam"
        let renamed = SummaryInputs.make(f.recording)
        #expect(renamed.hash != before.hash)
        #expect(renamed.lines.first?.speaker == "Sam")
    }

    @Test func aTurnsLineBreaksBecomeSpaces() {
        let input = SummaryInput.make(turns: [(speaker: "Liam", text: "First line\nsecond   line ")], language: nil)
        #expect(input.text == "Liam: First line second line")
    }
}
