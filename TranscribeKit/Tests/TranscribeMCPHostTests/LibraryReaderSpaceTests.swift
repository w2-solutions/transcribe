import Foundation
import SwiftData
import os
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit
import TranscribeMCP
@testable import TranscribeMCPHost

/// Claude access honours spaces (decision 3 of the redesign, `spaces.md` "Let Claude read"): a space whose "Let Claude
/// read" is off, and recordings in no space while the Mac's setting is off, disappear from every tool; shared copies
/// are untouched.
@Suite("MCP: spaces")
@MainActor
struct LibraryReaderSpaceTests {
    let container: ModelContainer
    let paths: AppPaths
    /// The Mac's "Let Claude read recordings in no space", which the test can change between calls.
    let noSpace: OSAllocatedUnfairLock<Bool>
    let reader: LibraryReader

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true, url: nil)
        paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-spaces-\(UUID().uuidString)", isDirectory: true))
        let lock = OSAllocatedUnfairLock<Bool>(initialState: true)
        noSpace = lock
        reader = LibraryReader(container: container, readsNoSpace: { lock.withLock { $0 } })
    }

    func seed(_ name: SeedName) throws {
        try Seeds.apply(name, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
    }

    func all(_ q: MCPRecordingQuery = MCPRecordingQuery(limit: 50)) async throws -> MCPRecordingPage {
        try await reader.recordings(q)
    }

    func ids(_ q: MCPRecordingQuery = MCPRecordingQuery(limit: 50)) async throws -> [UUID] {
        try await all(q).items.map(\.id)
    }

    /// A space, saved, with Claude allowed or not.
    @discardableResult
    func addSpace(_ name: String, order: Int, claude: Bool) throws -> Folder {
        let space = Folder(id: UUID(), name: name, createdAt: Seeds.Dates.a)
        space.kind = .space
        space.spaceOrder = order
        space.spaceRules = SpaceRules(claudeCanRead: claude)
        container.mainContext.insert(space)
        try container.mainContext.save()
        return space
    }

    func recording(_ id: UUID) throws -> Recording {
        try #require(try container.mainContext.fetch(FetchDescriptor<Recording>()).first { $0.id == id })
    }

    func put(_ id: UUID, in space: UUID?) throws {
        try recording(id).setSpace(space, byHand: true)
        try container.mainContext.save()
    }

    func setClaude(_ on: Bool, for space: Folder) throws {
        space.spaceRules = SpaceRules(filingDeviceIDs: space.spaceRules.filingDeviceIDs, claudeCanRead: on)
        try container.mainContext.save()
    }

    func server(_ library: LibraryReader? = nil) -> MCPServer {
        MCPServer(version: "1", library: library ?? reader, timeZone: { TimeZone(identifier: "Australia/Sydney")! })
    }

    func call(_ server: MCPServer, _ tool: String, _ arguments: [String: JSONValue] = [:]) async -> String {
        await LibraryReaderTests.reply(server, 1, "tools/call", ["name": .string(tool), "arguments": .object(arguments)])
    }

    // MARK: The canvas library (Personal holds the physio appointment, tagged Health)

    /// With Personal's "Let Claude read" off, the physio appointment is not listed, counted, searched (title,
    /// transcript or summary), found by its speakers, or read by id, and its tag and space are never named; turning
    /// it back on brings it all back, with no restart.
    @Test func aHiddenSpaceDisappearsFromEveryTool() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.canvas)
        let physio = Seeds.ID.canvasPhysio
        let personal = try #require(try container.mainContext.fetch(FetchDescriptor<Folder>())
            .first { $0.id == Seeds.ID.spacePersonal })

        // Readable first, so every check below is not vacuous.
        let before = try await all()
        #expect(before.items.contains { $0.id == physio })
        #expect(try await ids(MCPRecordingQuery(terms: ["knee"])) == [physio])
        #expect(try await ids(MCPRecordingQuery(terms: ["physio"])).contains(physio))
        #expect(try await ids(MCPRecordingQuery(tag: "Health")) == [physio])
        #expect(try await reader.transcript(id: physio) != nil)

        try setClaude(false, for: personal)

        let after = try await all()
        #expect(after.total == before.total - 1)
        #expect(after.items.map(\.id) == before.items.map(\.id).filter { $0 != physio })
        #expect(try await all(MCPRecordingQuery(limit: 1)).total == before.total - 1)
        #expect(try await all(MCPRecordingQuery(terms: ["knee"])).total == 0)
        #expect(try await all(MCPRecordingQuery(terms: ["physio"])).items.allSatisfy { $0.id != physio })
        #expect(try await reader.transcript(id: physio) == nil)
        // Liam speaks in it too: his other recordings are still found, this one is not.
        let liam = try await ids(MCPRecordingQuery(speaker: "Liam"))
        #expect(!liam.isEmpty && !liam.contains(physio))

        // Its tag is carried by no readable recording, so it is not named and not matched; the hidden space reads as
        // a name nothing has. Spaces are never listed as tags.
        let health = try await all(MCPRecordingQuery(tag: "Health"))
        #expect(health.total == 0 && health.knownTags == ["Clients", "Home", "Ideas"])
        let space = try await all(MCPRecordingQuery(tag: "personal"))
        #expect(space.total == 0 && space.knownTags == ["Clients", "Home", "Ideas"])

        // Nothing of it reaches a reply.
        let tools = server()
        var replies = [await call(tools, "list_recordings", ["limit": 50]),
                       await call(tools, "list_recordings", ["query": "knee"]),
                       await call(tools, "list_recordings", ["tag": "Health"]),
                       await call(tools, "list_recordings", ["speaker": "Liam", "limit": 50])]
        for id in after.items.map(\.id) {
            replies.append(await call(tools, "get_transcript", ["recording_id": .string(id.uuidString)]))
        }
        #expect(replies.contains { $0.contains(Seeds.Canvas.siteHandoverTitle) })
        for reply in replies {
            for word in ["Physio", "knee", "Personal", physio.uuidString] {
                #expect(!reply.contains(word), "a reply contains \(word)")
            }
        }
        // A read by id answers exactly as for an id nothing has.
        let unknown = UUID()
        let hiddenRead = await call(tools, "get_transcript", ["recording_id": .string(physio.uuidString)])
        let missingRead = await call(tools, "get_transcript", ["recording_id": .string(unknown.uuidString)])
        #expect(hiddenRead.replacingOccurrences(of: physio.uuidString, with: "ID")
                == missingRead.replacingOccurrences(of: unknown.uuidString, with: "ID"))

        try setClaude(true, for: personal)
        #expect(try await all().total == before.total)
        #expect(try await reader.transcript(id: physio) != nil)
    }

    /// A readable space can be asked for by name through `tag`, which finds the recordings in it; a tag of a hidden
    /// recording that a readable one also carries stays named.
    @Test func aReadableSpaceIsFoundByNameAndSharedTagsStayNamed() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.canvas)
        let work = try await ids(MCPRecordingQuery(tag: "work"))
        #expect(work == [Seeds.ID.canvasSiteHandover, Seeds.ID.canvasWeeklySync])

        // The kitchen tiles (Renovation, tagged Home) hidden; the committee (Footy club) tagged Home too stays readable.
        let committee = try recording(Seeds.ID.canvasCommittee)
        let home = try #require(try container.mainContext.fetch(FetchDescriptor<Folder>())
            .first { $0.id == Seeds.ID.tagHome })
        committee.tagIDs = committee.effectiveTagIDs + [home.id]
        let renovation = try #require(try container.mainContext.fetch(FetchDescriptor<Folder>())
            .first { $0.id == Seeds.ID.spaceRenovation })
        try setClaude(false, for: renovation)
        #expect(try await ids(MCPRecordingQuery(tag: "Home")) == [Seeds.ID.canvasCommittee])
        #expect(try await all(MCPRecordingQuery(tag: "Renovation")).knownTags?.contains("Home") == true)
        #expect(try await all(MCPRecordingQuery(tag: "Renovation")).total == 0)
    }

    // MARK: Recordings in no space

    /// With the Mac's setting off, recordings in no space disappear from lists, search, counts and reads; those in a
    /// readable space stay. The setting is read at every call.
    @Test func noSpaceSettingOffHidesRecordingsInNoSpace() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let office = try addSpace("Office", order: 0, claude: true)
        try put(Seeds.ID.recordingB, in: office.id)
        #expect(try await all().total == 3)

        noSpace.withLock { $0 = false }
        #expect(try await ids() == [Seeds.ID.recordingB])
        #expect(try await all(MCPRecordingQuery(limit: 1)).total == 1)
        #expect(try await reader.transcript(id: Seeds.ID.recordingA) == nil)
        #expect(try await reader.transcript(id: Seeds.ID.recordingC) == nil)
        #expect(try await reader.transcript(id: Seeds.ID.recordingB) != nil)
        #expect(try await ids(MCPRecordingQuery(tag: "work")) == [Seeds.ID.recordingB])

        noSpace.withLock { $0 = true }
        #expect(try await all().total == 3)
        #expect(try await reader.transcript(id: Seeds.ID.recordingA) != nil)
    }

    /// A `spaceID` that names no space here (deleted on another device, not arrived yet, or a folder that is a tag)
    /// reads as no space: readable as such, hidden with the no-space setting off.
    @Test func aSpaceThatIsNotHereReadsAsNoSpace() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let work = try #require(try container.mainContext.fetch(FetchDescriptor<Folder>()).first { $0.kind == .tag })
        try put(Seeds.ID.recordingA, in: UUID())
        try put(Seeds.ID.recordingB, in: work.id)
        #expect(try await all().total == 3)
        noSpace.withLock { $0 = false }
        #expect(try await all().total == 0)
        #expect(try await reader.transcript(id: Seeds.ID.recordingA) == nil)
        #expect(try await reader.transcript(id: Seeds.ID.recordingB) == nil)
    }

    // MARK: Search excerpts, summaries and speakers

    /// A hidden recording is out before matching: no search, snippet, speaker filter or summary reaches it.
    @Test func searchSpeakersAndSummariesNeverReachAHiddenRecording() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.summaries)
        let every = try await all()
        let withSummary = try #require(every.items.first { $0.generated != nil })
        let overviewWord = try #require(withSummary.generated?.overview.split(separator: " ").map(String.init)
            .first { $0.count > 5 }?.lowercased())
        let speaker = try #require(withSummary.speakers.first { $0.status == .named || $0.status == .autoLabelled })
        #expect(try await ids(MCPRecordingQuery(speaker: speaker.name)).contains(withSummary.id))

        let hidden = try addSpace("Private", order: 0, claude: false)
        try put(withSummary.id, in: hidden.id)
        let byOverview = try await ids(MCPRecordingQuery(terms: [overviewWord]))
        #expect(!byOverview.contains(withSummary.id))
        let bySpeaker = try await ids(MCPRecordingQuery(speaker: speaker.name))
        #expect(!bySpeaker.contains(withSummary.id))
        let terms = withSummary.title.lowercased().split(separator: " ").map(String.init)
        let byTitle = try await ids(MCPRecordingQuery(terms: terms))
        #expect(!byTitle.contains(withSummary.id))
        let list = await call(server(), "list_recordings", ["limit": 50])
        let overview = String((withSummary.generated?.overview ?? "-").prefix(40))
        #expect(!list.contains(withSummary.id.uuidString) && !list.contains(overview))
    }

    // MARK: Tags

    /// A space is never a tag: not in a recording's tags (even if its id were in `tagIDs`), not among the tags listed
    /// when a tag is unknown.
    @Test func aSpaceIsNeverListedAsATag() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let office = try addSpace("Office", order: 0, claude: true)
        try put(Seeds.ID.recordingA, in: office.id)
        let a = try recording(Seeds.ID.recordingA)
        a.tagIDs = a.effectiveTagIDs + [office.id]
        try container.mainContext.save()
        let item = try #require(try await all().items.first { $0.id == Seeds.ID.recordingA })
        #expect(item.tags == ["💼 Work"])
        #expect(try await reader.transcript(id: Seeds.ID.recordingA)?.summary.tags == ["💼 Work"])
        #expect(try await all(MCPRecordingQuery(tag: "Wrok")).knownTags == ["💡 Ideas", "Personal", "💼 Work"])
    }

    // MARK: Shared copies

    /// Shared copies are never in a space: with every space hidden and the no-space setting off, a shared recording
    /// is still listed, searched and read. A copy with the id of the user's own hidden recording never stands in for it.
    @Test func sharedCopiesAreUntouched() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.library)
        let hidden = try addSpace("Private", order: 0, claude: false)
        try put(Seeds.ID.recordingA, in: hidden.id)
        noSpace.withLock { $0 = false }
        let shared = try LibraryReaderTests.Shared()
        try shared.put(level: .transcript)
        try shared.put(level: .transcript, id: Seeds.ID.recordingA)
        let reader = LibraryReader(container: container, shared: shared.source,
                                   readsNoSpace: { [noSpace] in noSpace.withLock { $0 } })

        let page = try await reader.recordings(MCPRecordingQuery(limit: 50))
        #expect(page.items.map(\.id) == [shared.recordingID] && page.total == 1)
        #expect(page.items.first?.sharedBy == "Sam")
        #expect(try await reader.recordings(MCPRecordingQuery(terms: ["wombat"])).items.map(\.id) == [shared.recordingID])
        #expect(try await reader.transcript(id: shared.recordingID)?.document.turns.count == 3)
        #expect(try await reader.transcript(id: Seeds.ID.recordingA) == nil)
    }

    // MARK: The gate

    @Test func theGateReadsSpacesAndNoSpace() throws {
        let work = UUID(), personal = UUID(), unordered = UUID()
        let gate = ClaudeSpaceGate(spaces: [
            work: .init(name: "💼 Work", order: 0, readable: true),
            personal: .init(name: "Personal", order: 2, readable: false),
            unordered: .init(name: "Footy club", order: Int.max, readable: false),
        ], readsNoSpace: false)
        #expect(gate.reads(work) && !gate.reads(personal) && !gate.reads(nil) && !gate.reads(UUID()))
        #expect(gate.visibleName(of: work) == "💼 Work")
        #expect(gate.visibleName(of: personal) == nil && gate.visibleName(of: nil) == nil
                && gate.visibleName(of: UUID()) == nil)
        #expect(gate.readableSpaceIDs(named: "WORK") == [work])
        #expect(gate.readableSpaceIDs(named: "personal").isEmpty)
        #expect(gate.unreadableSpaceNames == ["Personal", "Footy club"])
        #expect(gate.hidesAnything)
        #expect(!ClaudeSpaceGate(spaces: [work: .init(name: "Work", order: 0, readable: true)]).hidesAnything)
        #expect(ClaudeSpaceGate(spaces: [:], readsNoSpace: false).hidesAnything)
        #expect(ClaudeSpaceGate(spaces: [:]).reads(nil))
    }

    /// Built from the folders: only spaces count, with their rules (nil rules read as Claude allowed).
    @Test func theGateIsBuiltFromSpacesOnly() throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try seed(.canvas)
        let folders = try container.mainContext.fetch(FetchDescriptor<Folder>())
        let personal = try #require(folders.first { $0.id == Seeds.ID.spacePersonal })
        personal.spaceRules = SpaceRules(claudeCanRead: false)
        let gate = ClaudeSpaceGate(folders: folders)
        #expect(Set(gate.spaces.keys) == Set(Seeds.ID.canvasSpaces))
        #expect(gate.reads(Seeds.ID.spaceFootyClub) && !gate.reads(Seeds.ID.spacePersonal))
        #expect(gate.reads(Seeds.ID.tagHealth))      // a tag's id is no space
        #expect(gate.unreadableSpaceNames == ["Personal"])
    }
}
