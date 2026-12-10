import Foundation
import os
import SwiftData
import TranscribeCore

/// What the heartbeat reads about sync at each write (`model-providers.md` D3a, D8, D29). nil (`DeviceHeartbeat.sync`
/// unset) reads as sync off.
public struct HeartbeatSyncState: Sendable, Equatable {
    /// Sync is on, not paused and not crashed (signed out reads as paused): the other devices count (D7).
    public var syncOn: Bool
    /// The account the store syncs with (`SyncAccountState.accountHash`), nil before the first join.
    public var account: String?
    /// This run's first fetch has ended and `devices.v10` is done or was attempted, so the account's list is known.
    public var listReady: Bool

    public init(syncOn: Bool, account: String?, listReady: Bool) {
        self.syncOn = syncOn; self.account = account; self.listReady = listReady
    }

    public static let off = HeartbeatSyncState(syncOn: false, account: nil, listReady: false)
}

/// Keeps this device's own `LibraryDevice` row (the `Device` record) current, on a cadence (`summaries.md` "Cadence",
/// `model-providers.md` §4 "Heartbeat"):
///
/// - at once when no row exists, or when its `kind`, `appVersion`, `summarizer` or `summaryModel` differ from this
///   device's, or the core of its model report does (the set of keys, each row's status, `auto`, `away` and `job`);
///   after this heartbeat's first write, compared with what it last wrote, so a row a fetch overwrote, as with two
///   cloned Macs, waits for the age rules. The rest of the report (`ctx`, `t`, `m`, `p`, `rs`, `f`, `name`) and the
///   adopted choices never cause a write: they go out with whatever write happens next;
/// - at launch and on coming to the front when its `activeAt` is over 15 minutes old;
/// - at a poll tick when it is older than `tickInterval()`: 15 minutes while sync is on, another counted device was
///   active in the last 30 days, and this device has a ready row with automatic summaries on (D8); else 1 hour;
/// - `away` (D8), only while another device may wait on this one (D8's conditions) and the stored row is not already
///   away, so a device alone writes no more than before: on the Mac at sleep and quit (sent at once), cleared at wake
///   and launch; on the iPhone or iPad at the background, and cleared 2 minutes after coming to the front, only if it
///   is still in front then;
/// - `setChoices` writes an edit of the shared choices at once; `noteListReady` adopts the account's choices (D29) or
///   seeds the first list (D5) at once, once.
///
/// Why: the iPhone can say "your Mac was last active 2 hours ago" without a silent push to it every minute. Each write
/// sets `activeAt` to now and saves once; sync sends it like any local change (only this row of the device list ever
/// syncs from here, `SyncEntity.isSyncable`). A device with no install id writes nothing.
///
/// Every write also copies the winning choices of the counted devices into this device's copy (D2), without changing a
/// stamp, and marks the copy as the current account's once the account's list is known (D29).
@MainActor
public final class DeviceHeartbeat {
    /// At launch and on coming to the front, a row older than this is written again.
    public static let foregroundInterval: TimeInterval = 15 * 60
    /// At a poll tick, a row older than this is written again (`tickInterval()`).
    public static let slowTickInterval: TimeInterval = 3600
    /// D8: the tick while another device may wait on this one.
    public static let fastTickInterval: TimeInterval = 15 * 60
    /// D8: another counted device counts for the fast tick when it was active this recently.
    public static let othersWindow: TimeInterval = 30 * 24 * 3600
    /// D8: a handheld clears `away` this long after coming to the front, when it is still in front.
    public static let foregroundAwayDelay: TimeInterval = 120

    let store: LibraryStore
    /// The capture channel this device records on ("iphone", "ipad", "mac").
    public let kind: String
    /// The app's version (`CFBundleShortVersionString`).
    public let appVersion: String
    public private(set) var summarizer: SummarizerState
    /// The model id while a provider is chosen (`"apple.core3"`).
    public private(set) var summaryModel: String?
    /// The model report as the reporter last published it, without `away` and `job` (the heartbeat's own). nil: none
    /// yet, so the row's `models` is left as stored.
    public private(set) var report: DeviceReport?
    /// D8: the device is away (a Mac asleep or quitting, a handheld in the background).
    public private(set) var away = false
    /// D30: the automatic job this device reports.
    public private(set) var job: DeviceReport.Job?
    /// When this heartbeat last wrote the row.
    public private(set) var lastWriteAt: Date?

