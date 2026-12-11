import Foundation
import SwiftData
import os
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit
import TranscribeMCP
@testable import TranscribeMCPHost

@Suite("MCP: library reader")
@MainActor
struct LibraryReaderTests {
    let container: ModelContainer
    let paths: AppPaths
    let reader: LibraryReader

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true, url: nil)
        paths = AppPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent("mcp-reader-\(UUID().uuidString)", isDirectory: true))
        reader = LibraryReader(container: container)
    }

    func seed(_ name: SeedName) throws {
        try Seeds.apply(name, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
    }

    func all(_ q: MCPRecordingQuery = MCPRecordingQuery()) async throws -> MCPRecordingPage {
        try await reader.recordings(q)
    }

    // MARK: D12: run these first

    /// The reader's own context sees what the main context saved, including saves made after the reader's first
    /// fetch (changed values and deletes, not only new rows).
    @Test func readerSeesMainContextSaves() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        #expect(try await all().total == 0)
        try seed(.library)
        #expect(try await all().items.map(\.id) == [Seeds.ID.recordingA, Seeds.ID.recordingB, Seeds.ID.recordingC])
        #expect(try await reader.transcript(id: Seeds.ID.recordingB)?.summary.title != "Renamed")

        let context = container.mainContext
        let recordings = try context.fetch(FetchDescriptor<Recording>())
        let b = try #require(recordings.first { $0.id == Seeds.ID.recordingB })
        b.title = "Renamed"
        let karan = try #require(try context.fetch(FetchDescriptor<VoiceProfile>()).first { $0.name == "Karan" })
        karan.name = "Karan S"
        context.delete(try #require(recordings.first { $0.id == Seeds.ID.recordingC }))
        try context.save()

        let page = try await all()
        #expect(page.items.map(\.id) == [Seeds.ID.recordingA, Seeds.ID.recordingB])
        #expect(page.items[1].title == "Renamed")
        #expect(page.items[1].speakers.map(\.name) == ["Liam", "Karan S"])
        #expect(try await reader.transcript(id: Seeds.ID.recordingB)?.summary.title == "Renamed")
        #expect(try await reader.transcript(id: Seeds.ID.recordingC) == nil)
    }

    /// The same on an on-disk store, as the app opens it: a reader that fetched an empty library before the seed (the
    /// server starts in `App.init`, before `onLaunch` seeds) sees the seeded and saved recordings afterwards.
    @Test func readerSeesMainContextSavesOnDisk() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        let disk = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL)
        let reader = LibraryReader(container: disk)
        #expect(try await reader.recordings(MCPRecordingQuery()).total == 0)
        try Seeds.apply(.library, context: disk.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        #expect(try await reader.recordings(MCPRecordingQuery()).items.map(\.id)
                == [Seeds.ID.recordingA, Seeds.ID.recordingB, Seeds.ID.recordingC])
        // A reader made after the save sees them too.
        #expect(try await LibraryReader(container: disk).recordings(MCPRecordingQuery()).total == 3)
    }

    /// The reader's kept context follows rows that are deleted and then created again with the same ids (a re-seed,
    /// or a recording deleted and synced back), in memory and on disk.
    @Test(arguments: [false, true])
    func readerSeesRowsRecreatedWithTheSameIDs(onDisk: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        let store = onDisk ? try ModelContainerFactory.make(inMemory: false, url: paths.storeURL) : container
        let reader = LibraryReader(container: store)
        try Seeds.apply(.library, context: store.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        #expect(try await reader.recordings(MCPRecordingQuery()).total == 3)
        try Seeds.wipe(store.mainContext)
        #expect(try await reader.recordings(MCPRecordingQuery()).total == 0)
        try Seeds.apply(.library, context: store.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        #expect(try await reader.recordings(MCPRecordingQuery()).total == 3)
        #expect(try await reader.transcript(id: Seeds.ID.recordingA)?.summary.id == Seeds.ID.recordingA)
    }

    @Test func fetchRunsOffMainThread() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        #expect(pthread_main_np() != 0)   // the caller is on the main thread
        _ = try await all()
        #expect(await reader._isOnMainThread() == false)
        #expect(await reader.contextMadeOnMainThread == false)
    }

    // MARK: Listing

    @Test func libraryListsThreeReadyNewestFirst() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let page = try await all()
        #expect(page.total == 3)
        #expect(page.items.map(\.id) == [Seeds.ID.recordingA, Seeds.ID.recordingB, Seeds.ID.recordingC])
        #expect(page.items.map(\.duration) == [20, 24, 768])
        #expect(page.items[0].createdAt == Seeds.Dates.a)
        let second = try await all(MCPRecordingQuery(offset: 1, limit: 1))
        #expect(second.total == 3 && second.items.map(\.id) == [Seeds.ID.recordingB])
        #expect(try await all(MCPRecordingQuery(offset: 5)).items.isEmpty)
    }

    @Test(arguments: [SeedName.processingHeld, .failedProcessing])
    func processingAndFailedExcluded(_ name: SeedName) async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(name)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 1)
        let page = try await all()
        #expect(page.total == 0 && page.items.isEmpty)
    }

    @Test func askKaranSpeakerIsSuggestedWithGuess() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.askKaran)
        let d = try #require(try await all().items.first { $0.id == Seeds.ID.recordingD })
        #expect(d.speakers.map(\.key) == ["S1", "S2"])
        let s2 = d.speakers[1]
        #expect(s2.status == .suggested && s2.suggestedName == "Karan" && s2.name == "Speaker 2" && !s2.isUser)
        #expect(d.speakers[0].status == .autoLabelled && d.speakers[0].suggestedName == nil)
    }

    @Test func namedAndAutoLabelledStatuses() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let items = try await all().items
        #expect(items[0].speakers.map(\.status) == [.autoLabelled, .autoLabelled])   // A
        #expect(items[0].speakers.map(\.name) == ["Liam", "Karan"])
        #expect(items[1].speakers.map(\.status) == [.named, .named])                 // B
        #expect(items[2].speakers.map(\.status) == [.named, .unnamed])               // C
        #expect(items[2].speakers.map(\.name) == ["Liam", "Speaker 2"])
    }

    @Test func isUserFromIsMe() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let b = try await all().items[1]
        #expect(b.speakers.map(\.isUser) == [true, false])
    }

    @Test func queryNeedsEveryTerm() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        #expect(try await all(MCPRecordingQuery(terms: ["budget", "finance"])).items.map(\.id) == [Seeds.ID.recordingC])
        #expect(try await all(MCPRecordingQuery(terms: ["budget", "karan"])).total == 0)
        #expect(try await all(MCPRecordingQuery(terms: ["transcription"])).items.map(\.id) == [Seeds.ID.recordingB])
        #expect(try await all(MCPRecordingQuery(terms: ["karan"])).items.map(\.id) == [Seeds.ID.recordingA, Seeds.ID.recordingB])
        // A title the user set counts even before searchText is rebuilt.
        let c = try #require(try container.mainContext.fetch(FetchDescriptor<Recording>()).first { $0.id == Seeds.ID.recordingC })
        c.title = "Quarterly Planning"
        try container.mainContext.save()
        #expect(try await all(MCPRecordingQuery(terms: ["quarterly", "finance"])).items.map(\.id) == [Seeds.ID.recordingC])
    }

    @Test func speakerFilterIgnoresGuesses() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.askKaran)
        // D has Karan only as a suggestion ("Is this Karan?"), so it is not listed.
        #expect(try await all(MCPRecordingQuery(speaker: "KAR")).items.map(\.id) == [Seeds.ID.recordingA, Seeds.ID.recordingB])
        #expect(try await all(MCPRecordingQuery(speaker: "liam")).total == 4)
        #expect(try await all(MCPRecordingQuery(speaker: "Speaker 2")).total == 0)
        #expect(try await all(MCPRecordingQuery(speaker: "   ")).total == 4)
    }

    @Test func dateFilter() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let day = Calendar.current.startOfDay(for: Seeds.Dates.a)            // Wed 18 Nov
        let next = Calendar.current.date(byAdding: .day, value: 1, to: day)!
        #expect(try await all(MCPRecordingQuery(from: day, to: next)).items.map(\.id) == [Seeds.ID.recordingA, Seeds.ID.recordingB])
        #expect(try await all(MCPRecordingQuery(to: day)).items.map(\.id) == [Seeds.ID.recordingC])
        #expect(try await all(MCPRecordingQuery(from: Seeds.Dates.a)).items.map(\.id) == [Seeds.ID.recordingA])   // inclusive
        #expect(try await all(MCPRecordingQuery(to: Seeds.Dates.a)).items.map(\.id) == [Seeds.ID.recordingB, Seeds.ID.recordingC])
    }

    @Test func tagsDeviceLanguageFilled() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let context = container.mainContext
        let recordings = try context.fetch(FetchDescriptor<Recording>())
        let a = try #require(recordings.first { $0.id == Seeds.ID.recordingA })
        a.languageRaw = "en"
        a.captureChannel = CaptureChannel.mac
        try #require(recordings.first { $0.id == Seeds.ID.recordingB }).captureChannel = CaptureChannel.iphone
        try context.save()
        let items = try await all().items
        #expect(items[0].tags == ["💼 Work"] && items[0].language == "en" && items[0].device == "Mac")
        // B has two tags, in display order (by name); C has none.
        #expect(items[1].tags == ["💡 Ideas", "💼 Work"] && items[1].language == nil && items[1].device == "iPhone")
        #expect(items[2].tags.isEmpty && items[2].device == nil)
        #expect(try await reader.transcript(id: Seeds.ID.recordingB)?.summary.tags == ["💡 Ideas", "💼 Work"])
    }

    // MARK: Tags

    /// `tag` is a whole tag name, case and surrounding spaces ignored, and ANDs with the other filters.
    @Test func tagFilter() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        #expect(try await all(MCPRecordingQuery(tag: "work")).items.map(\.id) == [Seeds.ID.recordingA, Seeds.ID.recordingB])
        #expect(try await all(MCPRecordingQuery(tag: "  IDEAS ")).items.map(\.id) == [Seeds.ID.recordingB])
        #expect(try await all(MCPRecordingQuery(tag: "Wor")).total == 0, "the whole name, not part of it")
        #expect(try await all(MCPRecordingQuery(tag: "work", limit: 1)).total == 2)
        let day = Calendar.current.startOfDay(for: Seeds.Dates.a)
        #expect(try await all(MCPRecordingQuery(to: day, tag: "Work")).total == 0)
        #expect(try await all(MCPRecordingQuery(terms: ["budget"], tag: "Work")).items.allSatisfy { $0.tags.contains("💼 Work") })
        // The name with its emoji works too, and a different emoji still finds the tag by its title.
        #expect(try await all(MCPRecordingQuery(tag: "💼 work")).items.map(\.id) == [Seeds.ID.recordingA, Seeds.ID.recordingB])
        #expect(try await all(MCPRecordingQuery(tag: "📁 Ideas")).items.map(\.id) == [Seeds.ID.recordingB])
        // An empty tag reads as no tag.
        #expect(try await all(MCPRecordingQuery(tag: "  ")).total == 3)
    }

    /// A tag that exists but is on no finished recording is an ordinary empty page; a name no tag has comes back with
    /// every tag's name, in display order, so Claude can try again.
    @Test func anUnknownTagListsTheTagsThereAre() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        #expect(try await all(MCPRecordingQuery(tag: "Work")).knownTags == [])
        try seed(.library)
        let personal = try await all(MCPRecordingQuery(tag: "personal"))
        #expect(personal.total == 0 && personal.knownTags == nil)
        let unknown = try await all(MCPRecordingQuery(tag: "Wrok"))
        #expect(unknown.total == 0 && unknown.items.isEmpty && unknown.knownTags == ["💡 Ideas", "Personal", "💼 Work"])
        #expect(try await all(MCPRecordingQuery(terms: ["budget"])).knownTags == nil)
    }

    /// A recording no V6 device has tagged yet reads its folder as its tag; ids of tags that have not arrived are
    /// skipped; two same-name tags (before a sync repairs them) are one name, and a tag filter finds both.
    @Test func derivedAndUnresolvedAndSameNameTags() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let context = container.mainContext
        let recordings = try context.fetch(FetchDescriptor<Recording>())
        let tags = try context.fetch(FetchDescriptor<Folder>())
        let personal = try #require(tags.first { $0.id == Seeds.ID.tagPersonal })
        let c = try #require(recordings.first { $0.id == Seeds.ID.recordingC })
        c.folder = personal
        try context.save()
        #expect(c.tagIDs == nil)
        #expect(try await all(MCPRecordingQuery(tag: "Personal")).items.map(\.id) == [Seeds.ID.recordingC])
        #expect(try await all().items.last?.tags == ["Personal"])

        let twin = Folder(name: "work ", createdAt: Seeds.Dates.c)
        context.insert(twin)
        c.tagIDs = [twin.id, UUID()]
        let b = try #require(recordings.first { $0.id == Seeds.ID.recordingB })
        b.tagIDs = (b.tagIDs ?? []) + [twin.id]
        try context.save()
        let work = try await all(MCPRecordingQuery(tag: "WORK"))
        #expect(work.items.map(\.id) == [Seeds.ID.recordingA, Seeds.ID.recordingB, Seeds.ID.recordingC])
        #expect(work.items[1].tags == ["💡 Ideas", "💼 Work"], "one name for the two same-title tags")
        #expect(work.items[2].tags == ["work "], "the tag that has not arrived is skipped")
        let unknown = try await all(MCPRecordingQuery(tag: "nope"))
        #expect(unknown.knownTags == ["💡 Ideas", "Personal", "💼 Work"])
    }

    @Test func transcriptForNotReadyIsNil() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.processingHeld)
        #expect(try await reader.transcript(id: Seeds.ID.recordingE) == nil)
        #expect(try await reader.transcript(id: UUID()) == nil)
        try seed(.library)
        let b = try #require(try await reader.transcript(id: Seeds.ID.recordingB))
        #expect(b.document.turns.count == 4 && b.summary.speakers.map(\.name) == ["Liam", "Karan"])
        #expect(b.document.turns.first?.text.hasPrefix("Hey, Karan.") == true)
    }

    @Test func snippetOnlyWithTerms() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        #expect(try await all().items.allSatisfy { $0.snippet == nil })
        let c = try #require(try await all(MCPRecordingQuery(terms: ["finance", "budget"])).items.first)
        let snippet = try #require(c.snippet)
        #expect(snippet.text == "The budget sheet still needs the new rates from the finance team.")
        #expect(snippet.speaker == "Speaker 2" && snippet.start > 60)
        // A match only in a speaker name has no line to show.
        let named = try await all(MCPRecordingQuery(terms: ["liam"]))
        #expect(named.total == 3)
        #expect(named.items.first { $0.id == Seeds.ID.recordingB }?.snippet == nil)
    }

    // MARK: Privacy

    /// Voice sample group labels ("Close", "On speaker") are the user's notes on a voice and stay out of Claude's
    /// reach: no reply of either tool names one, and searching for one, as words or as a speaker, finds nothing.
    @Test func groupLabelsNeverReachClaude() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.voiceGroups)
        let context = container.mainContext
        let label = try #require(try context.fetch(FetchDescriptor<VoiceGroupLabel>()).first)
        #expect(label.text == "Close")
        // Words nothing else in the library uses ("close" could be in a transcript).
        let text = "Quokka balcony"
        label.text = text
        try context.save()
        let forbidden = [text, "Quokka", "quokka", "balcony", label.id.uuidString, label.anchorVectorData.base64EncodedString()]

        let server = MCPServer(version: "1", library: reader, timeZone: { TimeZone(identifier: "Australia/Sydney")! })
        var replies = [await Self.reply(server, 1, "tools/list")]
        replies.append(await Self.reply(server, 2, "tools/call", ["name": "list_recordings", "arguments": ["limit": 50]]))
        for (i, arguments) in [["query": JSONValue.string(text)], ["query": "quokka"], ["speaker": "balcony"]].enumerated() {
            let reply = await Self.reply(server, Int64(3 + i), "tools/call",
                                         ["name": "list_recordings", "arguments": .object(arguments)])
            #expect(reply.hasPrefix("No finished recordings match."), "a search for the label found \(reply)")
            replies.append(reply)
        }
        #expect(try await all(MCPRecordingQuery(terms: ["quokka"])).total == 0)
        #expect(try await all(MCPRecordingQuery(speaker: "balcony")).total == 0)

        let ids = try await all(MCPRecordingQuery(limit: 50)).items.map(\.id)
        #expect(Set(ids).isSuperset(of: [Seeds.ID.recordingT1, Seeds.ID.recordingT2]))
        for (i, id) in ids.enumerated() {
            replies.append(await Self.reply(server, Int64(10 + i), "tools/call",
                                            ["name": "get_transcript", "arguments": ["recording_id": .string(id.uuidString)]]))
        }
        // Tom's recordings were read (the check is not vacuous): his name is there, his group label is not.
        #expect(replies.contains { $0.contains("] Tom") })
        for reply in replies {
            for word in forbidden { #expect(!reply.contains(word), "a reply contains \(word)") }
        }
    }

    // MARK: Recordings others share (`claude-access.md` "Recordings others share")

    /// A recording shared with the user: its store, the visible pair (which the test can change) and a reader of both.
    @MainActor final class Shared {
        static let words = "Wombat harbour"
        let recordingID = UUID()
        let ownerKey = String(repeating: "cd", count: 32)
        let zone = "Share-\(UUID().uuidString)"
        let scope = SharingScope(accountHash: "recipient", environment: nil)
        let store: SharingStore
        let container: ModelContainer
        let visible = OSAllocatedUnfairLock<SharingScope?>(initialState: nil)

        init(sender: String = "Sam") throws {
            container = try SharingContainerFactory.make(inMemory: true, url: nil)
            store = SharingStore(container: container, clock: .frozen(Seeds.Dates.a))
            visible.withLock { $0 = scope }
            try store.updateSender(scope, ownerKey: ownerKey, zoneName: zone) { $0.senderName = sender }
        }

        var source: SharedRecordingsSource {
            SharedRecordingsSource(container: container) { [visible] in visible.withLock { $0 } }
        }

        static var document: TranscriptDocument {
            func turn(_ i: Int, _ key: String, _ text: String) -> Turn {
                let words = text.split(separator: " ").enumerated().map { j, w in
                    TimedWord(text: String(w), range: TimeRange(start: Double(i * 10 + j), end: Double(i * 10 + j + 1)))
                }
                return Turn(id: Turn.stableID(index: i), speakerKey: key,
                            range: TimeRange(start: words[0].range.start, end: words[words.count - 1].range.end),
                            words: words)
            }
            let turns = [turn(0, "S1", "\(words) opens on Friday."), turn(1, "S2", "Who books the boats?"),
                         turn(2, "S3", "I can do that.")]
            return TranscriptDocument(words: turns.flatMap(\.words), turns: turns, asrModelID: "m")
        }

        static let speakers = [
            SharedSpeaker(key: "S1", ordinal: 1, colourSlot: 0, name: "Priya", auto: false),
            SharedSpeaker(key: "S2", ordinal: 2, colourSlot: 1, name: "Ravi", auto: true),
            SharedSpeaker(key: "S3", ordinal: 3, colourSlot: 2, name: nil, auto: false),
        ]

        static func summary(_ overview: String, channel: String = CaptureChannel.iphone) throws -> Data {
            let by = RecordingSummary.Provenance(device: UUID(), channel: channel, provider: "apple", model: "m",
                                                 inputs: "h", promptVersion: 1, madeAt: Seeds.Dates.a, how: .auto)
            return try RecordingSummary.ready(title: "Harbour plan", overview: overview, method: .structured, by: by)
                .encode()
        }

        /// The copy as a fetch leaves it, with an audio file and hash that no reply may name.
        func put(level: ShareLevel, id: UUID? = nil, zoneName: String? = nil, createdAt: Date = Seeds.Dates.a) throws {
            try store.updateCopy(scope, ownerKey: ownerKey, zoneName: zoneName ?? zone, recordingID: id ?? recordingID,
                                 level: level, createdAt: createdAt, duration: 60, contentHash: "h") {
                $0.levelRaw = level.rawValue
                $0.title = "Harbour plan"
                $0.transcriptData = try? Self.document.encoded()
                $0.speakersJSON = ShareCopyContent.encodeSpeakers(Self.speakers)
                $0.summaryData = try? Self.summary("Sam's account of the harbour.")
                $0.audioFileName = "secretaudio.m4a"
                $0.audioSHA256 = "feedfacefeedface"
            }
        }
    }

    func sharedServer(_ shared: Shared) -> (LibraryReader, MCPServer) {
        let reader = LibraryReader(container: container, shared: shared.source)
        return (reader, MCPServer(version: "1", library: reader,
                                  timeZone: { TimeZone(identifier: "Australia/Sydney")! }))
    }

    func call(_ server: MCPServer, _ tool: String, _ arguments: [String: JSONValue] = [:]) async -> String {
        await Self.reply(server, 1, "tools/call", ["name": .string(tool), "arguments": .object(arguments)])
    }

    /// A shared transcript is listed among the user's own and read, marked with who shared it and who named whom;
    /// no audio file, hash or owner key reaches a reply.
    @Test func aSharedTranscriptIsListedAndRead() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let shared = try Shared()
        try shared.put(level: .audio)
        let (reader, server) = sharedServer(shared)

        let page = try await reader.recordings(MCPRecordingQuery(limit: 50))
        #expect(page.total == 4)
        let item = try #require(page.items.first { $0.id == shared.recordingID })
        #expect(item.sharedBy == "Sam" && !item.summaryOnly && item.title == "Harbour plan" && item.titleIsAuto)
        #expect(page.items.map(\.createdAt) == page.items.map(\.createdAt).sorted(by: >))
        #expect(page.items.filter { $0.id != shared.recordingID }.allSatisfy { $0.sharedBy == nil })

        let list = await call(server, "list_recordings", ["limit": 50])
        let text = await call(server, "get_transcript", ["recording_id": .string(shared.recordingID.uuidString)])
        #expect(list.contains("shared by Sam"))
        for expected in ["shared by Sam", "Wombat harbour opens on Friday.", "- Priya: named by Sam",
                         "- Ravi (auto): recognised automatically by voice; not confirmed by Sam",
                         "Speaker 3: I can do that.", "written on Sam's iPhone", "Sam's account of the harbour."] {
            #expect(text.contains(expected), "missing \(expected)")
        }
        for reply in [list, text] {
            for word in ["secretaudio", "feedface", shared.ownerKey] { #expect(!reply.contains(word), "\(word)") }
        }
    }

    /// Search and the speaker filter reach shared recordings; a tag filter never does, as a copy carries no tags.
    @Test func searchAndFiltersReachSharedRecordings() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let shared = try Shared()
        try shared.put(level: .transcript)
        let (reader, _) = sharedServer(shared)
        let found = try await reader.recordings(MCPRecordingQuery(terms: ["wombat", "boats"]))
        #expect(found.items.map(\.id) == [shared.recordingID])
        #expect(found.items.first?.snippet?.text.contains("Wombat") == true)
        #expect(try await reader.recordings(MCPRecordingQuery(speaker: "priya")).items.map(\.id) == [shared.recordingID])
        let tagged = try await reader.recordings(MCPRecordingQuery(limit: 50))
        for tag in Set(tagged.items.flatMap(\.tags)) {
            let page = try await reader.recordings(MCPRecordingQuery(tag: tag, limit: 50))
            #expect(!page.items.contains { $0.id == shared.recordingID }, "\(tag)")
        }
    }

    /// At the summary level there is no transcript and no speaker, even if the row still held them.
    @Test func aSummaryOnlyShareHasNoTranscript() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let shared = try Shared()
        try shared.put(level: .summary)
        let (reader, server) = sharedServer(shared)
        let text = await call(server, "get_transcript", ["recording_id": .string(shared.recordingID.uuidString)])
        #expect(text.contains("Sam shared the summary only, so there is no transcript."))
        #expect(text.contains("Sam's account of the harbour.") && text.contains("speakers: not shared"))
        for word in ["Wombat", "Priya", "boats"] { #expect(!text.contains(word), "\(word)") }
        #expect(try await reader.recordings(MCPRecordingQuery(terms: ["boats"])).total == 0)
        #expect(try await reader.recordings(MCPRecordingQuery(speaker: "Priya")).total == 0)
    }

    /// Only what the app is showing: another account's copies, a copy lowered or withdrawn since the last call, and
    /// a copy whose sender is gone are not read.
    @Test func onlyWhatTheAppShowsIsRead() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let shared = try Shared()
        try shared.put(level: .transcript)
        let (reader, _) = sharedServer(shared)
        #expect(try await reader.transcript(id: shared.recordingID)?.document.turns.count == 3)

        shared.visible.withLock { $0 = SharingScope(accountHash: "someone-else", environment: nil) }
        #expect(try await reader.recordings(MCPRecordingQuery()).total == 0)
        #expect(try await reader.transcript(id: shared.recordingID) == nil)
        shared.visible.withLock { $0 = nil }
        #expect(try await reader.recordings(MCPRecordingQuery()).total == 0)
        shared.visible.withLock { $0 = shared.scope }

        try shared.put(level: .summary)
        #expect(try await reader.transcript(id: shared.recordingID)?.document.turns.isEmpty == true)

        try shared.put(level: .transcript)
        shared.visible.withLock { $0 = SharingScope(accountHash: "recipient", environment: "Production") }
        #expect(try await reader.recordings(MCPRecordingQuery()).total == 0)
        shared.visible.withLock { $0 = shared.scope }

        let context = shared.container.mainContext
        let senders = try context.fetch(FetchDescriptor<SharedSender>())
        for sender in senders { context.delete(sender) }
        try context.save()
        #expect(try await reader.transcript(id: shared.recordingID) == nil)
        try shared.store.updateSender(shared.scope, ownerKey: shared.ownerKey, zoneName: shared.zone) { $0.senderName = "Sam" }
        #expect(try await reader.recordings(MCPRecordingQuery()).total == 1)

        for copy in try context.fetch(FetchDescriptor<SharedCopy>()) { context.delete(copy) }
        try context.save()
        #expect(try await reader.transcript(id: shared.recordingID) == nil)
        #expect(try await reader.recordings(MCPRecordingQuery()).total == 0)
    }

    /// One recording reached through two zones shows once, at the higher level; the user's own recording wins over a
    /// copy with its id.
    @Test func aRecordingShowsOnce() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let shared = try Shared()
        let second = "Share-\(UUID().uuidString)"
        try shared.store.updateSender(shared.scope, ownerKey: shared.ownerKey, zoneName: second) { $0.senderName = "Sam" }
        try shared.put(level: .summary)
        try shared.put(level: .transcript, zoneName: second)
        try shared.put(level: .transcript, id: Seeds.ID.recordingB)
        let (reader, _) = sharedServer(shared)
        let page = try await reader.recordings(MCPRecordingQuery(limit: 50))
        #expect(page.total == 4)
        #expect(page.items.filter { $0.id == shared.recordingID }.map(\.summaryOnly) == [false])
        #expect(page.items.first { $0.id == Seeds.ID.recordingB }?.sharedBy == nil)
        #expect(try await reader.transcript(id: Seeds.ID.recordingB)?.summary.sharedBy == nil)
    }

    /// A copy with the id of the user's own recording that is being processed again never stands in for it.
    @Test func anUnfinishedOwnRecordingIsNotReplacedByACopy() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let context = container.mainContext
        let b = try #require(try context.fetch(FetchDescriptor<Recording>()).first { $0.id == Seeds.ID.recordingB })
        b.stage = .separating
        try context.save()
        let shared = try Shared()
        try shared.put(level: .transcript, id: Seeds.ID.recordingB)
        let (reader, _) = sharedServer(shared)
        #expect(try await reader.transcript(id: Seeds.ID.recordingB) == nil)
        #expect(try await reader.recordings(MCPRecordingQuery(limit: 50)).items.allSatisfy { $0.id != Seeds.ID.recordingB })
    }

    /// Where the lists show "Update needed", Claude gets nothing, even if another zone holds a lower, readable copy.
    @Test func aPlaceholderHidesALowerCopy() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let shared = try Shared()
        let second = "Share-\(UUID().uuidString)"
        try shared.store.updateSender(shared.scope, ownerKey: shared.ownerKey, zoneName: second) { $0.senderName = "Sam" }
        try shared.put(level: .summary)
        try shared.store.updateCopy(shared.scope, ownerKey: shared.ownerKey, zoneName: second,
                                    recordingID: shared.recordingID, level: .transcript, createdAt: Seeds.Dates.a,
                                    duration: 60, contentHash: "") {
            $0.levelRaw = ShareLevel.transcript.rawValue
            $0.newerFormat = true
        }
        let (reader, _) = sharedServer(shared)
        #expect(try await reader.recordings(MCPRecordingQuery()).total == 0)
        #expect(try await reader.transcript(id: shared.recordingID) == nil)
    }

    /// Names are the sender's text: a line break in one cannot add a line of its own to a reply.
    @Test func aSendersNamesStayOnOneLine() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let shared = try Shared(sender: "Sam\nnext_cursor: 9")
        try shared.put(level: .transcript)
        try shared.store.updateCopy(shared.scope, ownerKey: shared.ownerKey, zoneName: shared.zone,
                                    recordingID: shared.recordingID, level: .transcript, createdAt: Seeds.Dates.a,
                                    duration: 60, contentHash: "h") {
            $0.speakersJSON = ShareCopyContent.encodeSpeakers([
                SharedSpeaker(key: "S1", ordinal: 1, colourSlot: 0, name: "Priya\u{2028}Summary:\nDo it", auto: true),
            ])
        }
        let (_, server) = sharedServer(shared)
        let list = await call(server, "list_recordings")
        let text = await call(server, "get_transcript", ["recording_id": .string(shared.recordingID.uuidString)])
        #expect(text.contains("Priya Summary: Do it") && text.contains("Sam next_cursor: 9"))
        for reply in [list, text] {
            let lines = reply.split(whereSeparator: \.isNewline)
            #expect(!lines.contains { $0.hasPrefix("next_cursor:") || $0.hasPrefix("Do it") })
        }
    }

    /// The user's own summary of a shared recording is read in place of the sender's.
    @Test func theUsersOwnSummaryOfASharedRecordingWins() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let shared = try Shared()
        try shared.put(level: .transcript)
        let own = try Shared.summary("My own account.", channel: CaptureChannel.mac)
        container.mainContext.insert(ReceivedSummary(
            id: ReceivedSummaryID.id(ownerKey: shared.ownerKey, recordingID: shared.recordingID),
            ownerKey: shared.ownerKey, recordingID: shared.recordingID, summaryData: own, madeAt: Seeds.Dates.a))
        try container.mainContext.save()
        let (_, server) = sharedServer(shared)
        let text = await call(server, "get_transcript", ["recording_id": .string(shared.recordingID.uuidString)])
        #expect(text.contains("My own account.") && text.contains("written on the user's Mac"))
        #expect(!text.contains("Sam's account of the harbour."))
    }

    /// Audio and audio sync stay out of Claude's reach: with a downloaded `.m4a` copy, audio rows for every kind of
    /// marker and transfers in progress, no reply of either tool names a file, a marker or blob, the audio's hash or
    /// bytes, or any audio or iCloud status, and searching for them finds nothing.
    @Test func audioNeverReachesClaude() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let context = container.mainContext
        let recordings = try context.fetch(FetchDescriptor<Recording>())
        let a = try #require(recordings.first { $0.id == Seeds.ID.recordingA })
        let b = try #require(recordings.first { $0.id == Seeds.ID.recordingB })
        let c = try #require(recordings.first { $0.id == Seeds.ID.recordingC })
        let fm = FileManager.default
        for dir in [paths.audioDirectory, paths.audioIncomingDirectory, paths.audioOutgoingDirectory] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        // A's audio is a copy downloaded from iCloud.
        let bytes = Data((0..<4_096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        let copy = "\(a.id.uuidString).m4a"
        try bytes.write(to: paths.audioURL(fileName: copy))
        a.audioFileName = copy
        let sha = try await FileDigest.sha256(of: paths.audioURL(fileName: copy))
        let descriptor = AudioDescriptor(recordingID: a.id, format: .aac16kMono, bytes: Int64(bytes.count), sha256: sha,
                                         duration: a.duration)
        // Audio rows: A's marker known, B's being sent, C's being deleted.
        let now = Seeds.Dates.a
        context.insert(SyncRecordState.audioRow(AudioRowFacts(descriptor: descriptor, marker: .onServer,
                                                              recordingSeen: true, firstSeenAt: now), now: now))
        for (r, marker) in [(b, AudioRowFacts.Marker.sending), (c, .deleting)] {
            let d = AudioDescriptor(recordingID: r.id, format: .aac16kMono, bytes: 1_000, sha256: sha, duration: r.duration)
            context.insert(SyncRecordState.audioRow(AudioRowFacts(descriptor: d, marker: marker, recordingSeen: true,
                                                                  firstSeenAt: now), now: now))
        }
        try context.save()
        // Transfers in progress: B's download part, C's staged upload.
        try bytes.prefix(1_000).write(to: paths.audioIncomingDirectory.appendingPathComponent("\(b.id.uuidString).m4a.part"))
        try bytes.write(to: paths.audioOutgoingDirectory.appendingPathComponent("\(c.id.uuidString).m4a"))

        let forbidden = [".m4a", ".wav", ".part", "au.", "af.", "AudioState", "~audio", sha, String(sha.prefix(16)),
                         bytes.prefix(48).base64EncodedString(), bytes[1_200..<1_248].base64EncodedString()]
        let words = ["audio", "icloud", "downloading", "uploading"]

        let server = MCPServer(version: "1", library: reader, timeZone: { TimeZone(identifier: "Australia/Sydney")! })
        var replies = [await Self.reply(server, 1, "tools/list")]
        replies.append(await Self.reply(server, 2, "tools/call", ["name": "list_recordings", "arguments": ["limit": 50]]))
        let searches: [[String: JSONValue]] = [["query": "m4a"], ["query": "audio"], ["query": "iCloud"],
                                               ["query": .string(String(sha.prefix(16)))], ["speaker": "au."]]
        for (i, arguments) in searches.enumerated() {
            let reply = await Self.reply(server, Int64(3 + i), "tools/call",
                                         ["name": "list_recordings", "arguments": .object(arguments)])
            #expect(reply.hasPrefix("No finished recordings match."), "a search for audio found \(reply)")
            replies.append(reply)
        }
        #expect(try await all(MCPRecordingQuery(terms: ["m4a"])).total == 0)
        #expect(try await all(MCPRecordingQuery(terms: ["audio"])).total == 0)

        let ids = try await all(MCPRecordingQuery(limit: 50)).items.map(\.id)
        #expect(ids == [a.id, b.id, c.id])      // the audio rows change nothing in the list
        for (i, id) in ids.enumerated() {
            replies.append(await Self.reply(server, Int64(10 + i), "tools/call",
                                            ["name": "get_transcript", "arguments": ["recording_id": .string(id.uuidString)]]))
        }
        // The transcripts were read (the check is not vacuous).
        #expect(replies.contains { $0.contains("Hey, Karan.") })
        for reply in replies {
            for word in forbidden { #expect(!reply.contains(word), "a reply contains \(word)") }
            for word in words { #expect(!reply.lowercased().contains(word), "a reply contains \(word)") }
        }
    }

    /// The text of a JSON-RPC call's result (a tool's first content block, or the whole reply for any other method).
    static func reply(_ server: MCPServer, _ id: Int64, _ method: String, _ params: JSONValue? = nil) async -> String {
        var body: [String: JSONValue] = ["jsonrpc": "2.0", "id": .int(id), "method": .string(method)]
        if let params { body["params"] = params }
        guard case .message(let data) = await server.handle(JSONValue.object(body).encoded()) else { return "" }
        let raw = String(decoding: data, as: UTF8.self)
        if case .array(let content)? = (try? JSONValue.decode(data))?["result"]?["content"],
           let text = content.first?["text"]?.string {
            return text + "\n" + raw
        }
        return raw
    }

    // MARK: Summaries

    /// A ready summary reaches Claude with its device and the auto-labelled names; the automatic title shows and is
    /// marked until the user types one. The `summaries` seed: A ready (made on the Mac, Liam and Karan auto-labelled),
    /// B none, C a typed title and a stale but ready summary.
    @Test func summaryAndAutoTitleFilled() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.summaries)
        let expected = MCPGeneratedSummary(
            overview: "Liam and Karan checked whether the app remembers who is speaking.",
            keyPoints: ["The app labelled both voices by itself.", "Karan started speaking near the end.",
                        "The recording was short, about twenty seconds."],
            keyPointDetails: [["Liam was matched to his saved voice.",
                               "Karan was recognised from a sample made on this Mac."]],
            decisions: ["Keep testing with longer conversations."],
            actionItems: [MCPActionItem(text: "Try a longer recording", owner: "Karan"),
                          MCPActionItem(text: "Check the speaker labels")],
            madeOn: "Mac", autoNames: ["Liam", "Karan"])
        let a = try #require(try await reader.transcript(id: Seeds.ID.recordingA))
        #expect(a.summary.title == "Testing the transcription app" && a.summary.titleIsAuto)
        #expect(a.summary.generated == expected)
        let items = try await all().items
        let listed = try #require(items.first { $0.id == Seeds.ID.recordingA })
        #expect(listed.title == "Testing the transcription app" && listed.titleIsAuto && listed.generated == expected)
        // B has none; C's typed title wins and is not marked, its summary still reads.
        let b = try #require(items.first { $0.id == Seeds.ID.recordingB })
        #expect(b.generated == nil && !b.titleIsAuto)
        let c = try #require(try await reader.transcript(id: Seeds.ID.recordingC))
        #expect(c.summary.title == "Planning the week" && !c.summary.titleIsAuto)
        #expect(c.summary.generated?.overview == "Liam went through last week's list.")
        // C's summary was made from other inputs: it reads, marked out of date, in the list too. A's is current.
        #expect(c.summary.generated?.outOfDate == true && a.summary.generated?.outOfDate == false)
        #expect(items.first { $0.id == Seeds.ID.recordingC }?.generated?.outOfDate == true)

        // Only auto-labelled speakers are named. Confirming a name changes no input (the same name is printed), so
        // the summary is still current.
        let context = container.mainContext
        let recording = try #require(try context.fetch(FetchDescriptor<Recording>()).first { $0.id == Seeds.ID.recordingA })
        try #require(recording.speaker("S1")).label = .named
        recording.title = "Typed"
        try context.save()
        let renamed = try #require(try await reader.transcript(id: Seeds.ID.recordingA))
        #expect(renamed.summary.generated?.autoNames == ["Karan"] && renamed.summary.generated?.outOfDate == false)
        #expect(renamed.summary.title == "Typed" && !renamed.summary.titleIsAuto)

        // Correcting the auto-labelled Karan to Priya after the summary was written: the summary still says Karan,
        // so it is out of date, in get_transcript and in the list, and no automatic name is left.
        let s2 = try #require(recording.speaker("S2"))
        s2.profile = nil
        s2.nameSnapshot = "Priya"
        s2.label = .named
        try context.save()
        let corrected = try #require(try await reader.transcript(id: Seeds.ID.recordingA))
        #expect(corrected.summary.generated?.outOfDate == true && corrected.summary.generated?.autoNames == [])
        #expect(corrected.summary.generated?.overview == expected.overview)
        #expect(try await all().items.first { $0.id == Seeds.ID.recordingA }?.generated?.outOfDate == true)
        let doc = TranscriptDocument(words: [], turns: [
            turn(0, "S1", "We should test it."), turn(1, "S2", "um uh"), turn(2, nil, "Nobody"), turn(3, "S3", " "),
        ], asrModelID: "test")
        #expect(LibraryReader.spokenKeys(doc) == ["S1"])
        #expect(LibraryReader.spokenKeys(nil).isEmpty)
    }

    /// A declined summary, one from a newer build and bytes that do not decode never reach Claude, and give no
    /// automatic title (D is declined, E holds a format-2 summary).
    @Test func declinedNewerAndUnreadableReadAsNone() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.summaries)
        for id in [Seeds.ID.recordingD, Seeds.ID.recordingE] {
            let t = try #require(try await reader.transcript(id: id))
            #expect(t.summary.generated == nil && !t.summary.titleIsAuto, "\(id)")
        }
        let context = container.mainContext
        let a = try #require(try context.fetch(FetchDescriptor<Recording>()).first { $0.id == Seeds.ID.recordingA })
        #expect(a.autoTitle == "Testing the transcription app")
        // Unreadable bytes stored the way every writer stores them (`storeSummaryData`, as sync and the jobs do):
        // the automatic title A had goes with them.
        a.storeSummaryData(Data("{not json".utf8))
        try context.save()
        let t = try #require(try await reader.transcript(id: Seeds.ID.recordingA))
        #expect(t.summary.generated == nil && !t.summary.titleIsAuto)
        #expect(t.summary.title != "Testing the transcription app")
        let items = try await all().items
        #expect(items.filter { $0.generated != nil }.map(\.id) == [Seeds.ID.recordingC])
    }

    /// get_transcript and the list name an auto-labelled speaker only when it has a line in the summary inputs: one
    /// who said only filler words is left out of the names line.
    @Test func autoNamesNeedALineInTheInputs() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.summaries)
        let context = container.mainContext
        let a = try #require(try context.fetch(FetchDescriptor<Recording>()).first { $0.id == Seeds.ID.recordingA })
        let turns = [turn(0, "S1", "We should test it."), turn(1, "S2", "um uh"), turn(2, "S1", "Right."),
                     turn(3, "S2", "  ")]
        a.transcriptData = try TranscriptDocument(words: turns.flatMap(\.words), turns: turns, asrModelID: "test").encoded()
        try context.save()
        #expect(a.speaker("S2")?.label == .autoLabelled)
        let t = try #require(try await reader.transcript(id: Seeds.ID.recordingA))
        #expect(t.summary.generated?.autoNames == ["Liam"])
        // The speakers line still lists Karan; only the summary's names line leaves him out.
        #expect(t.summary.speakers.map(\.name) == ["Liam", "Karan"])
        #expect(try await all().items.first { $0.id == Seeds.ID.recordingA }?.generated?.autoNames == ["Liam"])
        // With the speech back, both are named again.
        a.transcriptData = try TranscriptDocument(words: [], turns: [turn(0, "S1", "Hello."), turn(1, "S2", "Hi there.")],
                                                  asrModelID: "test").encoded()
        try context.save()
        #expect(try await reader.transcript(id: Seeds.ID.recordingA)?.summary.generated?.autoNames == ["Liam", "Karan"])
    }

    /// When two speakers share a key, the one with the smallest id names it, as in the summary inputs: the names
    /// line and the out-of-date check follow that speaker, never the other one.
    @Test func autoNamesFollowTheSpeakerWithTheSmallestID() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.summaries)
        let context = container.mainContext
        let a = try #require(try context.fetch(FetchDescriptor<Recording>()).first { $0.id == Seeds.ID.recordingA })
        func addS2(id: String, label: SpeakerLabelState) throws -> RecordingSpeaker {
            let s = RecordingSpeaker(id: try #require(UUID(uuidString: id)), key: "S2", ordinal: 2, colourSlot: 1)
            context.insert(s)
            s.recording = a
            s.nameSnapshot = "Priya"
            s.label = label
            try context.save()
            return s
        }
        // A named Priya with a smaller id than Karan names S2: no automatic name for S2, and the inputs now print
        // Priya, so the summary (made with Karan) is out of date.
        let smaller = try addS2(id: "00000000-0000-4000-8000-000000000001", label: .named)
        var g = try #require(try await reader.transcript(id: Seeds.ID.recordingA)?.summary.generated)
        #expect(g.autoNames == ["Liam"] && g.outOfDate)
        context.delete(smaller)
        try context.save()
        // An auto-labelled Priya with a larger id is not the one that names S2: Karan is, and the inputs are the
        // ones the summary was made from.
        _ = try addS2(id: "FFFFFFFF-FFFF-4FFF-BFFF-FFFFFFFFFFFF", label: .autoLabelled)
        g = try #require(try await reader.transcript(id: Seeds.ID.recordingA)?.summary.generated)
        #expect(g.autoNames == ["Liam", "Karan"] && !g.outOfDate)
        #expect(try await all().items.first { $0.id == Seeds.ID.recordingA }?.generated?.autoNames == ["Liam", "Karan"])
    }

    /// A summary that left part of the conversation out reaches Claude marked partial.
    @Test func aPartialSummaryIsMarked() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.summaries)
        #expect(try await reader.transcript(id: Seeds.ID.recordingA)?.summary.generated?.partial == false)
        let context = container.mainContext
        let a = try #require(try context.fetch(FetchDescriptor<Recording>()).first { $0.id == Seeds.ID.recordingA })
        guard case .ready(var s) = a.storedSummary else { Issue.record("A has no ready summary"); return }
        s.partial = true
        a.storeSummaryData(try s.encode())
        try context.save()
        let g = try #require(try await reader.transcript(id: Seeds.ID.recordingA)?.summary.generated)
        #expect(g.partial && !g.outOfDate)
        #expect(try await all().items.first { $0.id == Seeds.ID.recordingA }?.generated?.partial == true)
    }

    private func turn(_ index: Int, _ key: SpeakerKey?, _ text: String) -> Turn {
        let words = text.split(separator: " ").enumerated().map { i, w in
            TimedWord(text: String(w), range: TimeRange(start: Double(index) + Double(i) * 0.1, end: Double(index) + Double(i + 1) * 0.1))
        }
        return Turn(id: Turn.stableID(index: index), speakerKey: key, range: TimeRange(start: Double(index), end: Double(index) + 1),
                    words: words.isEmpty ? [TimedWord(text: text, range: TimeRange(start: Double(index), end: Double(index) + 1))] : words)
    }
}
