import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The stored summary format (`summaries.md` "RecordingSummary" and "Reading a summary"): limits, sorted keys, the
/// header-first read, and the derived device id in `by.device`.
@Suite("Recording summary format")
struct RecordingSummaryTests {
    static let madeAt = Date(timeIntervalSince1970: 1_796_000_000.123)

    static func by(device: UUID = UUID(uuidString: "D8000000-0000-4000-8000-000000000001")!,
                   how: RecordingSummary.How = .auto) -> RecordingSummary.Provenance {
        RecordingSummary.Provenance(device: device, channel: CaptureChannel.mac, provider: "apple", model: "apple.core3",
                                    inputs: "h1:0dfea9ccc68090719dc9b1a071ff0881", promptVersion: 1, madeAt: madeAt,
                                    how: how)
    }

    static func ready(title: String? = "Launch plan") -> RecordingSummary {
        .ready(title: title, overview: "The team agreed to ship on Friday.", keyPoints: ["Ship Friday"],
               decisions: ["Ship"], actionItems: [.init(text: "Write the notes", owner: "Karan")], method: .structured,
               by: by())
    }

    // MARK: Limits

    @Test func titleIsOneLineAndAtMostSixtyCharacters() throws {
        var s = Self.ready(title: "  Weekly\nsync   about the\tlaunch  ")
        #expect(s.limited().title == "Weekly sync about the launch")
        s.title = String(repeating: "a", count: 59) + " bcd"
        let cut = try #require(s.limited().title)
        #expect(cut.count <= RecordingSummary.titleLimit && cut == String(repeating: "a", count: 59))
        s.title = " \n "
        #expect(s.limited().title == nil)
        s.title = ""
        #expect(s.limited().title == nil)
    }

    @Test func overviewListsAndOwnersAreLimited() {
        var s = Self.ready()
        s.overview = String(repeating: "x", count: 1_500)
        // Blank items come first: they are dropped before the cap of 20 (a storage guard only; the prompts ask for no
        // number of points since 2026-12-11), so no real item is lost to them.
        #expect(RecordingSummary.itemsPerListLimit == 20)
        s.keyPoints = ["", "  ", "\n"] + (1...25).map { "Point \($0)" } + [""]
        s.decisions = ["  ", String(repeating: "d", count: 400)]
        s.actionItems = [.init(text: "", owner: "Nobody"), .init(text: " \t ", owner: nil)]
            + (1...21).map { .init(text: "Do \($0)", owner: $0 == 1 ? String(repeating: "o", count: 70) : " ") }
            + [.init(text: " \n ", owner: "Nobody")]
        let l = s.limited()
        #expect(l.overview.count == RecordingSummary.overviewLimit)
        #expect(l.keyPoints == (1...20).map { "Point \($0)" })
        #expect(l.decisions == [String(repeating: "d", count: RecordingSummary.itemLimit)])
        #expect(l.actionItems.map(\.text) == (1...20).map { "Do \($0)" })
        #expect(l.actionItems.first?.owner == String(repeating: "o", count: RecordingSummary.ownerLimit))
        #expect(l.actionItems.dropFirst().allSatisfy { $0.owner == nil })
        #expect(!l.actionItems.contains { $0.text.isEmpty })
        // What is stored is the limited value.
        #expect(RecordingSummary.read(try? s.encode()) == .ready(l))
    }

    // MARK: Encoding

