import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// What the views read (`summaries-engine.md` "What the views read"): each case of `SummaryStatus` and the order the
/// facts are folded in.
@Suite("Summary status")
struct SummaryStatusTests {
    typealias F = SummaryStatus.Facts
    static let mac = DeviceInfo(id: UUID(), platform: .mac, activeAt: Seeds.Dates.d, label: "MacBook Pro")
    /// An available row on the Mac makes it (D9).
    static let making = SummaryWait.elsewhere(mac, model: "qwen3:14b", until: Seeds.Dates.d.addingTimeInterval(1200))
    /// The Mac's ready row is not open now.
    static let notOpen = SummaryWait.notOpen(mac, model: "qwen3:14b")
    static let readySummary = RecordingSummary.ready(title: "T", overview: "O", method: .structured,
                                                     by: SummaryPlannerTests.by())
    static let declinedSummary = RecordingSummary.declined(.refused, method: .structured, by: SummaryPlannerTests.by())

    static func status(_ change: (inout F) -> Void = { _ in }) -> SummaryStatus {
        var f = F()
        change(&f)
        return SummaryStatus.resolve(f)
    }

    @Test func noSectionWhenNotReadyOrNoSpeech() {
        #expect(Self.status { $0.ready = false } == .none)
        #expect(Self.status { $0.noSpeech = true } == .none)
        #expect(Self.status { $0.eligibility = .noSpeech } == .none)
        #expect(Self.status { $0.ready = false; $0.stored = .ready(Self.readySummary) } == .none)
    }

    @Test func newerAndUnreadableComeFirst() {
        #expect(Self.status { $0.stored = .newer; $0.running = .combining } == .newer)
        #expect(Self.status { $0.stored = .unreadable; $0.here = .unsupported; $0.wait = .noModel } == .unreadable)
    }

