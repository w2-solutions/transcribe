import Foundation
import Synchronization
import Testing
@testable import TranscribeCore

/// A 20+ character sentence three times, or three copies of a 40+ character run at the tail, trips the guard; the
/// kept text ends before the first repeat (`summaries-engine.md` "Per call").
@Suite struct RepetitionGuardTests {
    let g = RepetitionGuard.standard

    @Test func aSentenceThreeTimesTrips() {
        let text = "We agreed on the plan. The quote comes on Friday. The quote comes on Friday. "
            + "The quote comes on Friday. More text"
        let hit = g.check(text)
        #expect(hit == .init(kind: .sentence, kept: "We agreed on the plan. The quote comes on Friday."))
    }

    @Test func twiceIsNotALoop() {
        #expect(g.check("The quote comes on Friday. The quote comes on Friday. Then we left.") == nil)
    }

    @Test func shortSentencesDoNotCount() {
        #expect(g.check("Yes. Yes. Yes. Yes. Okay then. Okay then. Okay then.") == nil)
        // 19 letters and digits: under the 20 needed.
        #expect(g.check("Abcdefghijklmnopqrs. Abcdefghijklmnopqrs. Abcdefghijklmnopqrs.") == nil)
        #expect(g.check("Abcdefghijklmnopqrst. Abcdefghijklmnopqrst. Abcdefghijklmnopqrst.")?.kind == .sentence)
    }

    @Test func sentencesCompareWithoutCaseAccentsPunctuationOrSpacing() {
        let text = "The café opens at nine today! the cafe opens at nine today.  THE CAFÉ, opens at   nine today?"
        #expect(g.check(text) == .init(kind: .sentence, kept: "The café opens at nine today!"))
    }

    @Test func lineBreaksEndSentences() {
        let text = "POINTS:\n- Send the drawings to Karan\n- Send the drawings to Karan\n- Send the drawings to Karan\n"
        #expect(g.check(text) == .init(kind: .sentence, kept: "POINTS:\n- Send the drawings to Karan"))
    }

    @Test func aDecimalPointDoesNotEndASentence() {
        // "3.5" is not a sentence end, so "costs 3" never forms a sentence of its own.
        let text = "The new quote costs 3.5 thousand dollars in total. The new quote costs 3.5 thousand dollars in total."
        #expect(g.check(text) == nil)
    }

    @Test func aRunAtTheTailTrips() {
        let unit = "alpha beta gamma delta epsilon zeta eta theta "   // 47 characters, no sentence end
        let text = "notes " + String(repeating: unit, count: 3)
        #expect(g.check(text) == .init(kind: .run, kept: "notes alpha beta gamma delta epsilon zeta eta theta"))
        // Two copies are not a loop.
        #expect(g.check("notes " + String(repeating: unit, count: 2)) == nil)
    }

    @Test func aRunNeedsFortyCharacters() {
        let unit = "one two three four five six seven "   // 34 characters
        #expect(g.check(String(repeating: unit, count: 3)) == nil)
        // Many copies of a short unit still make a 40+ character run that repeats three times.
        #expect(g.check(String(repeating: unit, count: 8))?.kind == .run)
    }

    @Test func aRunMatchesWhateverTheSpacing() {
        let text = "intro alpha beta gamma delta epsilon zeta eta theta\nalpha beta  gamma delta epsilon zeta eta theta "
            + "alpha beta gamma delta epsilon zeta eta\ttheta"
        #expect(g.check(text) == .init(kind: .run, kept: "intro alpha beta gamma delta epsilon zeta eta theta"))
    }

    @Test func whenBothTripTheSentenceCutWins() {
        // 48 characters a copy: both signs trip. The run's copies start at "." of "here." (". The … said"), so its
        // cut would drop the final full stop; the sentence's cut keeps it.
        let text = "Start here. " + String(repeating: "The supplier quote comes on Friday, Karan said. ", count: 3)
        #expect(g.check(text) == .init(kind: .sentence, kept: "Start here. The supplier quote comes on Friday, Karan said."))
        let sentencesOff = RepetitionGuard(minSentenceLength: 1_000)
        #expect(sentencesOff.check(text) == .init(kind: .run, kept: "Start here. The supplier quote comes on Friday, Karan said"))
    }

    @Test func ordinaryTextPasses() {
        let text = """
        Karan went over the supplier quote. Liam asked whether the drawings were ready. Karan said the drawings \
        would follow on Friday. They agreed to meet again next week. Liam said he would send the drawings. Karan \
        said the quote comes on Friday. Liam said that sounds good.
        """
        #expect(g.check(text) == nil)
    }

    @Test func offNeverTrips() {
        let text = String(repeating: "The quote comes on Friday. ", count: 10)
        #expect(RepetitionGuard.off.check(text) == nil)
        #expect(g.check(text) != nil)
    }

    @Test func watchStopsAtTheFirstHit() async throws {
        let loop = "The quote comes on Friday, Karan said."
        let snapshots = (1...10).map { n in Array(repeating: loop, count: n).joined(separator: " ") }
        let taken = TakeCounter()
        let stream = AsyncStream<String>(unfolding: {
            taken.count.withLock { n -> String? in
                guard n < snapshots.count else { return nil }
                defer { n += 1 }
                return snapshots[n]
            }
        })
        let result = try await g.watch(stream)
        #expect(result == GenerationResult(text: loop, repetition: .sentence))
        #expect(result.stoppedForRepetition)
        #expect(taken.count.withLock { $0 } == 3)   // the third snapshot tripped it; nothing more was read
    }

    @Test func watchReturnsTheLastSnapshotWithoutALoop() async throws {
        let snapshots = ["Karan", "Karan went over", "Karan went over the quote."]
        let stream = AsyncStream<String> { c in
            for s in snapshots { c.yield(s) }
            c.finish()
        }
        let result = try await g.watch(stream)
        #expect(result == GenerationResult(text: "Karan went over the quote."))
        #expect(!result.stoppedForRepetition)
    }

    @Test func watchRethrowsTheStreamsError() async {
        let stream = AsyncThrowingStream<String, any Error> { c in
            c.yield("Karan went over")
            c.finish(throwing: LanguageError.guardrail)
        }
        await #expect(throws: LanguageError.guardrail) { try await g.watch(stream) }
    }
}

private final class TakeCounter: Sendable {
    let count = Mutex(0)
}
