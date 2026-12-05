import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeKit

/// A stored recording as text (redesign §5.1): display names, suggestions never printed, the export header and the
/// file name.
@Suite("Recording text")
@MainActor
struct RecordingTextTests {
    static let locale = Locale(identifier: "en_AU")
    static let timeZone = TimeZone(secondsFromGMT: 11 * 3600)!
    static let start = ISO8601DateFormatter().date(from: "2026-11-18T14:29:00+11:00")!

    static func t(_ i: Int, _ key: SpeakerKey?, _ start: Double, _ text: String, override: SpeakerKey? = nil) -> Turn {
        let words = text.split(separator: " ").enumerated().map { j, w in
            TimedWord(text: String(w), range: TimeRange(start: start + Double(j) * 0.3, end: start + Double(j) * 0.3 + 0.25))
        }
        return Turn(id: Turn.stableID(index: i), speakerKey: key,
                    range: TimeRange(start: start, end: words.last?.range.end ?? start), words: words,
                    speakerKeyOverride: override)
    }

    static let document: TranscriptDocument = {
        let turns = [
            t(0, "S1", 1.2, "Hey, Karan. Um, I just want to test out if this transcription app works."),
            t(1, "S2", 7.0, "Uh yes, testing the transcription app."),
            t(2, "S1", 75.5, "Awesome."),
        ]
        return TranscriptDocument(words: turns.flatMap(\.words), turns: turns, asrModelID: "test")
    }()

    /// The 5.1 sample: Liam named, Speaker 2 unnamed with a suggestion of Karan, 12:48 long, "Weekly sync".
    final class Fixture {
        let container: ModelContainer
        let recording: Recording
        let tags: [Folder]
        let karan: VoiceProfile
        @MainActor init(title: String? = "Weekly sync", duration: Double = 12 * 60 + 48) throws {
            container = try ModelContainerFactory.make(inMemory: true, url: nil)
            let context = container.mainContext
            let r = Recording(id: UUID(), createdAt: RecordingTextTests.start, audioFileName: "a.wav", source: .microphone)
            r.title = title
            r.duration = duration
            context.insert(r)
            let liam = VoiceProfile(name: "Liam", colourSlot: 0, embeddingModelKey: "test", now: RecordingTextTests.start)
            karan = VoiceProfile(name: "Karan", colourSlot: 1, embeddingModelKey: "test", now: RecordingTextTests.start)
            context.insert(liam)
            context.insert(karan)
            let s1 = RecordingSpeaker(key: "S1", ordinal: 1, colourSlot: 0)
            s1.profile = liam
            s1.label = .named
            let s2 = RecordingSpeaker(key: "S2", ordinal: 2, colourSlot: 1)
            s2.label = .suggested
            s2.suggestedProfileID = karan.id
            context.insert(s1)
            context.insert(s2)
            r.speakers = [s1, s2]
            let work = Folder(name: "Work", createdAt: RecordingTextTests.start)
            let ideas = Folder(name: "Ideas", createdAt: RecordingTextTests.start.addingTimeInterval(60))
            context.insert(work)
            context.insert(ideas)
            tags = [work, ideas]
            recording = r
            try context.save()
        }
    }

