import Foundation
import FoundationModels
import Observation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeAppleModel

/// The draft's repetition guard reads each section on its own (M09 review): one sentence in three sections is not a
/// loop, a sentence repeated within one section is. Ungated: the partial drafts are made from `GeneratedContent`.
@Suite("Apple draft guard")
struct AppleDraftGuardTests {
    static let sentence = "The team agreed to move the launch to March."

    /// Each key point is a headline with no details unless `details` gives some (by index).
    static func partial(overview: String, keyPoints: [String], details: [[String]] = [], decisions: [String],
                        actions: [String]) throws -> SummaryDraft.PartiallyGenerated {
        let tasks = actions.map { GeneratedContent(properties: ["text": $0]) }
        let items = [GeneratedContent(properties: ["topic": "Tasks", "items": tasks])]
        let points = keyPoints.indices.map { i in
            GeneratedContent(properties: ["headline": keyPoints[i],
                                          "details": details.indices.contains(i) ? details[i] : []])
        }
        let content = GeneratedContent(properties: [
            "title": "Launch planning",
            "overview": overview,
            "keyPoints": points,
            "decisions": decisions,
            "actionItems": items,
        ])
        return try SummaryDraft.PartiallyGenerated(content)
    }

    @Test func oneSentenceInThreeSectionsIsNotALoop() throws {
        let s = Self.sentence
        let draft = try Self.partial(overview: "A planning meeting. \(s)", keyPoints: [s, "Budget is on track for the quarter."],
                                     decisions: [s], actions: ["Send the revised plan to the board by Friday."])
        #expect(draft.keyPoints?.map(\.headline) == [s, "Budget is on track for the quarter."],
                "the content reads as a partial draft")
        #expect(!draft.loops())
        // The same lines read as one text, as before the fix, do trip the guard: this is the case it got wrong.
        let joined = [draft.overview ?? ""] + (draft.keyPoints ?? []).compactMap(\.headline) + (draft.decisions ?? [])
        #expect(RepetitionGuard.standard.check(joined.joined(separator: "\n")) != nil)
    }

    @Test func aSentenceRepeatedWithinOneSectionIsALoop() throws {
        let s = Self.sentence
        #expect(try Self.partial(overview: "\(s) \(s) \(s)", keyPoints: [], decisions: [], actions: []).loops())
        #expect(try Self.partial(overview: "Fine.", keyPoints: [s, s, s], decisions: [], actions: []).loops())
        #expect(try Self.partial(overview: "Fine.", keyPoints: [], decisions: [s, s, s], actions: []).loops())
        #expect(try Self.partial(overview: "Fine.", keyPoints: [], decisions: [], actions: [s, s, s]).loops())
        #expect(!(try Self.partial(overview: "Fine.", keyPoints: [s, s], decisions: [], actions: []).loops()))
        // A key point's details are read with the key points: a detail repeated under a point is a loop.
        #expect(try Self.partial(overview: "Fine.", keyPoints: ["Launch"], details: [[s, s, s]], decisions: [],
                                 actions: []).loops())
    }

    @Test func sectionsNotWrittenYetAreEmpty() {
        #expect(!SummaryDraft.loops(overview: nil, keyPoints: nil, decisions: nil, actionTexts: nil))
        #expect(!SummaryDraft.loops(overview: "x", keyPoints: nil, decisions: nil, actionTexts: nil, guard: .off))
    }
}

/// `AppleLanguageProvider.watch` over a stand-in `Observable` (M09 review): the handler always finds the new value,
/// and a quick second change is never lost.
@Suite("Apple availability watch")
struct AppleAvailabilityWatchTests {
    @Observable final class Source: @unchecked Sendable {
        var value: LanguageAvailability
        init(_ value: LanguageAvailability) { self.value = value }
    }

    /// What the handler read each time it was called.
    final class Seen: Sendable {
        private let list = Mutex<[LanguageAvailability]>([])
        func add(_ value: LanguageAvailability) { list.withLock { $0.append(value) } }
        var values: [LanguageAvailability] { list.withLock { $0 } }
    }

    static func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func theHandlerReadsTheNewValueAndMissesNoQuickChange() async {
        let source = Source(.unavailable(.modelNotReady))
        let seen = Seen()
        let task = AppleLanguageProvider.watch(initial: source.value, { source.value }) { seen.add(source.value) }
        defer { task.cancel() }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(seen.values.isEmpty, "no call before a change")

        source.value = .available
        await Self.waitUntil { seen.values.last == .available }
        #expect(seen.values == [.available], "called once, after the value landed")

        // A quick flap: the handler is called again and, at its last call, finds the final value.
        source.value = .unavailable(.modelNotReady)
        source.value = .unavailable(.appleIntelligenceOff)
        await Self.waitUntil { seen.values.last == .unavailable(.appleIntelligenceOff) }
        #expect(seen.values.last == .unavailable(.appleIntelligenceOff))

        // Setting the same value again calls nothing.
        let count = seen.values.count
        source.value = .unavailable(.appleIntelligenceOff)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(seen.values.count == count)
    }

    @Test func aChangeBeforeTheFirstValueIsNotMissed() async {
        let source = Source(.unavailable(.modelNotReady))
        let seen = Seen()
        let initial = source.value
        source.value = .available
        let task = AppleLanguageProvider.watch(initial: initial, { source.value }) { seen.add(source.value) }
        defer { task.cancel() }
        await Self.waitUntil { !seen.values.isEmpty }
        #expect(seen.values == [.available])
    }
}
