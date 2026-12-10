import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The planner (`summaries-engine.md` "Planner"): one table of facts and the decision each must give.
@Suite("Summary planner")
struct SummaryPlannerTests {
    static let now = Seeds.Dates.d
    static let hash = "h1:current"
    static let device = UUID()

    static func by(inputs: String = hash, version: Int = SummaryInput.version, provider: String = "apple",
                   model: String = "apple.core3") -> RecordingSummary.Provenance {
        RecordingSummary.Provenance(device: device, channel: "iphone", provider: provider, model: model, inputs: inputs,
                                    inputsVersion: version, promptVersion: 1, madeAt: now, how: .auto)
    }
    static func ready(_ by: RecordingSummary.Provenance = by()) -> StoredSummary {
        .ready(.ready(title: "T", overview: "O", method: .structured, by: by))
    }
    static func declined(_ by: RecordingSummary.Provenance = by()) -> StoredSummary {
        .declined(.declined(.refused, method: .structured, by: by))
    }

    /// A recording made here a minute ago, no summary, this device ready, everything settled.
    static func facts(_ change: (inout SummaryPlanner.Facts) -> Void = { _ in }) -> SummaryPlanner.Facts {
        var f = SummaryPlanner.Facts(currentHash: hash, providerKind: "fake", modelID: "fake.8192",
                                     createdAt: now.addingTimeInterval(-60), launchedAt: now.addingTimeInterval(-600),
                                     now: now)
        change(&f)
        return f
    }

    struct Row: CustomTestStringConvertible, Sendable {
        let name: String
        let facts: SummaryPlanner.Facts
        let expected: SummaryPlanner.Decision
        var testDescription: String { name }
    }

