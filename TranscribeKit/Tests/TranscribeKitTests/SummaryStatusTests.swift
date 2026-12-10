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
    static let mac = DeviceInfo(id: UUID(), platform: .mac, activeAt: Seeds.Dates.d)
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
        #expect(Self.status { $0.stored = .unreadable; $0.here = .unsupported; $0.wait = .noDevice } == .unreadable)
    }

    @Test func readyAndItsUpdate() {
        let s = Self.readySummary
        #expect(Self.status { $0.stored = .ready(s) } == .ready(s, update: nil))
        #expect(Self.status { $0.stored = .ready(s); $0.running = .reading(part: 1, of: 3) }
                == .ready(s, update: .updating(.reading(part: 1, of: 3))))
        #expect(Self.status { $0.stored = .ready(s); $0.stale = true } == .ready(s, update: .willUpdate))
        // Stale, this device cannot remake it: only a device that makes summaries announces an update.
        #expect(Self.status { $0.stored = .ready(s); $0.stale = true; $0.here = .unsupported; $0.wait = .making(Self.mac) }
                == .ready(s, update: .willUpdate))
        #expect(Self.status { $0.stored = .ready(s); $0.stale = true; $0.here = .unsupported; $0.wait = .waiting(Self.mac) }
                == .ready(s, update: .willUpdate))
        #expect(Self.status { $0.stored = .ready(s); $0.stale = true; $0.here = .unsupported; $0.wait = .noDevice }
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
            $0.wait = .making(Self.mac) } == .elsewhere(.making(Self.mac)))
        // Stale with no remake coming: the decline stays.
        #expect(Self.status { $0.stored = .declined(s); $0.stale = true; $0.here = .off; $0.wait = .noDevice }
                == .declined(s, canRetry: true))
        #expect(Self.status { $0.stored = .declined(s); $0.stale = true; $0.here = .unsupported; $0.available = false
            $0.wait = .noDevice } == .declined(s, canRetry: false))
    }

    /// Final review: a by-hand Summarise that failed shows its failure also when this device makes no summaries
    /// automatically (its switch off, or its model getting ready), not the `.off` line as if nothing was tried.
    @Test func aByHandFailureShowsWhateverThisDevicesState() {
        #expect(Self.status { $0.here = .off; $0.wait = .noDevice; $0.failure = .model } == .failed(.model, canRetry: true))
        #expect(Self.status { $0.here = .off; $0.wait = .needsSync; $0.failure = .unknown } == .failed(.unknown, canRetry: true))
        #expect(Self.status { $0.here = .preparing; $0.available = false; $0.wait = .noDevice; $0.failure = .model }
                == .failed(.model, canRetry: false))
        // A stored summary keeps its own line.
        let r = Self.readySummary
        #expect(Self.status { $0.stored = .ready(r); $0.here = .off; $0.failure = .model } == .ready(r, update: nil))
    }

    @Test func tooShortBeforeAnyWait() {
        #expect(Self.status { $0.eligibility = .tooShort; $0.here = .unsupported; $0.wait = .making(Self.mac) } == .tooShort)
    }

    @Test func makingHeldAndFailedHere() {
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
        for wait in [SummaryWait.making(Self.mac), .waiting(Self.mac), .preparingElsewhere(Self.mac),
                     .aiOffElsewhere(Self.mac), .offElsewhere(Self.mac)] {
            #expect(Self.status { $0.here = .off; $0.wait = wait } == .elsewhere(wait))
            #expect(Self.status { $0.here = .preparing; $0.available = false; $0.wait = wait } == .elsewhere(wait))
        }
        // The `.off` rule: this device's switch is off and no other device will make it.
        #expect(Self.status { $0.here = .off; $0.wait = .noDevice } == .off(canSummarise: true))
        #expect(Self.status { $0.here = .off; $0.wait = .needsSync } == .off(canSummarise: true))
        #expect(Self.status { $0.here = .off; $0.available = false; $0.wait = .noDevice } == .off(canSummarise: false))
        // Not here: Apple Intelligence off, or the model getting ready, and nobody else.
        #expect(Self.status { $0.here = .appleIntelligenceOff; $0.available = false; $0.wait = .noDevice }
                == .notHere(.appleIntelligenceOff))
        #expect(Self.status { $0.here = .preparing; $0.available = false; $0.wait = .needsSync } == .notHere(.modelNotReady))
        // An unsupported device with nobody else.
        #expect(Self.status { $0.here = .unsupported; $0.available = false; $0.wait = .needsSync } == .elsewhere(.needsSync))
        #expect(Self.status { $0.here = .unsupported; $0.available = false; $0.wait = .noDevice } == .elsewhere(.noDevice))
    }

    /// A Mac whose chosen model server is not running (or lacks its model) says so, rather than that it cannot make
    /// summaries; another device that will make the summary still wins.
    @Test func aModelServerThatIsDownSaysSo() {
        for reason in [LanguageUnavailableReason.serverNotRunning, .modelNotDownloaded] {
            for wait in [SummaryWait.here, .needsSync, .noDevice] {
                #expect(Self.status { $0.here = .unsupported; $0.available = false; $0.wait = wait; $0.serverDown = reason }
                        == .notHere(reason), "\(reason) \(wait)")
            }
            #expect(Self.status { $0.here = .unsupported; $0.wait = .making(Self.mac); $0.serverDown = reason }
                    == .elsewhere(.making(Self.mac)))
            #expect(Self.status { $0.here = .unsupported; $0.wait = .waiting(Self.mac); $0.serverDown = reason }
                    == .elsewhere(.waiting(Self.mac)))
            // A ready summary is still shown.
            #expect(Self.status { $0.stored = .ready(Self.readySummary); $0.here = .unsupported; $0.serverDown = reason }
                    == .ready(Self.readySummary, update: nil))
        }
        // Nil keeps today's result.
        for wait in [SummaryWait.here, .needsSync, .noDevice] {
            #expect(Self.status { $0.here = .unsupported; $0.wait = wait } == .elsewhere(wait))
        }
    }
}