    @Test func encodingUsesSortedKeysWithoutPrettyPrintAndIsStable() throws {
        let s = Self.ready()
        let data = try s.encode()
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("\n") && !json.contains(": "))
        #expect(json.hasPrefix(#"{"actionItems":[{"owner":"Karan","text":"Write the notes"}],"by":{"channel":"mac","#))
        #expect(json.contains(#""by":{"channel":"mac","device":"D8000000-0000-4000-8000-000000000001","how":"auto","inputs":"h1:0dfea9ccc68090719dc9b1a071ff0881","inputsVersion":1,"madeAt":1796000000123,"model":"apple.core3","promptVersion":1,"provider":"apple"}"#))
        #expect(json.hasSuffix(#""status":"ready","title":"Launch plan","v":1}"#))
        // nil values are left out (`declined`, `partial`).
        #expect(!json.contains("declined") && !json.contains("partial"))
        // The same value always gives the same bytes, and reads back as itself.
        #expect(try s.encode() == data)
        #expect(RecordingSummary.read(data) == .ready(s))
        #expect(Self.by().madeAtDate.timeIntervalSince1970 == 1_796_000_000.123)
    }

    @Test func aDeclinedResultReadsDeclinedWithNoTitle() throws {
        let s = RecordingSummary.declined(.guardrail, method: .plainText, by: Self.by())
        let stored = RecordingSummary.read(try s.encode())
        #expect(stored == .declined(s))
        #expect(stored.summary?.declined == .guardrail && stored.autoTitle == nil && stored.isPresent)
    }

    // MARK: Reading

    @Test func nilReadsAsNone() {
        #expect(RecordingSummary.read(nil) == StoredSummary.none)
        #expect(!StoredSummary.none.isPresent && StoredSummary.none.summary == nil)
    }

    @Test func aV2SummaryWithANewMethodReadsAsNewer() {
        // A newer build's summary: a method and a nested field this build does not know, and no `overview`.
        let json = #"{"by":{"device":"D8000000-0000-4000-8000-000000000001","engine":{"name":"x"}},"method":"transcriptMap","sections":[{"heading":"Intro"}],"status":"ready","title":"From the future","v":2}"#
        let stored = RecordingSummary.read(Data(json.utf8))
        #expect(stored == .newer)
        #expect(stored.isPresent && stored.summary == nil && stored.autoTitle == nil)
    }

    @Test func anUnknownMethodInVersionOneIsKept() throws {
        var s = Self.ready()
        s.method = "notesFirst"
        let data = try s.encode()
        let read = try #require(RecordingSummary.read(data).summary)
        #expect(read.method == "notesFirst" && read.knownMethod == nil)
        #expect(try read.encode() == data)
    }

    @Test func garbageReadsAsUnreadable() throws {
        #expect(RecordingSummary.read(Data("not json".utf8)) == .unreadable)
        #expect(RecordingSummary.read(Data()) == .unreadable)
        #expect(RecordingSummary.read(Data(#"{"status":"ready"}"#.utf8)) == .unreadable)          // no header `v`
        #expect(RecordingSummary.read(Data(#"{"v":1,"status":"ready"}"#.utf8)) == .unreadable)    // no body
        var json = String(decoding: try Self.ready().encode(), as: UTF8.self)
        json = json.replacingOccurrences(of: #""status":"ready""#, with: #""status":"maybe""#)
        #expect(RecordingSummary.read(Data(json.utf8)) == .unreadable)                            // unknown status
        let unreadable = RecordingSummary.read(Data("{".utf8))
        #expect(unreadable.isPresent && unreadable.summary == nil && unreadable.autoTitle == nil)
    }

    // MARK: Provenance

    @Test func byDeviceIsTheDerivedID() throws {
        let installID = "4C1D5B2E-INSTALL-A"
        let derived = try #require(DeviceRecordID.id(installID: installID))
        // Stable, a version 8 RFC 9562 UUID, distinct per install and from other derived ids.
        #expect(DeviceRecordID.id(installID: installID) == derived)
        #expect(derived.uuidString.dropFirst(14).first == "8")
        #expect(["8", "9", "A", "B"].contains(derived.uuidString.dropFirst(19).first.map(String.init)))
        #expect(DeviceRecordID.id(installID: "4C1D5B2E-INSTALL-B") != derived)
        #expect(DictationWordRules.id(forKey: installID) != derived)
        #expect(DeviceRecordID.id(installID: "") == nil)
        // Golden: this id is every device's `Device` record id and every summary's `by.device`, so it must never
        // change between app versions. Worked out outside Swift (Python hashlib): the first 16 bytes of
        // SHA-256("ai.w2solutions.transcribe.device:4C1D5B2E-INSTALL-A"), with the version 8 and variant bits set.
        #expect(derived == UUID(uuidString: "A4BA0FA0-C626-8FA3-8838-116DD6727D47"))
        #expect(DeviceRecordID.id(of: FixedDeviceIdentity(installID)) == derived)

        // A summary stamps the derived id; the raw install id never appears in what is stored and synced.
        let json = String(decoding: try RecordingSummary.ready(title: "T", overview: "O", method: .structured,
                                                               by: Self.by(device: derived)).encode(), as: UTF8.self)
        #expect(json.contains(derived.uuidString) && !json.contains(installID))
    }

    // MARK: Key point details (2026-12-11)

    @Test func detailsStayWithTheirPointAndAreLimited() throws {
        var s = Self.ready()
        s.keyPoints = ["Naming", "  ", "Search", "Rollout"]
        s.keyPointDetails = [["Second brain became Excalibur", " "], ["lost with its blank point"],
                             Array(repeating: "detail", count: 20), []]
        let limited = s.limited()
        #expect(limited.keyPoints == ["Naming", "Search", "Rollout"])
        #expect(limited.keyPointDetails?.count == 2, "the last point's empty details are left out")
        #expect(limited.details(ofPoint: 0) == ["Second brain became Excalibur"])
        #expect(limited.details(ofPoint: 1).count == RecordingSummary.detailsPerPointLimit)
        #expect(limited.details(ofPoint: 2).isEmpty)
        #expect(limited.hasPointDetails)
    }

    /// A summary without details encodes exactly as before them, so older builds and hashes see no change.
    @Test func noDetailsLeavesTheJSONUnchanged() throws {
        var s = Self.ready()
        s.keyPointDetails = [[], []]
        let json = String(decoding: try s.encode(), as: UTF8.self)
        #expect(!json.contains("keyPointDetails"))
        #expect(try s.encode() == (try Self.ready().encode()))
    }

    /// A grouped summary round-trips, and the JSON an older build reads still has the headlines as `keyPoints`.
    @Test func groupedSummaryRoundTripsAndKeepsHeadlinesForOlderBuilds() throws {
        var s = Self.ready()
        s.keyPoints = ["Naming", "Search"]
        s.keyPointDetails = [["Second brain became Excalibur"], ["Vector search", "Graph database"]]
        let data = try s.encode()
        guard case .ready(let back) = RecordingSummary.read(data) else { Issue.record("not ready"); return }
        #expect(back.keyPointGroups == [.init(point: "Naming", details: ["Second brain became Excalibur"]),
                                        .init(point: "Search", details: ["Vector search", "Graph database"])])
        struct OlderBuild: Decodable { let keyPoints: [String] }
        #expect(try JSONDecoder().decode(OlderBuild.self, from: data).keyPoints == ["Naming", "Search"])
    }

    /// Action topics are runs over the full task list: every task stays in `actionItems` (an older build shows them
    /// all), limits recount the runs, and flat actions store no runs.
    @Test func actionTopicsAreRunsOverEveryTask() throws {
        var s = Self.ready()
        s.actionItems = [.init(text: "Write the rules", owner: "Karan"), .init(text: " "), .init(text: "Review"),
                         .init(text: "Book the demo")]
        s.actionGroups = [.init(title: "Governance", count: 3), .init(title: " ", count: 1)]
        let limited = s.limited()
        #expect(limited.actionItems.map(\.text) == ["Write the rules", "Review", "Book the demo"])
        #expect(limited.actionGroups == [.init(title: "Governance", count: 2), .init(title: nil, count: 1)])
        #expect(limited.actionItemGroups.map(\.title) == ["Governance", nil])
        // A count past the end is cut short; tasks after the last run have no topic.
        #expect(RecordingSummary.actionItemGroups([.init(text: "a"), .init(text: "b")], [.init(title: "T", count: 5)])
            == [.init(title: "T", items: [.init(text: "a"), .init(text: "b")])])
        #expect(RecordingSummary.actionItemGroups([.init(text: "a"), .init(text: "b")], [.init(title: "T", count: 1)])
            == [.init(title: "T", items: [.init(text: "a")]), .init(title: nil, items: [.init(text: "b")])])
        // Flat: no key in the JSON.
        let json = String(decoding: try Self.ready().encode(), as: UTF8.self)
        #expect(!json.contains("actionGroups"))
        struct OlderBuild: Decodable { struct Item: Decodable { let text: String }; let actionItems: [Item] }
        #expect(try JSONDecoder().decode(OlderBuild.self, from: s.encode()).actionItems.count == 3)
    }

    /// The 20-item cap counts tasks across every topic.
    @Test func theItemCapCountsTasksAcrossTopics() {
        var s = Self.ready()
        s.actionItems = (0..<25).map { .init(text: "Task \($0)") }
        s.actionGroups = [.init(title: "A", count: 15), .init(title: "B", count: 10)]
        let limited = s.limited()
        #expect(limited.actionItems.count == RecordingSummary.itemsPerListLimit)
        #expect(limited.actionGroups == [.init(title: "A", count: 15), .init(title: "B", count: 5)])
    }
}
