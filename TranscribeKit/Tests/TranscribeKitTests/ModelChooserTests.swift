import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The choice of the row that makes a summary (`model-providers.md`, blueprint §3): every row of the §3 test table, as
/// plain values. Times are in minutes from `t0`; `dueAt` and `firstSeenHere` are 0 unless a case says otherwise. "M" is
/// this Mac and "P" the iPhone (case 30 is seen from both).
@Suite("Model chooser")
struct ModelChooserTests {
    static let m = UUID(uuidString: "A0000000-0000-4000-8000-00000000000A")!
    static let p = UUID(uuidString: "B0000000-0000-4000-8000-00000000000B")!
    static let recording = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
    static let otherRecording = UUID(uuidString: "D0000000-0000-4000-8000-00000000000D")!
    static let t0 = Date(timeIntervalSince1970: 1_765_000_000)
    static func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    static let day = 24.0 * 60

    static let qwen = ModelKey.local(.ollama, "qwen3:14b")
    static let mQwen = RowRef(device: m, key: qwen)
    static let mApple = RowRef(device: m, key: .apple)
    static let pApple = RowRef(device: p, key: .apple)
    static let mFuture = RowRef(device: m, key: ModelKey("cloud|future|model-x"))
    static let appleCore = ModelChooser.Identity(provider: "apple", model: "apple.core3")
    static let opus = ClaudeModels.key("claude-opus-5-5")

    static func identity(_ key: ModelKey) -> ModelChooser.Identity? {
        switch key {
        case .apple: appleCore
        case .local(_, let model): ModelChooser.Identity(provider: "localServer", model: model)
        default: nil
        }
    }

    /// A row of the list: its status as its device reports it, and since when it is ready (minutes).
    struct Row: Sendable {
        var ref: RowRef
        var status: RowStatus?
        var readySince: Double?
        init(_ ref: RowRef, _ status: RowStatus? = .ready, readySince: Double? = nil) {
            self.ref = ref; self.status = status; self.readySince = readySince
        }
    }

    /// Another device's state (its `activeAt` in minutes, `nil`: now).
    struct Other: Sendable {
        var activeAt: Double?
        var auto = true
        var away = false
        /// A job report: the recording and its start, in minutes.
        var job: (UUID, Double)?
    }

    enum Expect: Sendable, Equatable {
        case run(RowRef, [RowRef])
        case elsewhere(RowRef, Double)
        case working(UUID, Double)
        case wait(RowRef, Double)
        case backoff(Double)
        case noModel
    }

    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var rows: [Row]
        var now: Double = 0
        var selfID = ModelChooserTests.m
        /// The state of whichever of M and P is not this device.
        var other = Other()
        var wait = 0
        var selfAuto = true
        var automatic = true
        var backoff: [RowRef: Double] = [:]
        var declinedBy: Set<RowRef> = []
        var decliner: ModelChooser.Identity?
        var opening: [RowRef: Double] = [:]
        var openable: Set<RowRef> = []
        var dueAt = 0.0
        var firstSeen = 0.0
        var createdAt = 0.0
        var expect: Expect
        var wantsServer: RowRef?

