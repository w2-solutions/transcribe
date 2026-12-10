import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The planner (`summaries-engine.md` "Planner", `model-providers.md` §3): one table of facts, the chooser's route
/// among them, and the decision each must give.
@Suite("Summary planner")
struct SummaryPlannerTests {
    static let now = Seeds.Dates.d
    static let hash = "h1:current"
    static let device = UUID()
    static let other = UUID()
    /// This device's Apple row, run by the fake provider.
    static let ownApple = RowRef(device: device, key: .apple)
    static let ownQwen = RowRef(device: device, key: .local(.ollama, "qwen3:14b"))
    static let otherApple = RowRef(device: other, key: .apple)
    static let fakeIdentity = ModelChooser.Identity(provider: "fake", model: "fake.8192")

    static func by(inputs: String = hash, version: Int = SummaryInput.version, provider: String = "apple",
                   model: String = "apple.core3", prompt: String? = nil) -> RecordingSummary.Provenance {
        RecordingSummary.Provenance(device: device, channel: "iphone", provider: provider, model: model, inputs: inputs,
                                    inputsVersion: version, promptVersion: 1, prompt: prompt, madeAt: now, how: .auto)
    }
    /// Custom summary instructions (`SummaryPrompts.promptID`).
    static let p1 = "p1:00112233445566aa"
    static let p2 = "p1:00112233445566bb"
    static func ready(_ by: RecordingSummary.Provenance = by()) -> StoredSummary {
        .ready(.ready(title: "T", overview: "O", method: .structured, by: by))
    }
    static func declined(_ by: RecordingSummary.Provenance = by()) -> StoredSummary {
        .declined(.declined(.refused, method: .structured, by: by))
    }