    @Test func readyAndItsUpdate() {
        let s = Self.readySummary
        #expect(Self.status { $0.stored = .ready(s) } == .ready(s, update: nil))
        #expect(Self.status { $0.stored = .ready(s); $0.running = .reading(part: 1, of: 3) }
                == .ready(s, update: .updating(.reading(part: 1, of: 3))))
        #expect(Self.status { $0.stored = .ready(s); $0.stale = true } == .ready(s, update: .willUpdate))
        // Stale, this device cannot remake it: only a device that makes summaries announces an update.
        #expect(Self.status { $0.stored = .ready(s); $0.stale = true; $0.here = .unsupported; $0.wait = Self.making }
                == .ready(s, update: .willUpdate))
        #expect(Self.status { $0.stored = .ready(s); $0.stale = true; $0.here = .unsupported; $0.wait = Self.notOpen }
                == .ready(s, update: .willUpdate))
        #expect(Self.status { $0.stored = .ready(s); $0.stale = true; $0.here = .unsupported; $0.wait = .noModel }
                == .ready(s, update: nil))
        #expect(Self.status { $0.stored = .ready(s); $0.stale = true; $0.here = .off; $0.wait = .offElsewhere(Self.mac) }
                == .ready(s, update: nil))
    }

    @Test func declinedSaysWhetherItCanBeTriedAgain() {
        let s = Self.declinedSummary
        #expect(Self.status { $0.stored = .declined(s) } == .declined(s, canRetry: true))
        #expect(Self.status { $0.stored = .declined(s); $0.available = false; $0.here = .unsupported }
                == .declined(s, canRetry: false))
    }

    /// Final review: Try Again, the retry by another model or a remake running on a declined summary shows its
    /// progress, not the old decline with an active Try Again; a stale one with a remake coming shows that wait.
    @Test func aDeclinedSummaryShowsARunAndAComingRemake() {
        let s = Self.declinedSummary
        #expect(Self.status { $0.stored = .declined(s); $0.running = .preparing } == .making(.preparing))
        #expect(Self.status { $0.stored = .declined(s); $0.running = .reading(part: 2, of: 3); $0.here = .off }
                == .making(.reading(part: 2, of: 3)))
        // Stale with a remake coming here: the planner's wait shows.
        #expect(Self.status { $0.stored = .declined(s); $0.stale = true; $0.decision = .wait(.remake, .remake(at: Seeds.Dates.d)) }
                == .held(.inLine))
        #expect(Self.status { $0.stored = .declined(s); $0.stale = true; $0.hold = .lowPower } == .held(.lowPower))
        // Stale, made elsewhere: who makes it.
        #expect(Self.status { $0.stored = .declined(s); $0.stale = true; $0.here = .unsupported; $0.available = false
            $0.wait = Self.making } == .elsewhere(Self.making))
        // Stale with no remake coming: the decline stays.
        #expect(Self.status { $0.stored = .declined(s); $0.stale = true; $0.here = .off; $0.wait = .noModel }
                == .declined(s, canRetry: true))
        #expect(Self.status { $0.stored = .declined(s); $0.stale = true; $0.here = .unsupported; $0.available = false
            $0.wait = .noModel } == .declined(s, canRetry: false))
    }

    /// Final review: a by-hand Summarise that failed shows its failure also when this device makes no summaries
    /// automatically (its switch off, or its model getting ready), not the `.off` line as if nothing was tried.
    @Test func aByHandFailureShowsWhateverThisDevicesState() {
        #expect(Self.status { $0.here = .off; $0.wait = .noModel; $0.failure = .model } == .failed(.model, canRetry: true))
        #expect(Self.status { $0.here = .off; $0.wait = .needsSync; $0.failure = .unknown } == .failed(.unknown, canRetry: true))
        #expect(Self.status { $0.here = .preparing; $0.available = false; $0.wait = .noModel; $0.failure = .model }
                == .failed(.model, canRetry: false))
        // A stored summary keeps its own line.
        let r = Self.readySummary
        #expect(Self.status { $0.stored = .ready(r); $0.here = .off; $0.failure = .model } == .ready(r, update: nil))
    }

    @Test func tooShortBeforeAnyWait() {
        #expect(Self.status { $0.eligibility = .tooShort; $0.here = .unsupported; $0.wait = Self.making } == .tooShort)
    }

    /// `wait` is `.here` whenever the route runs on (or backs off) a row of this device, whatever the legacy state says.
    @Test func makingHeldAndFailedHere() {
        #expect(Self.status { $0.wait = .here("qwen3:14b"); $0.here = .unsupported } == .held(.inLine))
        #expect(Self.status { $0.decision = .wait(.first, .higherRow(until: Seeds.Dates.d)) } == .held(.inLine))
        #expect(Self.status { $0.running = .finishing } == .making(.finishing))
        #expect(Self.status { $0.failure = .model } == .failed(.model, canRetry: true))
        #expect(Self.status { $0.failure = .unknown; $0.hold = .busy } == .failed(.unknown, canRetry: true))
        for hold in SummaryHold.allCases {
            #expect(Self.status { $0.hold = hold } == .held(hold))
        }
        #expect(Self.status { $0.decision = .wait(.first, .unsettled) } == .held(.namesChanging))
        #expect(Self.status { $0.decision = .wait(.first, .handoff(until: Seeds.Dates.d)) } == .held(.inLine))
        #expect(Self.status { $0.decision = .wait(.first, .backfill) } == .held(.inLine))
        #expect(Self.status { $0.decision = .run(.first) } == .held(.inLine))
    }

    @Test func elsewhereThenOffThenNotHereThenNoDevice() {
        // Another device makes it, or could: whatever this device's state.
        let until = Seeds.Dates.d.addingTimeInterval(600)
        for wait in [Self.making, Self.notOpen, .working(Self.mac, model: "qwen3:14b"), .working(Self.mac, model: nil),
                     .waitingHigher(Self.mac, model: "qwen3:14b", until: until),
                     .waitingHigher(nil, model: "qwen3:14b", until: until), .preparingElsewhere(Self.mac),
                     .aiOffElsewhere(Self.mac), .offElsewhere(Self.mac)] {
            #expect(Self.status { $0.here = .off; $0.wait = wait } == .elsewhere(wait))
            #expect(Self.status { $0.here = .preparing; $0.available = false; $0.wait = wait } == .elsewhere(wait))
        }
        // The `.off` rule: this device's switch is off and no other device will make it.
        #expect(Self.status { $0.here = .off; $0.wait = .noModel } == .off(canSummarise: true))
        #expect(Self.status { $0.here = .off; $0.wait = .needsSync } == .off(canSummarise: true))
        #expect(Self.status { $0.here = .off; $0.available = false; $0.wait = .noModel } == .off(canSummarise: false))
        // Not here: Apple Intelligence off, or the model getting ready, and nobody else.
        #expect(Self.status { $0.here = .appleIntelligenceOff; $0.available = false; $0.wait = .noModel }
                == .notHere(.appleIntelligenceOff))
        #expect(Self.status { $0.here = .preparing; $0.available = false; $0.wait = .needsSync } == .notHere(.modelNotReady))
        // An unsupported device with nobody else.
        #expect(Self.status { $0.here = .unsupported; $0.available = false; $0.wait = .needsSync } == .elsewhere(.needsSync))
        #expect(Self.status { $0.here = .unsupported; $0.available = false; $0.wait = .noModel } == .elsewhere(.noModel))
    }

    /// A Mac whose top row is a model server that is not running (or lacks its model) says so, rather than that it
    /// cannot make summaries; another device that will make the summary, or a row of this Mac that will, still wins.
    @Test func aModelServerThatIsDownSaysSo() {
        for reason in [LanguageUnavailableReason.serverNotRunning, .modelNotDownloaded] {
            // A lower row of this Mac makes it (Apple's model): its hold shows.
            #expect(Self.status { $0.here = .ready; $0.wait = .here("Apple's model"); $0.serverDown = reason }
                    == .held(.inLine))
            for wait in [SummaryWait.needsSync, .noModel] {
                #expect(Self.status { $0.here = .unsupported; $0.available = false; $0.wait = wait; $0.serverDown = reason }
                        == .notHere(reason), "\(reason) \(wait)")
            }
            #expect(Self.status { $0.here = .unsupported; $0.wait = Self.making; $0.serverDown = reason }
                    == .elsewhere(Self.making))
            #expect(Self.status { $0.here = .unsupported; $0.wait = Self.notOpen; $0.serverDown = reason }
                    == .elsewhere(Self.notOpen))
            // A ready summary is still shown.
            #expect(Self.status { $0.stored = .ready(Self.readySummary); $0.here = .unsupported; $0.serverDown = reason }
                    == .ready(Self.readySummary, update: nil))
        }
        // Nil keeps today's result.
        for wait in [SummaryWait.needsSync, .noModel] {
            #expect(Self.status { $0.here = .unsupported; $0.wait = wait } == .elsewhere(wait))
        }
    }
}
