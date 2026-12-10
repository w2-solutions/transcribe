import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The merge rules of the shared choices (`model-providers.md` D1 to D3, D6): a Lamport stamp `(rev, by)` orders each
/// part; `list` and `prompt` are won whole and independently; marks are won per row. Every device that holds the same
/// copies reads the same result, whatever order it reads them in.
@Suite("Shared choices")
struct SharedChoicesTests {
    static let a = UUID(uuidString: "A0000000-0000-4000-8000-000000000001")!
    static let b = UUID(uuidString: "B0000000-0000-4000-8000-000000000002")!
    static let now = Date(timeIntervalSince1970: 1_765_000_000)

    typealias Stamp = SharedChoices.Stamp

    @Test func stampOrder() {
        #expect(Stamp(rev: 1, by: Self.b).isBefore(Stamp(rev: 2, by: Self.a)))     // rev first
        #expect(!Stamp(rev: 2, by: Self.a).isBefore(Stamp(rev: 1, by: Self.b)))
        #expect(Stamp(rev: 3, by: Self.a).isBefore(Stamp(rev: 3, by: Self.b)))     // a tie: by `by.uuidString`
        #expect(!Stamp(rev: 3, by: Self.b).isBefore(Stamp(rev: 3, by: Self.a)))
        #expect(!Stamp(rev: 3, by: Self.a).isBefore(Stamp(rev: 3, by: Self.a)))    // never before itself
    }

    static func snapshot(_ id: UUID, _ c: SharedChoices) -> DeviceSnapshot {
        DeviceSnapshot(id: id, platform: .mac, createdAt: now, activeAt: now, report: DeviceReport(auto: true, rows: []),
                       choices: c)
    }

    /// Reads the copies in both orders and from both devices: the result is the same.
    static func merged(_ x: SharedChoices, _ y: SharedChoices) -> EffectiveList {
        let one = ModelList.effective(selfID: a, devices: [snapshot(a, x), snapshot(b, y)], syncOn: true, now: now)
        let two = ModelList.effective(selfID: b, devices: [snapshot(b, y), snapshot(a, x)], syncOn: true, now: now)
        #expect(one.listPart == two.listPart && one.promptPart == two.promptPart && one.marks == two.marks)
        return one
    }

    @Test func theHigherStampWinsAndATieIsSettledAlike() {
        let x = SharedChoices(list: .init(rev: 4, by: Self.a, rows: [], waitMin: 1))
        let y = SharedChoices(list: .init(rev: 4, by: Self.b, rows: [], waitMin: 2))
        #expect(Self.merged(x, y).waitMinutes == 2)
        let z = SharedChoices(list: .init(rev: 5, by: Self.a, rows: [], waitMin: 3))
        #expect(Self.merged(z, y).waitMinutes == 3)
    }

    @Test func listAndPromptAreWonIndependently() {
        let x = SharedChoices(list: .init(rev: 9, by: Self.a, rows: [], waitMin: 7), prompt: .init(rev: 1, by: Self.a, text: "x"))
        let y = SharedChoices(list: .init(rev: 2, by: Self.b, rows: [], waitMin: 0), prompt: .init(rev: 3, by: Self.b, text: nil))
        let l = Self.merged(x, y)
        #expect(l.waitMinutes == 7 && l.listStamp == Stamp(rev: 9, by: Self.a))
        #expect(l.promptPart == y.prompt && l.promptText == nil)   // a reset to the default wins with its stamp
        #expect(l.maxRev == 9)
    }

    @Test func marksAreWonPerRow() {
        let r1 = "\(Self.a.uuidString)|apple", r2 = "\(Self.a.uuidString)|local|ollama|qwen3:14b"
        let x = SharedChoices(marks: [r1: .init(rev: 5, by: Self.a, gone: true), r2: .init(rev: 1, by: Self.a, gone: true)])
        let y = SharedChoices(marks: [r1: .init(rev: 4, by: Self.b, gone: false), r2: .init(rev: 2, by: Self.b, gone: false)])
        let l = Self.merged(x, y)
        #expect(l.marks[r1] == x.marks[r1] && l.marks[r2] == y.marks[r2])
        // A mark written with a lower-case id or a bare Ollama name counts for the same row.
        let z = SharedChoices(marks: [r1.lowercased(): .init(rev: 6, by: Self.b, gone: false),
                                      "\(Self.a.uuidString)|local|ollama|qwen3": .init(rev: 1, by: Self.b, gone: true)])
        let l2 = Self.merged(x, z)
        #expect(l2.marks.count == 3 && l2.marks[r1]?.gone == false && l2.marks["\(Self.a.uuidString)|local|ollama|qwen3:latest"]?.gone == true)
    }
}