    static let rows: [Row] = {
        let later = now.addingTimeInterval(1)
        return [
            Row(name: "no summary, own: runs now", facts: facts(), expected: .run(.first)),
            Row(name: "not ready", facts: facts { $0.ready = false }, expected: .nothing),
            Row(name: "no speech", facts: facts { $0.eligibility = .noSpeech }, expected: .nothing),
            Row(name: "too short", facts: facts { $0.eligibility = .tooShort }, expected: .nothing),
            Row(name: "newer", facts: facts { $0.stored = .newer }, expected: .nothing),
            Row(name: "unreadable", facts: facts { $0.stored = .unreadable }, expected: .nothing),
            Row(name: "current ready", facts: facts { $0.stored = ready() }, expected: .nothing),
            Row(name: "ready from a newer rendering is never stale",
                facts: facts { $0.stored = ready(by(inputs: "h2:x", version: SummaryInput.version + 1)) }, expected: .nothing),
            Row(name: "ready from an older rendering, no change seen",
                facts: facts { $0.stored = ready(by(inputs: "h0:x", version: 0)) }, expected: .nothing),
            Row(name: "ready from an older rendering after a change",
                facts: facts {
                    $0.stored = ready(by(inputs: "h0:x", version: 0))
                    $0.inputChange = .init(origin: .local, at: now.addingTimeInterval(-121))
                }, expected: .run(.remake)),
            Row(name: "stale ready found at launch waits 120 s after launch",
                facts: facts { $0.stored = ready(by(inputs: "h1:old")); $0.launchedAt = now.addingTimeInterval(-60) },
                expected: .wait(.remake, .remake(at: now.addingTimeInterval(60)))),
            Row(name: "stale ready after launch's 120 s", facts: facts { $0.stored = ready(by(inputs: "h1:old")) },
                expected: .run(.remake)),
            Row(name: "local change waits 120 s",
                facts: facts {
                    $0.stored = ready(by(inputs: "h1:old"))
                    $0.inputChange = .init(origin: .local, at: now.addingTimeInterval(-30))
                }, expected: .wait(.remake, .remake(at: now.addingTimeInterval(90)))),
            Row(name: "remote change waits 10 minutes",
                facts: facts {
                    $0.stored = ready(by(inputs: "h1:old"))
                    $0.inputChange = .init(origin: .remote, at: now.addingTimeInterval(-300))
                }, expected: .wait(.remake, .remake(at: now.addingTimeInterval(300)))),
            Row(name: "remote change with no other device that makes summaries waits 120 s",
                facts: facts {
                    $0.stored = ready(by(inputs: "h1:old"))
                    $0.otherReadyDevice = false
                    $0.inputChange = .init(origin: .remote, at: now.addingTimeInterval(-30))
                }, expected: .wait(.remake, .remake(at: now.addingTimeInterval(90)))),
            Row(name: "remote change with no other device that makes summaries, after 120 s",
                facts: facts {
                    $0.stored = ready(by(inputs: "h1:old"))
                    $0.otherReadyDevice = false
                    $0.inputChange = .init(origin: .remote, at: now.addingTimeInterval(-121))
                }, expected: .run(.remake)),
            Row(name: "current declined, same model: nothing",
                facts: facts { $0.stored = declined(by(provider: "fake", model: "fake.8192")) }, expected: .nothing),
            Row(name: "current declined, another model, not tried here: retry",
                facts: facts { $0.stored = declined() }, expected: .run(.retryDeclined)),
            Row(name: "current declined, same provider, another model: retry",
                facts: facts { $0.stored = declined(by(provider: "fake", model: "fake.4096")) },
                expected: .run(.retryDeclined)),
            Row(name: "current declined, another model, already tried here: nothing",
                facts: facts { $0.stored = declined(); $0.declinedHere = hash }, expected: .nothing),
            Row(name: "current declined, another model, tried for older inputs: retry",
                facts: facts { $0.stored = declined(); $0.declinedHere = "h1:old" }, expected: .run(.retryDeclined)),
            Row(name: "current declined, another model, this device not ready: nothing",
                facts: facts { $0.stored = declined(); $0.here = .off }, expected: .nothing),
            Row(name: "stale declined is remade",
                facts: facts { $0.stored = declined(by(inputs: "h1:old", provider: "fake", model: "fake.8192")) },
                expected: .run(.remake)),
            Row(name: "not ready here", facts: facts { $0.here = .unsupported }, expected: .wait(.first, .notReadyHere)),
            Row(name: "switch off here", facts: facts { $0.here = .off }, expected: .wait(.first, .notReadyHere)),
            Row(name: "unsettled", facts: facts { $0.settled = false }, expected: .wait(.first, .unsettled)),
            Row(name: "the backfill not tried yet", facts: facts { $0.awaitsBackfill = true },
                expected: .wait(.first, .backfill)),
            Row(name: "iPhone, older than 30 days, not opened",
                facts: facts { $0.platform = .iPhone; $0.createdAt = now.addingTimeInterval(-31 * 24 * 3600) },
                expected: .wait(.first, .outsideWindow)),
            Row(name: "iPhone, older than 30 days, opened",
                facts: facts { $0.platform = .iPhone; $0.createdAt = now.addingTimeInterval(-31 * 24 * 3600); $0.opened = true },
                expected: .run(.first)),
            Row(name: "Mac, older than 30 days",
                facts: facts { $0.createdAt = now.addingTimeInterval(-365 * 24 * 3600) }, expected: .run(.first)),
            Row(name: "in backoff", facts: facts { $0.retryAt = later }, expected: .wait(.first, .backoff(until: later))),
            Row(name: "backoff over", facts: facts { $0.retryAt = now }, expected: .run(.first)),
            Row(name: "another device's, its channel has a ready device: waits 30 min after it ended",
                facts: facts { $0.own = false; $0.otherReadyDeviceOfChannel = true; $0.duration = 600 },
                expected: .wait(.first, .handoff(until: now.addingTimeInterval(-60 + 600 + 1800)))),
            Row(name: "another device's, the handoff wait is over",
                facts: facts {
                    $0.own = false; $0.otherReadyDeviceOfChannel = true; $0.duration = 600
                    $0.createdAt = now.addingTimeInterval(-2401)
                }, expected: .run(.first)),
            Row(name: "another device's, no ready device of its channel: runs now",
                facts: facts { $0.own = false }, expected: .run(.first)),
        ]
    }()

