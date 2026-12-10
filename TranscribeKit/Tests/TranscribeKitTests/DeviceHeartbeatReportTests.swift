import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The model report and the shared choices in this device's `Device` record (`model-providers.md` §4 "The
    /// reporter", "Heartbeat", D2, D5, D8, D29, D30): when the report writes, how `away` is written on the Mac and the
    /// iPhone, what never causes a write, how the choices are adopted with their stamps, and the tick.
    @Suite("Device heartbeat: model report")
    @MainActor
    struct DeviceHeartbeatReportTests {
        static let account = String(repeating: "a1", count: 32)
        static let other = UUID(uuidString: "E0000000-0000-4000-8000-000000000005")!
        static let qwen = ModelKey.local(.ollama, "qwen3:14b")

        @MainActor struct Rig {
            let d: FakeDevice
            let beat: DeviceHeartbeat
            let reporter: ModelReporter
            let sleeper = ManualSleeper()
            var selfID: UUID { d.store.deviceRecordID! }
            var row: LibraryDevice? { try? d.store.deviceRow(selfID) }
            var report: DeviceReport? { ModelRowCodec.decodeReport(row?.modelsData) }
            var choices: SharedChoices? { ModelRowCodec.decodeChoices(row?.choicesData) }
            func advance(_ s: TimeInterval) { d.clock.advance(s) }
            func cleanup() { d.cleanup() }
        }

        /// A device (a Mac unless `channel` says otherwise) with its heartbeat and reporter; `sync` is what the
        /// heartbeat reads about sync (none: off).
        func rig(_ channel: String = CaptureChannel.mac, sync: HeartbeatSyncState? = nil) throws -> Rig {
            let d = try FakeDevice("A", cloud: FakeCloud(), channel: channel,
                                   platform: channel == CaptureChannel.mac ? .mac : .iPhone)
            let beat = DeviceHeartbeat(store: d.store, appVersion: "0.6.0")
            if let sync { beat.sync = { sync } }
            let r = Rig(d: d, beat: beat, reporter: ModelReporter(heartbeat: beat, clock: d.clock.appClock, name: "MacBook Pro"))
            beat.sleep = r.sleeper.sleep
            return r
        }

        static func own(_ key: ModelKey, _ status: RowStatus = .ready, ctx: Int? = 8192, model: String? = nil) -> ModelReporter.OwnRow {
            .init(key: key, status: status, provider: key == .apple ? "apple" : "localServer",
                  model: model ?? key.model ?? "apple.core3", contextSize: ctx)
        }

        /// Another device's row, counted while sync is on (its record came from the zone).
        @discardableResult
        func addOther(_ r: Rig, kind: String = CaptureChannel.iphone, activeAgo: TimeInterval = 60,
                      choices: SharedChoices? = nil) throws -> LibraryDevice {
            let row = LibraryDevice(id: Self.other, kind: kind, appVersion: "0.6.0", summarizerRaw: "ready",
                                    now: r.d.clock.date.addingTimeInterval(-activeAgo))
            r.d.context.insert(row)
            row.modelsData = ModelRowCodec.encode(DeviceReport(auto: true, rows: [.init(k: "apple", s: "r", f: 1)]))
            row.choicesData = choices.flatMap(ModelRowCodec.encode)
            let state = SyncRecordState(recordName: SyncRecordID(type: .device, entityID: Self.other).recordName, type: .device,
                                        entityID: Self.other, now: r.d.clock.date)
            state.systemFields = Data([1])
            r.d.context.insert(state)
            try r.d.context.save()
            return row
        }

        static let on = HeartbeatSyncState(syncOn: true, account: account, listReady: true)

        /// A value the test changes while a closure reads it.
        @MainActor final class Box<T> {
            var value: T
            init(_ value: T) { self.value = value }
        }

        /// A model that leaves this device's rows is forgotten: found again in the same run, it is first reported anew
        /// (and ready anew), so it lands at the bottom (D5) as after a relaunch, not above models found meanwhile.
        @Test func aModelThatLeftIsFirstReportedAnewWhenFoundAgain() throws {
            let r = try rig()
            defer { r.cleanup() }
            let start = Int64(r.d.clock.date.timeIntervalSince1970)
            #expect(r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true))
            #expect(r.report?.rows.last?.f == start)
            r.advance(120)
            #expect(r.reporter.update(rows: [Self.own(.apple)], auto: true))
            #expect(r.report?.rows.map(\.k) == ["apple"])
            r.advance(120)
            #expect(r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true))
            let back = Int64(r.d.clock.date.timeIntervalSince1970)
            #expect(r.report?.rows.last?.k == Self.qwen.raw)
            #expect(r.report?.rows.last?.f == back && r.report?.rows.last?.rs == back)
            #expect(r.report?.rows.first?.f == start, "Apple's row never left")
        }

        // MARK: When the report writes

        @Test func aReadyRowWritesAtOnceAndWritesAreSixtySecondsApart() throws {
            let r = try rig()
            defer { r.cleanup() }
            #expect(r.reporter.update(rows: [Self.own(.apple)], auto: true))
            #expect(r.report?.rows.map(\.k) == ["apple"] && r.report?.name == "MacBook Pro" && r.report?.auto == true)
            #expect(r.report?.rows.first?.rs == Int64(r.d.clock.date.timeIntervalSince1970))
            #expect(r.row?.summarizerRaw == "ready" && r.row?.summaryModel == "apple.core3")

            // A new key 10 s later waits for the 60 s gap, then goes at the next flush (the poll tick).
            r.advance(10)
            #expect(!r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen, .notRunning)], auto: true))
            #expect(r.report?.rows.count == 1)
            r.advance(49)
            #expect(!r.reporter.flush())
            r.advance(1)
            #expect(r.reporter.flush())
            #expect(r.report?.rows.map(\.k) == ["apple", Self.qwen.raw] && r.report?.rows.last?.s == "n")
            #expect(!r.reporter.flush())

            // A row turning ready, once the gap has passed: at once, with its ready-since time.
            r.advance(60)
            #expect(r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true))
            #expect(r.report?.rows.last?.s == "r" && r.report?.rows.last?.rs == Int64(r.d.clock.date.timeIntervalSince1970))
            // A change of `auto`: at once (after the gap).
            r.advance(60)
            #expect(r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: false))
            #expect(r.report?.auto == false && r.row?.summarizerRaw == "off")
        }

        @Test func leavingReadyWritesAfterTwoMinutes() throws {
            let r = try rig()
            defer { r.cleanup() }
            r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true)
            let readySince = r.report?.rows.last?.rs
            r.advance(300)
            #expect(!r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen, .notRunning)], auto: true))
            #expect(r.report?.rows.last?.s == "r")
            r.advance(119)
            #expect(!r.reporter.flush())
            // Back to ready within the 2 minutes: nothing was ever written, and it keeps its ready-since time.
            #expect(!r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true))
            r.advance(10)
            #expect(!r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen, .notRunning)], auto: true))
            r.advance(119)
            #expect(!r.reporter.flush())
            r.advance(1)
            #expect(r.reporter.flush())
            #expect(r.report?.rows.last?.s == "n" && r.report?.rows.last?.rs == nil)
            #expect(readySince != nil)
        }

        @Test func firstReportedAndReadySinceSurviveARelaunch() throws {
            let r = try rig()
            defer { r.cleanup() }
            r.reporter.update(rows: [Self.own(.apple)], auto: true)
            let first = try #require(r.report?.rows.first)
            r.advance(3600)
            let beat = DeviceHeartbeat(store: r.d.store, appVersion: "0.6.0")
            let again = ModelReporter(heartbeat: beat, clock: r.d.clock.appClock, name: "MacBook Pro")
            beat.noteLaunch()
            again.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true)
            #expect(r.report?.rows.first?.f == first.f && r.report?.rows.first?.rs == first.rs)
            #expect(r.report?.rows.last?.f == Int64(r.d.clock.date.timeIntervalSince1970))
        }

        @Test func rowsOverTheLimitsAreNotReported() throws {
            let r = try rig()
            defer { r.cleanup() }
            let long = Self.own(.local(.lmstudio, String(repeating: "m", count: 121)))
            let many = (0..<40).map { Self.own(.local(.llamacpp, "m\($0)")) }
            r.reporter.update(rows: [Self.own(.apple), long] + many, auto: true)
            #expect(r.report?.rows.count == 32 && r.report?.rows.first?.k == "apple")
            #expect(r.report?.rows.contains { $0.k == long.key.raw } == false)
        }

        // MARK: What never writes

        @Test func aChangeOfOnlyContextModelOrAdoptedChoicesDoesNotWrite() throws {
            let r = try rig(sync: Self.on)
            defer { r.cleanup() }
            r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true)
            r.beat.noteListReady()
            let written = r.row?.activeAt
            r.advance(120)
            #expect(!r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen, ctx: 32_768, model: "qwen3:14b-q8")],
                                       auto: true))
            #expect(r.report?.rows.last?.ctx == 8192 && r.row?.activeAt == written)
            // Another device's newer list arrives: copied in only with the next write.
            let newer = SharedChoices(list: .init(rev: 9, by: Self.other, rows: [RowRef(device: Self.other, key: .apple).string]),
                                      prompt: .init(rev: 4, by: Self.other, text: "Short."))
            try addOther(r, choices: newer)
            #expect(!r.beat.tick() && !r.beat.noteForeground())
            #expect(r.choices?.list?.rev != 9 && r.row?.activeAt == written)
            // The next write (here the age rule) carries both, the adopted parts with their own stamps.
            r.advance(16 * 60)
            #expect(r.beat.tick())
            #expect(r.report?.rows.last?.ctx == 32_768 && r.report?.rows.last?.m == "qwen3:14b-q8")
            #expect(r.choices?.list == newer.list && r.choices?.prompt == newer.prompt)
            #expect(r.row?.choicesAccount == Self.account)
        }

        // MARK: Away (D8)

        /// The legacy `summarizer` and `summaryModel` follow the statuses the reporter publishes, so a row that leaves
        /// ready for less than 120 s changes neither and writes nothing; after 120 s they change with the report, in
        /// one write.
        @Test func theLegacyValuesFollowThePacedReport() throws {
            let r = try rig()
            defer { r.cleanup() }
            let order: [ModelKey] = [Self.qwen, .apple]
            #expect(r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true, order: order))
            #expect(r.row?.summarizerRaw == "ready" && r.row?.summaryModel == "qwen3:14b")
            let written = r.row?.activeAt
            // The top row (qwen) flaps: its model would be Apple's, but nothing is written while it is reported ready.
            r.advance(300)
            #expect(!r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen, .notRunning)], auto: true, order: order))
            #expect(r.row?.summaryModel == "qwen3:14b" && r.row?.activeAt == written)
            r.advance(60)
            #expect(!r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true, order: order))
            #expect(r.row?.activeAt == written)
            // Both leave ready (Apple's model getting ready, the server gone): the legacy state would be `preparing`
            // with no model, but both stay as they were while the rows are reported ready.
            r.advance(60)
            #expect(!r.reporter.update(rows: [Self.own(.apple, .preparing), Self.own(Self.qwen, .notRunning)], auto: true,
                                       order: order))
            #expect(r.row?.summarizerRaw == "ready" && r.row?.activeAt == written)
            // Not ready for 120 s: the report and both legacy values change together, in one write.
            r.advance(119)
            #expect(!r.reporter.flush())
            r.advance(1)
            #expect(r.reporter.flush())
            #expect(r.row?.summarizerRaw == "preparing" && r.row?.summaryModel == nil && r.report?.rows.first?.s == "p")
            #expect(r.reporter.publishedLegacy == .init(state: .preparing, model: nil))
            // A reorder alone changes `summaryModel`: held by the 60 s gap like the report's own changes.
            r.advance(60)
            #expect(r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true, order: order))
            #expect(r.row?.summaryModel == "qwen3:14b")
            r.advance(10)
            #expect(!r.reporter.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true, order: [.apple, Self.qwen]))
            #expect(r.row?.summaryModel == "qwen3:14b")
            r.advance(50)
            #expect(r.reporter.flush())
            #expect(r.row?.summaryModel == "apple.core3" && r.row?.summarizerRaw == "ready")
        }

        /// D8: a Mac that no other device waits on (alone, sync off, no ready row or automatic summaries off) writes
        /// nothing at sleep, wake or quit, and its quit does not wait.
        @Test func aMacNoOtherDeviceWaitsOnWritesNoAway() async throws {
            let off = try rig()
            defer { off.cleanup() }
            off.reporter.update(rows: [Self.own(.apple)], auto: true)
            let written = off.row?.activeAt
            off.advance(5)
            #expect(off.beat.noteSleep() == nil && !off.beat.noteWake() && off.beat.noteQuit() == nil)
            #expect(off.report?.away == false && off.row?.activeAt == written)

            let alone = try rig(sync: Self.on)
            defer { alone.cleanup() }
            alone.reporter.update(rows: [Self.own(.apple)], auto: true)
            #expect(alone.beat.noteSleep() == nil && alone.beat.noteQuit() == nil)
            #expect(alone.report?.away == false)

            let auto = try rig(sync: Self.on)
            defer { auto.cleanup() }
            try addOther(auto)
            auto.reporter.update(rows: [Self.own(.apple)], auto: false)
            #expect(auto.beat.noteSleep() == nil && auto.beat.noteQuit() == nil)
            #expect(auto.report?.away == false)
        }

        @Test func awayOnTheMacBypassesTheGapAndIsSentAtOnce() async throws {
            let r = try rig(sync: Self.on)
            defer { r.cleanup() }
            try addOther(r)
            let sends = Box(0)
            r.beat.sendNow = { sends.value += 1 }
            r.reporter.update(rows: [Self.own(.apple)], auto: true)
            r.advance(5)
            let task = try #require(r.beat.noteSleep())
            await task.value
            #expect(r.report?.away == true && sends.value == 1)
            #expect(r.beat.noteSleep() == nil)   // already away: nothing written
            r.advance(5)
            #expect(r.beat.noteWake())
            #expect(r.report?.away == false)
            // Quit, then the next launch clears it at once.
            await r.beat.noteQuit()?.value
            #expect(r.report?.away == true && sends.value == 2)
            let next = DeviceHeartbeat(store: r.d.store, appVersion: "0.6.0")
            next.sync = { Self.on }
            let reporter = ModelReporter(heartbeat: next, clock: r.d.clock.appClock, name: "MacBook Pro")
            next.noteLaunch()
            #expect(r.report?.away == true)   // no report yet this launch: the stored one is left
            #expect(reporter.update(rows: [Self.own(.apple)], auto: true))
            #expect(r.report?.away == false)
        }

        @Test func theIPhonesForegroundWriteWaitsTwoMinutesAndIsSkippedAfterAQuickLook() async throws {
            let r = try rig(CaptureChannel.iphone, sync: Self.on)
            defer { r.cleanup() }
            let sends = Box(0)
            r.beat.sendNow = { sends.value += 1 }
            try addOther(r, kind: CaptureChannel.mac)
            r.reporter.update(rows: [Self.own(.apple)], auto: true)

            // To the background: away, sent at once.
            await r.beat.noteBackground()?.value
            #expect(r.report?.away == true && sends.value == 1)
            let awayWrite = r.row?.activeAt

            // A quick look: in front for a minute, then back to the background. Nothing is written either way.
            r.advance(60)
            #expect(!r.beat.noteForeground())
            r.advance(60)
            #expect(r.beat.noteBackground() == nil)
            #expect(r.row?.activeAt == awayWrite && sends.value == 1)

            // In front for 2 minutes: `away: false` once they have passed, and not before (here at the poll tick).
            #expect(!r.beat.noteForeground())
            r.advance(119)
            #expect(!r.beat.tick())
            r.advance(1)
            #expect(r.beat.tick())
            #expect(r.report?.away == false && sends.value == 1)

            // The scheduled clear does the same when no tick comes.
            r.advance(60)
            await r.beat.noteBackground()?.value
            #expect(r.report?.away == true)
            #expect(!r.beat.noteForeground())
            r.advance(120)
            r.sleeper.fire()
            for _ in 0..<50 where r.report?.away == true { await Task.yield() }
            #expect(r.report?.away == false)
        }

        @Test func theIPhoneWritesAwayOnlyWhenAnotherDeviceMayWaitOnIt() async throws {
            // Sync off: nothing.
            let off = try rig(CaptureChannel.iphone)
            defer { off.cleanup() }
            off.reporter.update(rows: [Self.own(.apple)], auto: true)
            #expect(off.beat.noteBackground() == nil && off.report?.away == false)
            // No other counted device: nothing.
            let alone = try rig(CaptureChannel.iphone, sync: Self.on)
            defer { alone.cleanup() }
            alone.reporter.update(rows: [Self.own(.apple)], auto: true)
            #expect(alone.beat.noteBackground() == nil)
            // Automatic summaries off, or no ready row: nothing.
            let auto = try rig(CaptureChannel.iphone, sync: Self.on)
            defer { auto.cleanup() }
            try addOther(auto, kind: CaptureChannel.mac)
            auto.reporter.update(rows: [Self.own(.apple)], auto: false)
            #expect(auto.beat.noteBackground() == nil)
            auto.d.clock.advance(60)
            auto.reporter.update(rows: [Self.own(.apple, .aiOff)], auto: true)
            #expect(auto.beat.noteBackground() == nil)
        }

        // MARK: The tick (D8)

        @Test func theTickIsFifteenMinutesOnlyWhileAnotherDeviceMayWait() throws {
            let r = try rig(sync: Self.on)
            defer { r.cleanup() }
            #expect(r.beat.tickInterval() == 3600)                 // no report yet
            r.reporter.update(rows: [Self.own(.apple)], auto: true)
            #expect(r.beat.tickInterval() == 3600)                 // no other device
            let other = try addOther(r)
            #expect(r.beat.tickInterval() == 15 * 60)
            other.activeAt = r.d.clock.date.addingTimeInterval(-31 * 86_400)
            #expect(r.beat.tickInterval() == 3600)                 // seen more than 30 days ago
            other.activeAt = r.d.clock.date
            r.advance(60)
            r.reporter.update(rows: [Self.own(.apple)], auto: false)
            #expect(r.beat.tickInterval() == 3600)                 // automatic summaries off
            r.beat.sync = { HeartbeatSyncState(syncOn: false, account: Self.account, listReady: false) }
            r.advance(60)
            r.reporter.update(rows: [Self.own(.apple)], auto: true)
            #expect(r.beat.tickInterval() == 3600)                 // sync off

            // The fast tick writes at 15 minutes.
            r.beat.sync = { Self.on }
            let at = r.row?.activeAt
            r.advance(15 * 60)
            #expect(!r.beat.tick())
            r.advance(1)
            #expect(r.beat.tick() && r.row?.activeAt != at)
        }

        // MARK: The choices (D2, D5, D29)

        @Test func theFirstWriteSeedsTheListWithSyncOff() throws {
            let r = try rig()
            defer { r.cleanup() }
            r.reporter.update(rows: [Self.own(Self.qwen), Self.own(.apple)], auto: true)
            let list = try #require(r.choices?.list)
            #expect(list.rev == 1 && list.by == r.selfID)
            #expect(list.rows == [RowRef(device: r.selfID, key: .apple).string, RowRef(device: r.selfID, key: Self.qwen).string])
            #expect(r.row?.choicesAccount == nil)
            // Later writes leave it as it is.
            r.advance(3700)
            #expect(r.beat.tick())
            #expect(r.choices?.list == list && r.row?.choicesAccount == nil)
        }

        @Test func adoptionAtTheFirstFetchKeepsTheStamps() throws {
            let state = Box(HeartbeatSyncState(syncOn: true, account: Self.account, listReady: false))
            let r = try rig()
            defer { r.cleanup() }
            r.beat.sync = { state.value }
            let theirs = SharedChoices(list: .init(rev: 7, by: Self.other, rows: [RowRef(device: Self.other, key: .apple).string],
                                                   waitMin: 10),
                                       marks: [RowRef(device: Self.other, key: Self.qwen).string: .init(rev: 6, by: Self.other, gone: true)],
                                       prompt: .init(rev: 3, by: Self.other, text: "Be brief."))
            try addOther(r, choices: theirs)
            // Before the account's list is known nothing is copied, seeded or claimed for the account.
            r.reporter.update(rows: [Self.own(.apple)], auto: true)
            #expect(r.row?.choicesData == nil && r.row?.choicesAccount == nil)
            #expect(!r.beat.noteListReady())
            state.value.listReady = true
            #expect(r.beat.noteListReady())
            #expect(r.choices == theirs && r.row?.choicesAccount == Self.account)
            #expect(!r.beat.noteListReady())   // once
            // A newer winner of another device later: copied in only with a write that happens anyway (D2), never by
            // a round's end.
            let newer = SharedChoices(list: .init(rev: 8, by: Self.other, rows: [RowRef(device: Self.other, key: .apple).string]),
                                      marks: theirs.marks, prompt: theirs.prompt)
            try #require(try r.d.store.deviceRow(Self.other)).choicesData = ModelRowCodec.encode(newer)
            try r.d.context.save()
            #expect(!r.beat.noteListReady())
            #expect(r.choices == theirs)
        }

        /// A winning prompt over this build's limits (a later build's longer instructions) does not stop the winners
        /// being copied: the list is adopted, and the prompt is left out of this device's copy.
        @Test func aWinningPromptOverTheLimitsDoesNotStopAdoption() throws {
            let state = Box(HeartbeatSyncState(syncOn: true, account: Self.account, listReady: false))
            let r = try rig()
            defer { r.cleanup() }
            r.beat.sync = { state.value }
            let long = String(repeating: "Keep it short. ", count: 80)
            let theirs = SharedChoices(list: .init(rev: 7, by: Self.other, rows: [RowRef(device: Self.other, key: .apple).string],
                                                   waitMin: 10),
                                       prompt: .init(rev: 3, by: Self.other, text: long))
            #expect(ModelRowCodec.encode(theirs) == nil, "over this build's limits")
            let other = try addOther(r)
            other.choicesData = try JSONEncoder().encode(theirs)
            try r.d.context.save()
            r.reporter.update(rows: [Self.own(.apple)], auto: true)
            state.value.listReady = true
            #expect(r.beat.noteListReady())
            #expect(r.choices?.list == theirs.list && r.choices?.prompt == nil && r.row?.choicesAccount == Self.account)
        }

        @Test func withNoListInTheAccountThisDevicesCopyIsPublishedAtItsOwnStamps() throws {
            let r = try rig(sync: Self.on)
            defer { r.cleanup() }
            // Edited with sync off earlier: no account.
            r.reporter.update(rows: [Self.own(.apple)], auto: true)
            let mine = SharedChoices(list: .init(rev: 4, by: r.selfID, rows: [RowRef(device: r.selfID, key: .apple).string]),
                                     prompt: .init(rev: 5, by: r.selfID, text: "Mine."))
            r.beat.setChoices(try #require(ModelRowCodec.encode(mine)), account: nil)
            #expect(r.row?.choicesAccount == nil)
            #expect(r.beat.noteListReady())
            #expect(r.choices == mine && r.row?.choicesAccount == Self.account)
        }

        @Test func anotherAccountsCopyNeverReachesThisAccount() throws {
            let r = try rig(sync: Self.on)
            defer { r.cleanup() }
            r.reporter.update(rows: [Self.own(.apple)], auto: true)
            let old = SharedChoices(list: .init(rev: 4, by: r.selfID, rows: []), prompt: .init(rev: 5, by: r.selfID, text: "Old account."))
            r.beat.setChoices(try #require(ModelRowCodec.encode(old)), account: String(repeating: "b2", count: 32))
            // The account has none: a new copy (the seeded list), never the old account's prompt.
            #expect(r.beat.noteListReady())
            #expect(r.choices?.prompt == nil && r.choices?.list?.rev == 1 && r.row?.choicesAccount == Self.account)
        }

        // MARK: The cloned Mac

        /// Two Macs cloned with Migration Assistant share one record: a fetch replaces each one's report with the
        /// other's, which alone never makes a heartbeat write again.
        @Test func clonedMacsWithReportsStillWaitForTheAgeRules() async throws {
            let cloud = FakeCloud()
            let old = try FakeDevice("Clone", cloud: cloud, channel: CaptureChannel.mac, platform: .mac)
            let new = try FakeDevice("Clone", cloud: cloud, channel: CaptureChannel.mac, clock: old.clock, platform: .mac)
            defer { old.cleanup(); new.cleanup() }
            await old.sync.enable()
            await new.sync.enable()
            let onOld = DeviceHeartbeat(store: old.store, appVersion: "0.6.0")
            let onNew = DeviceHeartbeat(store: new.store, appVersion: "0.6.0")
            onOld.sync = { [weak old] in old?.sync.heartbeatState ?? .off }
            onNew.sync = { [weak new] in new?.sync.heartbeatState ?? .off }
            let rOld = ModelReporter(heartbeat: onOld, clock: old.clock.appClock)
            let rNew = ModelReporter(heartbeat: onNew, clock: old.clock.appClock)
            rOld.update(rows: [Self.own(.apple)], auto: true)
            await settle([old, new])
            rNew.update(rows: [Self.own(.apple), Self.own(Self.qwen)], auto: true)
            await settle([old, new])

            var writes = (old: 0, new: 0)
            for _ in 0..<120 {   // two hours of 60 s ticks on both Macs
                old.clock.advance(60)
                if onOld.tick() { writes.old += 1 }
                if onNew.tick() { writes.new += 1 }
                rOld.flush(); rNew.flush()
                await settle([old, new])
            }
            #expect(writes.old <= 2 && writes.new <= 2, "\(writes)")
            #expect(writes.old + writes.new >= 1)
        }
    }
}