    /// Sync's state (`SyncCoordinator.heartbeatState`); nil reads as sync off.
    public var sync: (@MainActor () -> HeartbeatSyncState)?
    /// Sends this device's row at once (`SyncCoordinator.sendDeviceNow`), after an `away` write.
    public var sendNow: (@MainActor () async -> Void)?
    /// How the handheld waits before clearing `away` (tests replace it).
    public var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    private var inFront = true
    private var awayClearAt: Date?
    private var awayClearTask: Task<Void, Never>?
    private let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "devices")

    /// `kind` defaults to the store's capture channel. Until the summary jobs say otherwise (`setReport`) the device
    /// says it cannot make summaries.
    public init(store: LibraryStore, appVersion: String, kind: String? = nil, summarizer: SummarizerState = .unsupported,
                summaryModel: String? = nil) {
        self.store = store
        self.appVersion = appVersion
        self.kind = kind ?? store.localChannel
        self.summarizer = summarizer
        self.summaryModel = summaryModel
    }

    private var isHandheld: Bool { kind != CaptureChannel.mac }
    private var syncState: HeartbeatSyncState { sync?() ?? .off }

    // MARK: Cadence

    /// The app finished launching. A Mac clears `away` at once (it was asleep or quit); a handheld keeps the stored
    /// value until it has been in front for 2 minutes (D8).
    @discardableResult public func noteLaunch() -> Bool {
        if isHandheld, let id = store.deviceRecordID, let row = try? store.deviceRow(id) {
            away = ModelRowCodec.decodeReport(row.modelsData)?.away ?? false
        }
        let wrote = foreground()
        return wrote
    }

    /// The app came to the front.
    @discardableResult public func noteForeground() -> Bool { foreground() }

    /// The poll's 60 s check ran (the Mac's, and the iPhone's while in front).
    @discardableResult public func tick() -> Bool {
        if clearAwayIfDue() { return true }
        return beat(ifOlderThan: tickInterval())
    }

    /// D8: 15 minutes while sync is on, another counted device was active in the last 30 days, and this device has a
    /// ready row with automatic summaries on; otherwise an hour.
    public func tickInterval() -> TimeInterval {
        waitedOn(syncState) ? Self.fastTickInterval : Self.slowTickInterval
    }

    private func foreground() -> Bool {
        inFront = true
        guard isHandheld, away else { return beat(ifOlderThan: Self.foregroundInterval) }
        // A write that happens anyway clears `away` with it; otherwise it is cleared 2 minutes from now, if still in
        // front, so a quick look costs no write.
        if isOld(Self.foregroundInterval) {
            away = false
            return beat(ifOlderThan: nil, force: true)
        }
        scheduleAwayClear()
        return false
    }

    // MARK: What the device reports

    /// The model report changed (`ModelReporter`), with the legacy `summarizer` and `summaryModel` that V9 devices read
    /// (§4). Written at once when its core differs (see the type's notes); `report`'s own `away` and `job` are ignored.
    @discardableResult public func setReport(_ report: DeviceReport?, legacy: SummarizerState, model: String?) -> Bool {
        if let report { self.report = report }
        summarizer = legacy
        summaryModel = model
        return beat(ifOlderThan: nil)
    }

    /// D30: the automatic job this device is working on, written at once (the reporter keeps its 60 s gap). With
    /// `quietly`, a cleared job is not written now: it goes with the next write.
    @discardableResult public func setJob(_ job: DeviceReport.Job?, quietly: Bool = false) -> Bool {
        guard job != self.job else { return false }
        self.job = job
        if quietly, job == nil {
            lastWritten?.core?.job = nil
            return false
        }
        return beat(ifOlderThan: nil)
    }

    // MARK: Away (D8)

    /// The Mac goes to sleep: `away`, written and sent at once (best effort), but only while another device may wait
    /// on this one (D8) and the stored row is not already away. nil when nothing was written. Await the task to wait
    /// for the send.
    @discardableResult public func noteSleep() -> Task<Void, Never>? { macAway() }

    /// The Mac quits: as `noteSleep` (nil, so the quit does not wait, when nothing was written).
    @discardableResult public func noteQuit() -> Task<Void, Never>? { macAway() }

    private func macAway() -> Task<Void, Never>? {
        guard waitedOn(syncState), !storedAway else { return nil }
        return setAway(true)
    }

    /// The Mac woke: `away` cleared at once.
    @discardableResult public func noteWake() -> Bool {
        inFront = true
        guard away else { return false }
        away = false
        return beat(ifOlderThan: nil)
    }

    /// A handheld went to the background: `away`, written and sent at once, but only while another device may wait on
    /// this one (D8) and the stored row is not already away. Await the task to wait for the send.
    @discardableResult public func noteBackground() -> Task<Void, Never>? {
        inFront = false
        awayClearTask?.cancel()
        awayClearTask = nil
        awayClearAt = nil
        guard isHandheld else { return nil }
        guard waitedOn(syncState), !storedAway else { return nil }
        return setAway(true)
    }

    private func setAway(_ value: Bool) -> Task<Void, Never>? {
        away = value
        guard beat(ifOlderThan: nil) else { return nil }
        guard let sendNow else { return nil }
        return Task { @MainActor in await sendNow() }
    }

    private var storedAway: Bool {
        guard let id = store.deviceRecordID, let row = try? store.deviceRow(id) else { return false }
        return ModelRowCodec.decodeReport(row.modelsData)?.away ?? false
    }

    private func scheduleAwayClear() {
        awayClearAt = store.clock.now.addingTimeInterval(Self.foregroundAwayDelay)
        awayClearTask?.cancel()
        let sleep = self.sleep
        awayClearTask = Task { @MainActor [weak self] in
            guard (try? await sleep(.seconds(Self.foregroundAwayDelay))) != nil, !Task.isCancelled else { return }
            self?.clearAwayIfDue()
        }
    }

    /// The handheld has been in front for 2 minutes: `away` is cleared, written only when the stored row says away.
    @discardableResult func clearAwayIfDue() -> Bool {
        guard let at = awayClearAt, inFront, store.clock.now >= at else { return false }
        awayClearAt = nil
        awayClearTask = nil
        away = false
        guard storedAway else { return false }
        return beat(ifOlderThan: nil, force: true)
    }

    /// Another device may wait on this one (D8): sync is on, another counted device was active in the last 30 days,
    /// and this device has a ready row with automatic summaries on.
    private func waitedOn(_ sync: HeartbeatSyncState) -> Bool {
        guard sync.syncOn, let report, report.auto, report.rows.contains(where: { $0.status == .ready }),
              let selfID = store.deviceRecordID else { return false }
        let now = store.clock.now
        let others = (try? store.countedDeviceRows(syncOn: true)) ?? []
        return others.contains { $0.id != selfID && now.timeIntervalSince($0.activeAt) <= Self.othersWindow }
    }

    // MARK: The shared choices

    /// An edit of the shared choices (`ModelRanking`), an adoption or the first seed: written at once. `account` is
    /// the account the copy belongs to (D29), nil for an edit with sync off.
    @discardableResult public func setChoices(_ data: Data, account: String?) -> Bool {
        beat(ifOlderThan: nil, force: true, choices: (data, account))
    }

    /// This run's first fetch ended and the account's list is known (D29): when this device's copy does not belong to
    /// the account yet, adopt the account's winners, or publish this device's copy at its own stamps (or seed the first
    /// list, D5), written at once. Nothing when the copy already belongs to the account and has a list. Returns whether
    /// it wrote.
    @discardableResult public func noteListReady() -> Bool {
        let sync = syncState
        guard sync.syncOn, sync.listReady, let account = sync.account, let id = store.deviceRecordID else { return false }
        let row = try? store.deviceRow(id)
        // Already the account's, with a list: a newer winner of another device is copied in only with a write that
        // happens anyway (D2), never at a round's end.
        if row?.choicesAccount == account, ModelRowCodec.decodeChoices(row?.choicesData)?.list != nil { return false }
        guard let next = nextChoices(row: row, sync: sync) else { return false }
        if row?.choicesAccount == account, row?.choicesData == next { return false }
        return beat(ifOlderThan: nil, force: true, choices: (next, account))
    }

    /// The copy of the choices a write carries, nil to leave the stored copy as it is (D2, D5, D29).
    ///
    /// - Sync on, before the account's list is known: nothing (the stored copy is kept and not sent).
    /// - Sync on, the copy belongs to the account: the winners copied in, stamps unchanged.
    /// - Sync on, it does not: the account's winners when it has any; else this device's copy at its own stamps when it
    ///   belongs to no account (edited with sync off); else a new copy. Never another account's copy.
    /// - Sync off: this device's copy alone.
    ///
    /// Then, when no `list` part is visible and this device has a report, the first list is seeded at rev 1 (D5).
    private func nextChoices(row: LibraryDevice?, sync: HeartbeatSyncState) -> Data? {
        guard let selfID = store.deviceRecordID else { return nil }
        let now = store.clock.now
        let stored = row?.choicesData
        let own = ModelRowCodec.decodeChoices(stored)
        let devices = snapshots(sync: sync, selfID: selfID, row: row)
        var next: SharedChoices
        if sync.syncOn {
            guard sync.listReady, let account = sync.account else { return nil }
            let list = ModelList.effective(selfID: selfID, devices: devices, syncOn: true, now: now)
            if row?.choicesAccount == account {
                next = ModelList.merged(own: own, winners: list)
            } else if list.hasChoices {
                next = ModelList.merged(own: nil, winners: list)
            } else if row?.choicesAccount == nil, let own {
                next = own
            } else {
                next = SharedChoices()
            }
        } else {
            next = own ?? SharedChoices()
        }
        // A winning prompt over this build's limits is not copied (`ModelList.withoutUnwritablePrompt`), so the rest of
        // the winners still are.
        next = ModelList.withoutUnwritablePrompt(next)
        if next.list == nil, composedReport != nil {
            let seedDevices = sync.syncOn ? devices : devices.filter { $0.id == selfID }
            let seed = ModelList.seed(selfID: selfID, devices: seedDevices)
            if !seed.rows.isEmpty { next.list = seed }
        }
        // Unchanged, and already this account's (or, with sync off, this device's alone): nothing to write, so the
        // copy keeps its account.
        if next == own, !sync.syncOn || row?.choicesAccount == sync.account { return nil }
        if next.isEmpty, own == nil { return nil }
        guard let data = ModelRowCodec.encode(next) else {
            log.error("The model list is over its limits; this device's copy is left as it is")
            return nil
        }
        return data
    }

    /// The counted devices for the list, with this device's report as this heartbeat would write it.
    private func snapshots(sync: HeartbeatSyncState, selfID: UUID, row: LibraryDevice?) -> [DeviceSnapshot] {
        var devices = (try? store.modelDevices(syncOn: sync.syncOn, accountHash: sync.account)) ?? []
        guard let report = composedReport, let platform = DevicePlatform(channel: kind) else { return devices }
        let now = store.clock.now
        if let i = devices.firstIndex(where: { $0.id == selfID }) {
            devices[i].report = report
        } else {
            devices.append(DeviceSnapshot(id: selfID, platform: platform, createdAt: row?.createdAt ?? now,
                                          activeAt: now, report: report, legacySummarizer: summarizer,
                                          legacyModel: summaryModel))
        }
        return devices
    }

    // MARK: Writing

    /// The report this heartbeat writes: the reporter's, with its own `away` and `job`.
    private var composedReport: DeviceReport? {
        guard var r = report else { return nil }
        r.away = away
        r.job = job
        return r
    }

    /// The part of a report whose change is written at once.
    private struct Core: Equatable {
        var rows: [String: String], auto: Bool, away: Bool, job: DeviceReport.Job?
        init(_ r: DeviceReport) {
            rows = Dictionary(r.rows.map { ($0.k, $0.s) }, uniquingKeysWith: { a, _ in a })
            auto = r.auto; away = r.away; job = r.job
        }
    }

    /// The values this heartbeat last wrote, kept in memory. `core` nil: no report (the stored one is not compared).
    private struct Values: Equatable {
        var kind: String, appVersion: String, summarizerRaw: String, summaryModel: String?
        var core: Core?

        func differs(from other: Values) -> Bool {
            if kind != other.kind || appVersion != other.appVersion || summarizerRaw != other.summarizerRaw
                || summaryModel != other.summaryModel { return true }
            guard let core else { return false }
            return core != other.core
        }
    }
    private var current: Values {
        Values(kind: kind, appVersion: appVersion, summarizerRaw: summarizer.rawValue, summaryModel: summaryModel,
               core: composedReport.map(Core.init))
    }
    private var lastWritten: Values?

    private func isOld(_ age: TimeInterval) -> Bool {
        guard let id = store.deviceRecordID, let row = try? store.deviceRow(id) else { return true }
        return store.clock.now.timeIntervalSince(row.activeAt) > age
    }

    /// Writes the row when it is missing or differs, or when its `activeAt` is older than `age` (nil: never for age
    /// alone), or with `force`. Returns whether it wrote.
    ///
    /// Once this heartbeat has written, "differs" means this device's values changed since that write, not that the
    /// stored row differs: two Macs cloned with Migration Assistant share one record, and a fetch replaces this Mac's
    /// row with the other Mac's values. Comparing with the row would then write again at every 60 s tick on both, so
    /// the record (and a silent push to every device) would change about once a minute. A row a fetch overwrote is
    /// written again only on the age rules. Before the first write of this run the row is compared, so an update (a new
    /// app version) is written at launch.
    private func beat(ifOlderThan age: TimeInterval?, force: Bool = false,
                      choices explicit: (data: Data, account: String?)? = nil) -> Bool {
        guard let id = store.deviceRecordID else { return false }
        let now = store.clock.now
        let row = try? store.deviceRow(id)
        let values = current
        let differs: Bool
        if row == nil {
            differs = true
        } else if let lastWritten {
            differs = values.differs(from: lastWritten)
        } else {
            differs = row.map {
                values.differs(from: Values(kind: $0.kind, appVersion: $0.appVersion, summarizerRaw: $0.summarizerRaw,
                                            summaryModel: $0.summaryModel,
                                            core: ModelRowCodec.decodeReport($0.modelsData).map(Core.init)))
            } ?? true
        }
        let old = age.map { a in row.map { now.timeIntervalSince($0.activeAt) > a } ?? true } ?? false
        guard differs || old || force else { return false }

        var models: Data?
        if let report = composedReport {
            models = ModelRowCodec.encode(report)
            if models == nil { log.error("The model report is over its limits; the stored one is kept") }
        }
        let sync = syncState
        var choices = explicit
        if choices == nil, let data = nextChoices(row: row, sync: sync) {
            let account = sync.syncOn ? sync.account : nil
            choices = (data, account)
        }
        do {
            try store.writeDeviceRow(id: id, kind: kind, appVersion: appVersion, summarizer: summarizer,
                                     summaryModel: summaryModel, models: models, choices: choices, now: now)
            lastWritten = values
            lastWriteAt = now
            log.notice("Device record written (\(self.summarizer.rawValue, privacy: .public))")
            return true
        } catch {
            log.error("Writing the device record failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

extension LibraryStore {
    /// The device row with this id, if any.
    func deviceRow(_ id: UUID) throws -> LibraryDevice? {
        var d = FetchDescriptor<LibraryDevice>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Writes this device's row (creating it the first time) with `activeAt = now`. One save. `models` nil leaves the
    /// stored report; `choices` nil leaves the stored copy and its account (D29), otherwise both are set.
    func writeDeviceRow(id: UUID, kind: String, appVersion: String, summarizer: SummarizerState, summaryModel: String?,
                        models: Data? = nil, choices: (data: Data, account: String?)? = nil, now: Date) throws {
        let row: LibraryDevice
        if let existing = try deviceRow(id) {
            row = existing
        } else {
            row = LibraryDevice(id: id, kind: kind, appVersion: appVersion, summarizerRaw: summarizer.rawValue, now: now)
            context.insert(row)
        }
        if row.kind != kind { row.kind = kind }
        if row.appVersion != appVersion { row.appVersion = appVersion }
        if row.summarizerRaw != summarizer.rawValue { row.summarizerRaw = summarizer.rawValue }
        if row.summaryModel != summaryModel { row.summaryModel = summaryModel }
        if let models, row.modelsData != models { row.modelsData = models }
        if let choices {
            if row.choicesData != choices.data { row.choicesData = choices.data }
            if row.choicesAccount != choices.account { row.choicesAccount = choices.account }
        }
        row.activeAt = now
        try context.save()
    }
}