    @Test func copyNamesSpeakersByDisplayNameAndNeverPrintsASuggestion() throws {
        let f = try Fixture()
        let text = RecordingText.copy(f.recording, document: Self.document, style: .withSpeakersAndTimes, hideFillers: false)
        #expect(text == """
        Liam · 0:01
        Hey, Karan. Um, I just want to test out if this transcription app works.

        Speaker 2 · 0:07
        Uh yes, testing the transcription app.

        Liam · 1:16
        Awesome.
        """)
        #expect(!text.contains("Karan?") && !text.contains("Karan ·"))
        #expect(RecordingText.copy(f.recording, document: Self.document, style: .textOnly, hideFillers: true)
                == "Hey, Karan. I just want to test out if this transcription app works.\n\nYes, testing the transcription app.\n\nAwesome.")
    }

    @Test func autoLabelledNamesPrintPlainlyAndOverridesNameTheTurn() throws {
        let f = try Fixture()
        let s2 = try #require(f.recording.speaker("S2"))
        s2.profile = f.karan
        s2.label = .autoLabelled
        let u1 = RecordingSpeaker(key: "U1", ordinal: 3, colourSlot: 2)
        u1.nameSnapshot = "Priya"
        f.container.mainContext.insert(u1)
        f.recording.speakers.append(u1)
        let turns = [Self.t(0, "S1", 1, "One."), Self.t(1, "S2", 3, "Two.", override: "U1"), Self.t(2, "S2", 5, "Three.")]
        let doc = TranscriptDocument(words: turns.flatMap(\.words), turns: turns, asrModelID: "test")
        #expect(RecordingText.copy(f.recording, document: doc, style: .withSpeakersAndTimes, hideFillers: false)
                == "Liam · 0:01\nOne.\n\nPriya · 0:03\nTwo.\n\nKaran · 0:05\nThree.")
    }

    @Test func exportSampleWithHeaderAndFileName() throws {
        let f = try Fixture()
        let export = RecordingText.export(f.recording, document: Self.document, tags: f.tags, hideFillers: false,
                                          locale: Self.locale, timeZone: Self.timeZone)
        #expect(export.fileName == "Weekly sync.txt")
        #expect(export.text == """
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
        """)
    }

    @Test func untitledExportFileName() throws {
        let f = try Fixture(title: nil)
        let export = RecordingText.export(f.recording, document: Self.document, tags: [], hideFillers: false,
                                          locale: Self.locale, timeZone: Self.timeZone)
        #expect(export.fileName == "Transcript 2026-11-18 14.29.txt")
        #expect(export.text.hasPrefix("Wed 18 Nov 2026 · 2:29 pm · 12:48\nSpeakers: Liam, Speaker 2\n\nLiam · 0:01\n"))
    }

    /// An untitled recording with an automatic title exports under it (`summaries.md` "Titles": the effective title).
    @Test func anAutomaticTitleNamesTheExportOfAnUntitledRecording() throws {
        let f = try Fixture(title: nil)
        f.recording.autoTitle = "Testing the app: take 1"
        let export = RecordingText.export(f.recording, document: Self.document, tags: [], hideFillers: false,
                                          locale: Self.locale, timeZone: Self.timeZone)
        #expect(export.fileName == "Testing the app- take 1.txt")
        #expect(export.text.hasPrefix("Testing the app: take 1\nWed 18 Nov 2026 · 2:29 pm · 12:48\nSpeakers: Liam, Speaker 2\n\n"))
        #expect(RecordingText.header(f.recording, document: Self.document, tags: []).title == "Testing the app: take 1")
    }

    /// A typed title wins over the automatic one in the export.
    @Test func aTypedTitleWinsOverTheAutomaticOneInTheExport() throws {
        let f = try Fixture()
        f.recording.autoTitle = "Testing the app"
        let export = RecordingText.export(f.recording, document: Self.document, tags: [], hideFillers: false,
                                          locale: Self.locale, timeZone: Self.timeZone)
        #expect(export.fileName == "Weekly sync.txt")
        #expect(export.text.hasPrefix("Weekly sync\n") && !export.text.contains("Testing the app"))
    }

    @Test func rowTextAndTagOptionsReadTheStoredModels() throws {
        let f = try Fixture()
        #expect(LibraryRowText.speakers(of: f.recording) == "Liam", "Speaker 2 has no clean speech in the fixture")
        try #require(f.recording.speaker("S2")).cleanSeconds = 8
        #expect(LibraryRowText.speakers(of: f.recording) == "Liam and 1 other", "the suggestion is never printed")
        let option = TagOption(f.tags[0], count: 2, isApplied: true)
        #expect(option.id == f.tags[0].id && option.name == "Work" && option.count == 2 && option.isApplied)
        #expect(option.createdAt == f.tags[0].createdAt)
    }

    @Test func headerListsOnlySpeakersWithTurns() throws {
        let f = try Fixture()
        let turns = [Self.t(0, "S2", 1, "Only me.")]
        let doc = TranscriptDocument(words: turns.flatMap(\.words), turns: turns, asrModelID: "test")
        #expect(RecordingText.header(f.recording, document: doc, tags: []).speakers == ["Speaker 2"])
    }

    @Test func anHourLongRecordingUsesLongTimes() throws {
        let f = try Fixture(duration: 62 * 60 + 10)
        let text = RecordingText.copy(f.recording, document: Self.document, style: .withSpeakersAndTimes, hideFillers: false)
        #expect(text.hasPrefix("Liam · 0:00:01\n"))
        #expect(text.contains("Liam · 0:01:16\nAwesome."))
        let turn = Self.document.turns[1]
        #expect(RecordingText.copyTurn(f.recording, turn: turn, hideFillers: false)
                == "Speaker 2 · 0:00:07\nUh yes, testing the transcription app.")
    }

    @Test func exportWritesAUTF8FileNamedLikeTheTitle() throws {
        try Self.withOwnExportsFolder { root in
            let id = UUID()
            let export = TranscriptExport(fileName: "Café notes.txt", text: "Liam · 0:01\nSalut, ça va ?", recordingID: id)
            let url = try export.writeTemporaryFile()
            #expect(url.lastPathComponent == "Café notes.txt")
            #expect(url.path.hasPrefix(root.appendingPathComponent(id.uuidString).path), "under the recording's folder")
            #expect(try String(contentsOf: url, encoding: .utf8) == export.text)
            let second = try export.writeTemporaryFile()
            #expect(second != url, "two exports never overwrite each other")
        }
    }

    @Test func exportCarriesItsRecording() throws {
        let f = try Fixture()
        let export = RecordingText.export(f.recording, document: Self.document, tags: [], hideFillers: false)
        #expect(export.recordingID == f.recording.id)
    }

    /// Share and Export leave no copy of a transcript behind once its recording is deleted, and none across launches.
    @Test func exportFilesGoWithTheirRecordingAndAtLaunch() throws {
        try Self.withOwnExportsFolder { root in
            let kept = UUID(), deleted = UUID()
            let keptURL = try TranscriptExport(fileName: "a.txt", text: "a", recordingID: kept).writeTemporaryFile()
            let goneURL = try TranscriptExport(fileName: "b.txt", text: "b", recordingID: deleted).writeTemporaryFile()
            TranscriptExport.removeTemporaryFiles(recordingID: deleted)
            #expect(!FileManager.default.fileExists(atPath: goneURL.path))
            #expect(FileManager.default.fileExists(atPath: keptURL.path), "another recording's files stay")

            let legacy = root.deletingLastPathComponent().appendingPathComponent("Export-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
            TranscriptExport.removeAllTemporaryFiles()
            #expect(!FileManager.default.fileExists(atPath: root.path))
            #expect(!FileManager.default.fileExists(atPath: legacy.path), "earlier builds' Export-<id> folders go too")
        }
    }

    @Test func deletingARecordingDeletesItsSharedFiles() throws {
        try Self.withOwnExportsFolder { _ in
            let h = try WP3Harness()
            defer { h.cleanup() }
            let id = try h.queuedRecording()
            let export = RecordingText.export(try h.recording(id), document: Self.document, tags: [], hideFillers: false)
            let url = try export.writeTemporaryFile()
            try h.store.delete(id: id)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// Runs `body` with `TranscriptExport.temporaryRoot` in a fresh folder of its own, removed afterwards.
    static func withOwnExportsFolder(_ body: (URL) throws -> Void) throws {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecordingTextTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let root = parent.appendingPathComponent("Exports", isDirectory: true)
        try TranscriptExport.$temporaryRootOverride.withValue(root) { try body(root) }
    }
}