    /// A recording made here a minute ago, no summary, routed to this device's Apple row, everything settled.
    static func facts(_ change: (inout SummaryPlanner.Facts) -> Void = { _ in }) -> SummaryPlanner.Facts {
        var f = SummaryPlanner.Facts(currentHash: hash, route: .run(ownApple, plan: [ownApple]),
                                     routeIdentity: fakeIdentity, createdAt: now.addingTimeInterval(-60),
                                     launchedAt: now.addingTimeInterval(-600), now: now)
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
            Row(name: "current declined, another model, the route goes to another device: nothing here",
                facts: facts { $0.stored = declined(); $0.route = .elsewhere(otherApple, until: later); $0.routeIdentity = nil },
                expected: .nothing),
            Row(name: "current declined, another model, another device works on it: nothing here",
                facts: facts { $0.stored = declined(); $0.route = .working(device: other, until: later); $0.routeIdentity = nil },
                expected: .nothing),
            Row(name: "current declined, no row can retry: nothing",
                facts: facts { $0.stored = declined(); $0.route = .noModel; $0.routeIdentity = nil }, expected: .nothing),
            Row(name: "current declined, the retry's row is backed off: waits for it",
                facts: facts { $0.stored = declined(); $0.route = .backoff(until: later); $0.routeIdentity = nil },
                expected: .wait(.retryDeclined, .backoff(until: later))),
            Row(name: "current declined, a higher row is waited for: waits",
                facts: facts { $0.stored = declined(); $0.route = .waitForHigher(ownQwen, until: later); $0.routeIdentity = nil },
                expected: .wait(.retryDeclined, .higherRow(until: later))),
            Row(name: "current declined, the route's identity unknown: nothing",
                facts: facts { $0.stored = declined(); $0.routeIdentity = nil }, expected: .nothing),
            // A decline made under other summary instructions may have been caused by them: one more try, by any model
            // (the decliner's too), once per device and instructions.
            Row(name: "current declined under custom instructions, now the default, same model: retry",
                facts: facts { $0.stored = declined(by(provider: "fake", model: "fake.8192", prompt: p1)) },
                expected: .run(.retryDeclined)),
            Row(name: "current declined under the default, now custom, same model: retry",
                facts: facts { $0.stored = declined(by(provider: "fake", model: "fake.8192")); $0.promptID = p2 },
                expected: .run(.retryDeclined)),
            Row(name: "current declined under other instructions, the route's identity unknown: retry",
                facts: facts { $0.stored = declined(by(prompt: p1)); $0.routeIdentity = nil },
                expected: .run(.retryDeclined)),
            Row(name: "current declined under other instructions, already declined here under these: nothing",
                facts: facts { $0.stored = declined(by(provider: "fake", model: "fake.8192", prompt: p1)); $0.declinedHere = hash },
                expected: .nothing),
            Row(name: "current declined under other instructions, declined here under the old ones: retry",
                facts: facts {
                    $0.stored = declined(by(provider: "fake", model: "fake.8192", prompt: p1))
                    $0.declinedHere = hash + "|" + p1
                    $0.promptID = p2
                }, expected: .run(.retryDeclined)),
            Row(name: "current declined under these custom instructions, same model: nothing",
                facts: facts { $0.stored = declined(by(provider: "fake", model: "fake.8192", prompt: p2)); $0.promptID = p2 },
                expected: .nothing),
            Row(name: "current declined under these custom instructions, another model, tried here under them: nothing",
                facts: facts { $0.stored = declined(by(prompt: p2)); $0.promptID = p2; $0.declinedHere = hash + "|" + p2 },
                expected: .nothing),
            Row(name: "current declined under other instructions, the route goes to another device: nothing here",
                facts: facts {
                    $0.stored = declined(by(prompt: p1)); $0.route = .elsewhere(otherApple, until: later); $0.routeIdentity = nil
                }, expected: .nothing),
            Row(name: "stale declined is remade",
                facts: facts { $0.stored = declined(by(inputs: "h1:old", provider: "fake", model: "fake.8192")) },
                expected: .run(.remake)),
            Row(name: "no model can make it", facts: facts { $0.route = .noModel }, expected: .wait(.first, .notReadyHere)),
            Row(name: "no model comes before unsettled",
                facts: facts { $0.route = .noModel; $0.settled = false }, expected: .wait(.first, .notReadyHere)),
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
            Row(name: "the job's backoff after a store error", facts: facts { $0.retryAt = later },
                expected: .wait(.first, .backoff(until: later))),
            Row(name: "the job's backoff over", facts: facts { $0.retryAt = now }, expected: .run(.first)),
            Row(name: "every row that could run is backed off", facts: facts { $0.route = .backoff(until: later) },
                expected: .wait(.first, .backoff(until: later))),
            Row(name: "an available row on another device has until its hand-over",
                facts: facts { $0.route = .elsewhere(otherApple, until: later) },
                expected: .wait(.first, .handoff(until: later))),
            Row(name: "another device reports working on it",
                facts: facts { $0.route = .working(device: other, until: later) },
                expected: .wait(.first, .handoff(until: later))),
            Row(name: "a higher row is waited for",
                facts: facts { $0.route = .waitForHigher(ownQwen, until: later) },
                expected: .wait(.first, .higherRow(until: later))),
            Row(name: "another device's recording routed here runs now (no channel hand-off any more)",
                facts: facts { $0.duration = 600 }, expected: .run(.first)),
            Row(name: "a remake routed elsewhere waits for the hand-over, not the remake delay",
                facts: facts {
                    $0.stored = ready(by(inputs: "h1:old"))
                    $0.route = .elsewhere(otherApple, until: later)
                }, expected: .wait(.remake, .handoff(until: later))),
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

    /// The legacy `summarizer` V9 devices read (§4 "The legacy Device fields"), from this device's rows in the list.
    @Test func legacyState() {
        let qwen = ModelKey.local(.ollama, "qwen3:14b")
        #expect(SummaryJobs.legacyState(rows: [(.apple, .ready)], auto: true) == .ready)
        #expect(SummaryJobs.legacyState(rows: [(.apple, .ready)], auto: false) == .off)
        #expect(SummaryJobs.legacyState(rows: [(qwen, .notRunning), (.apple, .ready)], auto: true) == .ready)
        #expect(SummaryJobs.legacyState(rows: [(qwen, .ready), (.apple, .aiOff)], auto: true) == .ready)
        #expect(SummaryJobs.legacyState(rows: [(.apple, .aiOff)], auto: true) == .appleIntelligenceOff)
        #expect(SummaryJobs.legacyState(rows: [(qwen, .notRunning), (.apple, .preparing)], auto: true) == .preparing)
        #expect(SummaryJobs.legacyState(rows: [(.apple, .unavailable)], auto: true) == .unsupported)
        // A model server that is down, and no Apple row (a device that can't run it).
        #expect(SummaryJobs.legacyState(rows: [(qwen, .notRunning)], auto: true) == .unsupported)
        #expect(SummaryJobs.legacyState(rows: [], auto: true) == .unsupported)
        // A row whose status is not known reads as not ready.
        #expect(SummaryJobs.legacyState(rows: [(.apple, nil)], auto: true) == .unsupported)
        // A key this build cannot choose never makes the device ready.
        #expect(SummaryJobs.legacyState(rows: [(.unknown("future|x"), .ready)], auto: true) == .unsupported)
    }

    /// What the chooser is told about a stored summary: the kind its stored value alone gives, and the decliner only
    /// for a current decline (D15).
    @Test func pendingKindAndDecliner() {
        #expect(SummaryPlanner.pendingKind(stored: .none, currentHash: Self.hash, changeSeen: false) == .first)
        #expect(SummaryPlanner.pendingKind(stored: Self.ready(), currentHash: Self.hash, changeSeen: false) == nil)
        #expect(SummaryPlanner.pendingKind(stored: Self.ready(Self.by(inputs: "h1:old")), currentHash: Self.hash,
                                           changeSeen: false) == .remake)
        #expect(SummaryPlanner.pendingKind(stored: Self.declined(), currentHash: Self.hash, changeSeen: false)
                == .retryDeclined)
        #expect(SummaryPlanner.pendingKind(stored: .newer, currentHash: Self.hash, changeSeen: false) == nil)
        #expect(SummaryPlanner.decliner(stored: Self.declined(), currentHash: Self.hash, changeSeen: false)
                == ModelChooser.Identity(provider: "apple", model: "apple.core3"))
        #expect(SummaryPlanner.decliner(stored: Self.declined(Self.by(inputs: "h1:old")), currentHash: Self.hash,
                                        changeSeen: false) == nil)
        #expect(SummaryPlanner.decliner(stored: Self.ready(), currentHash: Self.hash, changeSeen: false) == nil)
        // A decline under other instructions has no decliner (any model may retry it); under these, it does.
        #expect(SummaryPlanner.decliner(stored: Self.declined(Self.by(prompt: Self.p1)), currentHash: Self.hash,
                                        changeSeen: false) == nil)
        #expect(SummaryPlanner.decliner(stored: Self.declined(), currentHash: Self.hash, changeSeen: false,
                                        promptID: Self.p1) == nil)
        #expect(SummaryPlanner.decliner(stored: Self.declined(Self.by(prompt: Self.p1)), currentHash: Self.hash,
                                        changeSeen: false, promptID: Self.p1)
                == ModelChooser.Identity(provider: "apple", model: "apple.core3"))
        // The default's key is the hash alone (as an older build recorded it); custom instructions are added to it.
        #expect(SummaryPlanner.declineKey(Self.hash, promptID: nil) == Self.hash)
        #expect(SummaryPlanner.declineKey(Self.hash, promptID: Self.p1) == Self.hash + "|" + Self.p1)
    }

    @Test func policyConstants() {
        #expect(SummaryPolicy.freshFor == 20 * 60)
        #expect(SummaryPolicy.handOverAfter == 20 * 60)
        #expect(SummaryPolicy.staggerStep == 120)
        #expect(SummaryPolicy.jobHold == 3600)
        #expect(SummaryPolicy.openingHold == 120)
        #expect(SummaryPolicy.waitMaxMinutes == 1440)
        #expect(ModelChooser.freshFor == SummaryPolicy.freshFor && ModelChooser.handOverAfter == SummaryPolicy.handOverAfter)
    }
}