        var testDescription: String { name }
    }

    // MARK: The table

    static let cases: [Case] = {
        let qwenDown = Row(mQwen, .notRunning)
        let pReady = Row(pApple, .ready, readySince: -600)
        var c: [Case] = []
        c.append(Case(name: "1 a ready row runs", rows: [Row(mQwen)], expect: .run(mQwen, [mQwen])))
        c.append(Case(name: "2 a row that is not ready is passed over at once", rows: [qwenDown, Row(mApple)],
                      expect: .run(mApple, [mApple])))
        c.append(Case(name: "3 the wait holds for the higher row", rows: [qwenDown, Row(mApple)], now: 5, wait: 10,
                      expect: .wait(mQwen, 10)))
        c.append(Case(name: "4 after the wait the next ready row runs", rows: [qwenDown, Row(mApple)], now: 11,
                      wait: 10, expect: .run(mApple, [mApple])))
        c.append(Case(name: "5 an available row elsewhere is waited for until it goes stale",
                      rows: [pReady, Row(mApple)], now: 5, other: Other(activeAt: -2), expect: .elsewhere(pApple, 18)))
        c.append(Case(name: "6 a stale device is passed over", rows: [pReady, Row(mApple)], now: 19,
                      other: Other(activeAt: -2), expect: .run(mApple, [mApple])))
        c.append(Case(name: "7 a ticking device gets 20 min plus the stagger", rows: [pReady, Row(mApple)], now: 21,
                      other: Other(activeAt: 20), expect: .elsewhere(pApple, 22)))
        c.append(Case(name: "7b a device that did not deliver is passed over", rows: [pReady, Row(mApple)], now: 23,
                      other: Other(activeAt: 22), expect: .run(mApple, [mApple])))
        c.append(Case(name: "8 an away device is passed over at once", rows: [pReady, Row(mApple)],
                      other: Other(away: true), expect: .run(mApple, [mApple])))
        c.append(Case(name: "9 a device with automatic summaries off is passed over", rows: [pReady, Row(mApple)],
                      other: Other(auto: false), expect: .run(mApple, [mApple])))
        c.append(Case(name: "10 a handheld does not take a recording older than 30 days", rows: [pReady, Row(mApple)],
                      createdAt: -31 * day, expect: .run(mApple, [mApple])))
        c.append(Case(name: "11 a ready-since ahead of this clock is clamped", rows: [Row(pApple, .ready, readySince: 5),
                      Row(mApple)], other: Other(activeAt: 0), expect: .elsewhere(pApple, 20)))
        c.append(Case(name: "12 every row backed off", rows: [Row(mQwen), Row(mApple)],
                      backoff: [mQwen: 30, mApple: 40], expect: .backoff(30)))
        c.append(Case(name: "13 a backed-off row, then an available row elsewhere",
                      rows: [Row(mQwen), pReady, Row(mApple)], other: Other(activeAt: 0), backoff: [mQwen: 30],
                      expect: .elsewhere(pApple, 20)))
        c.append(Case(name: "14 the plan holds the later own rows", rows: [Row(mQwen), Row(mApple), pReady],
                      expect: .run(mQwen, [mQwen, mApple])))
        c.append(Case(name: "15 the plan stops before a row elsewhere", rows: [Row(mQwen), pReady, Row(mApple)],
                      expect: .run(mQwen, [mQwen])))
        c.append(Case(name: "16 by hand: this device's first ready row, no wait",
                      rows: [pReady, Row(mApple, .notRunning), Row(mQwen)], wait: 60, automatic: false,
                      expect: .run(mQwen, [mQwen])))
        c.append(Case(name: "17 the decliner's model is skipped", rows: [Row(mApple), Row(mQwen)],
                      decliner: appleCore, expect: .run(mQwen, [mQwen])))
        c.append(Case(name: "17b the decliner's model is skipped on another device too", rows: [pReady, Row(mQwen)],
                      decliner: appleCore, expect: .run(mQwen, [mQwen])))
        c.append(Case(name: "18 a row that declined here is skipped", rows: [Row(mQwen), Row(mApple)],
                      declinedBy: [mQwen], expect: .run(mApple, [mApple])))
        c.append(Case(name: "19 a row whose app is opening is waited for", rows: [qwenDown, Row(mApple)], now: 1,
                      opening: [mQwen: 2], expect: .wait(mQwen, 2)))
        c.append(Case(name: "20 an unknown key keeps its place and is never chosen", rows: [Row(mFuture), Row(mApple)],
                      expect: .run(mApple, [mApple])))
        c.append(Case(name: "21 automatic summaries off here", rows: [Row(mQwen), Row(mApple)], selfAuto: false,
                      expect: .noModel))
        c.append(Case(name: "22 a due time ahead of this clock cannot stretch the wait", rows: [qwenDown, Row(mApple)],
                      wait: 10, dueAt: 120, firstSeen: 0, expect: .wait(mQwen, 10)))
        c.append(Case(name: "23 an old backlog never waits", rows: [qwenDown, Row(mApple)], wait: 10, dueAt: -day,
                      firstSeen: 0, expect: .run(mApple, [mApple])))
        c.append(Case(name: "24 a device not seen for 30 days is skipped, with no wait for it",
                      rows: [pReady, Row(mApple)], other: Other(activeAt: -31 * day), wait: 10,
                      expect: .run(mApple, [mApple])))
        c.append(Case(name: "25 an empty list", rows: [], expect: .noModel))
        c.append(Case(name: "26 another device is working on it", rows: [Row(mApple)],
                      other: Other(activeAt: -2, job: (recording, -5)), expect: .working(p, 18)))
        c.append(Case(name: "27 a job report older than an hour holds nothing", rows: [Row(mApple)],
                      other: Other(activeAt: -2, job: (recording, -61)), expect: .run(mApple, [mApple])))
        c.append(Case(name: "28 a long recording's 20 min start when this device had it", rows: [pReady, Row(mApple)],
                      now: 50, other: Other(activeAt: 49), dueAt: 0, firstSeen: 35, expect: .elsewhere(pApple, 57)))
        c.append(Case(name: "29 a row whose app could be opened is passed over and wanted", rows: [qwenDown, Row(mApple)],
                      openable: [mQwen], expect: .run(mApple, [mApple]), wantsServer: mQwen))
        // 30: the mutual wait. M's list is [M.qwen, P.apple, M.apple] and M.qwen is backed off on M.
        let mutual = [Row(mQwen, .ready, readySince: -600), pReady, Row(mApple, .ready, readySince: -600)]
        c.append(Case(name: "30a seen from P: stagger 2, M.qwen until 22", rows: mutual, now: 21, selfID: p,
                      other: Other(activeAt: 20), expect: .elsewhere(mQwen, 22)))
        c.append(Case(name: "30b seen from P: runs at 22", rows: mutual, now: 22, selfID: p, other: Other(activeAt: 21),
                      expect: .run(pApple, [pApple])))
        c.append(Case(name: "30c seen from M: stagger 4, P.apple until 24", rows: mutual, now: 23,
                      other: Other(activeAt: 22), backoff: [mQwen: 100], expect: .elsewhere(pApple, 24)))
        c.append(Case(name: "30d seen from M: runs at 24 at the earliest", rows: mutual, now: 24,
                      other: Other(activeAt: 23), backoff: [mQwen: 100], expect: .run(mApple, [mApple])))
        // A Claude model is one row for all devices (Liam, 2026-12-18): it runs at Anthropic, so a device that can run
        // it never hands it to another device's row of the same model.
        let pOpus = Row(RowRef(device: p, key: opus), .ready, readySince: -600)
        let mOpus = RowRef(device: m, key: opus)
        c.append(Case(name: "31 another device's Claude row is not waited for when this device can run it",
                      rows: [pOpus, Row(mOpus), Row(mApple)], other: Other(activeAt: 0),
                      expect: .run(mOpus, [mOpus, mApple])))
        c.append(Case(name: "31b it is waited for when this device's row of it can't run",
                      rows: [pOpus, Row(mOpus, .unavailable), Row(mApple)], other: Other(activeAt: 0),
                      expect: .elsewhere(pOpus.ref, 20)))
        c.append(Case(name: "31c the plan does not stop at another device's row of the same Claude model",
                      rows: [Row(mQwen), pOpus, Row(mOpus)], other: Other(activeAt: 0),
                      expect: .run(mQwen, [mQwen, mOpus])))
        c.append(Case(name: "31d with automatic summaries off here the other device's row is not skipped",
                      rows: [pOpus, Row(mOpus)], other: Other(activeAt: 0), selfAuto: false,
                      expect: .elsewhere(pOpus.ref, 20)))
        // Beyond the table: a job report on another recording holds nothing.
        c.append(Case(name: "a job on another recording holds nothing", rows: [Row(mApple)],
                      other: Other(activeAt: -2, job: (otherRecording, -5)), expect: .run(mApple, [mApple])))
        return c
    }()

    // MARK: Building the input

    static func input(_ c: Case) -> ModelChooser.Input {
        let now = at(c.now)
        let otherID = c.selfID == m ? p : m
        func job() -> DeviceReport.Job? {
            c.other.job.map { DeviceReport.Job(r: $0.0, s: Int64(at($0.1).timeIntervalSince1970)) }
        }
        func reportRows(_ device: UUID) -> [DeviceReport.Row] {
            c.rows.filter { $0.ref.device == device }.compactMap { row in
                guard let status = row.status else { return nil }
                let id = identity(row.ref.key)
                return DeviceReport.Row(k: row.ref.key.raw, s: status.rawValue, f: Int64(t0.timeIntervalSince1970),
                                        rs: row.readySince.map { Int64(at($0).timeIntervalSince1970) },
                                        p: id?.provider, m: id?.model)
            }
        }
        let selfDevice = DeviceSnapshot(id: c.selfID, platform: c.selfID == m ? .mac : .iPhone, createdAt: t0,
                                        activeAt: now, report: DeviceReport(auto: c.selfAuto, rows: reportRows(c.selfID)))
        let otherDevice = DeviceSnapshot(
            id: otherID, platform: otherID == m ? .mac : .iPhone, createdAt: t0,
            activeAt: c.other.activeAt.map(at) ?? now,
            report: DeviceReport(auto: c.other.auto, away: c.other.away, job: job(), rows: reportRows(otherID)))
        let choices = SharedChoices(list: .init(rev: 1, by: m, rows: c.rows.map(\.ref.string), waitMin: c.wait))
        var devices = [selfDevice, otherDevice]
        devices[0].choices = choices
        let list = ModelList.effective(selfID: c.selfID, devices: devices, syncOn: true, now: now)
        let own = c.rows.filter { $0.ref.device == c.selfID }
        return ModelChooser.Input(
            list: list, selfID: c.selfID, selfAuto: c.selfAuto,
            ownReady: Set(own.filter { $0.status == .ready }.map(\.ref)),
            ownIdentity: Dictionary(uniqueKeysWithValues: own.compactMap { r in identity(r.ref.key).map { (r.ref, $0) } }),
            openable: c.openable, rowBackoff: c.backoff.mapValues(at), declinedBy: c.declinedBy, decliner: c.decliner,
            opening: c.opening.mapValues(at), recordingID: recording, dueAt: at(c.dueAt), firstSeenHere: at(c.firstSeen),
            createdAt: at(c.createdAt), automatic: c.automatic, now: now)
    }

    static func expected(_ e: Expect) -> ModelChooser.Choice {
        switch e {
        case .run(let r, let plan): .run(r, plan: plan)
        case .elsewhere(let r, let until): .elsewhere(r, until: at(until))
        case .working(let d, let until): .working(device: d, until: at(until))
        case .wait(let r, let until): .waitForHigher(r, until: at(until))
        case .backoff(let until): .backoff(until: at(until))
        case .noModel: .noModel
        }
    }

    // MARK: Tests

    @Test(arguments: cases)
    func theTable(_ c: Case) {
        let input = Self.input(c)
        // The list holds every row of the case, in its order.
        #expect(input.list.rows.map(\.ref) == c.rows.map(\.ref))
        let result = ModelChooser.choose(input)
        #expect(result == ModelChooser.Result(choice: Self.expected(c.expect), wantsServer: c.wantsServer))
    }

    /// Case 11's deadline: the ready-since ahead of this clock counts as now, so the deadline is now + 20 + the 2 min
    /// stagger (M.apple is at index 1). The `until` above is capped by the device's freshness, so it can't show it.
    @Test func aReadySinceAheadOfThisClockCountsAsNow() {
        let now = Self.at(0)
        let deadline = ModelChooser.handOverDeadline(dueAt: now, firstSeenHere: now, readySince: Self.at(5),
                                                     stagger: ModelChooser.staggerStep, now: now)
        #expect(deadline == Self.at(22))
        // A due time ahead of this clock is clamped too.
        #expect(ModelChooser.handOverDeadline(dueAt: Self.at(120), firstSeenHere: now, readySince: now, stagger: 0,
                                              now: now) == Self.at(20))
    }

    /// The stagger counts at most 10 places.
    @Test func theStaggerStopsAtTenPlaces() {
        var rows = (0..<12).map { Row(RowRef(device: Self.m, key: .local(.ollama, "m\($0)")), .notRunning) }
        rows.insert(Self.Row(Self.pApple, .ready, readySince: -600), at: 0)
        rows.append(Row(Self.mApple))
        let c = Case(name: "stagger", rows: rows, expect: .noModel)
        let result = ModelChooser.choose(Self.input(c))
        // M.apple is at index 13: the stagger is 10 × 2 min, and P (fresh at 0) is waited for until 20.
        #expect(result.choice == .elsewhere(Self.pApple, until: Self.at(20)))
        let later = Case(name: "stagger later", rows: rows, now: 39, other: Other(activeAt: 38), expect: .noModel)
        #expect(ModelChooser.choose(Self.input(later)).choice == .elsewhere(Self.pApple, until: Self.at(40)))
        let past = Case(name: "stagger past", rows: rows, now: 40, other: Other(activeAt: 39), expect: .noModel)
        #expect(ModelChooser.choose(Self.input(past)).choice == .run(Self.mApple, plan: [Self.mApple]))
    }

    /// The chooser takes plain values and runs anywhere: here on a detached task, off the main actor.
    @Test func itRunsOffTheMainActor() async {
        let input = Self.input(Self.cases[0])
        let result = await Task.detached { ModelChooser.choose(input) }.value
        #expect(result.choice == .run(Self.mQwen, plan: [Self.mQwen]))
    }
}