    @Test(arguments: rows) func decides(_ row: Row) {
        #expect(SummaryPlanner.decide(row.facts) == row.expected)
    }

    @Test func staleness() {
        let s = RecordingSummary.ready(title: nil, overview: "O", method: .structured, by: Self.by(inputs: "h1:a"))
        #expect(!SummaryPlanner.isStale(s, currentHash: "h1:a", changeSeen: true))
        #expect(SummaryPlanner.isStale(s, currentHash: "h1:b", changeSeen: false))
        let older = RecordingSummary.ready(title: nil, overview: "O", method: .structured,
                                           by: Self.by(inputs: "h0:a", version: 0))
        #expect(!SummaryPlanner.isStale(older, currentHash: "h1:b", changeSeen: false))
        #expect(SummaryPlanner.isStale(older, currentHash: "h1:b", changeSeen: true))
        let newer = RecordingSummary.ready(title: nil, overview: "O", method: .structured,
                                           by: Self.by(inputs: "h2:a", version: SummaryInput.version + 1))
        #expect(!SummaryPlanner.isStale(newer, currentHash: "h1:b", changeSeen: true))
    }

    @Test func backoffSteps() {
        #expect(SummaryPolicy.backoff(failures: 1) == 60)
        #expect(SummaryPolicy.backoff(failures: 2) == 600)
        #expect(SummaryPolicy.backoff(failures: 3) == 3_600)
        #expect(SummaryPolicy.backoff(failures: 4) == 21_600)
        #expect(SummaryPolicy.backoff(failures: 9) == 21_600)
        let now = Self.now
        #expect(SummaryPolicy.retryAt(failures: 1, error: .timeout, now: now) == now.addingTimeInterval(60))
        let until = now.addingTimeInterval(900)
        #expect(SummaryPolicy.retryAt(failures: 1, error: .rateLimited(until: until), now: now) == until)
        #expect(SummaryPolicy.retryAt(failures: 2, error: .rateLimited(until: now), now: now) == now.addingTimeInterval(600))
        #expect(SummaryPolicy.failure(for: .other(code: 3)) == .unknown)
        #expect(SummaryPolicy.failure(for: .timeout) == .model)
    }

    @Test func capability() {
        #expect(SummaryJobs.capability(kind: .apple, availability: .available, autoSummaries: true) == .ready)
        #expect(SummaryJobs.capability(kind: .apple, availability: .available, autoSummaries: false) == .off)
        #expect(SummaryJobs.capability(kind: .fake, availability: .unavailable(.appleIntelligenceOff), autoSummaries: true)
                == .appleIntelligenceOff)
        #expect(SummaryJobs.capability(kind: .apple, availability: .unavailable(.modelNotReady), autoSummaries: true)
                == .preparing)
        #expect(SummaryJobs.capability(kind: .apple, availability: .unavailable(.deviceNotEligible), autoSummaries: true)
                == .unsupported)
        // A model server on this Mac makes summaries while it is ready; without its server or model it cannot.
        #expect(SummaryJobs.capability(kind: .localServer, availability: .available, autoSummaries: true) == .ready)
        #expect(SummaryJobs.capability(kind: .localServer, availability: .available, autoSummaries: false) == .off)
        for reason in [LanguageUnavailableReason.notSetUp, .serverNotRunning, .modelNotDownloaded] {
            #expect(SummaryJobs.capability(kind: .localServer, availability: .unavailable(reason), autoSummaries: true)
                    == .unsupported)
        }
        #expect(SummaryJobs.capability(kind: .remoteAPI, availability: .available, autoSummaries: true) == .unsupported)
    }
}
