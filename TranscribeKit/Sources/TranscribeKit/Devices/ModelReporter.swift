import Foundation
import os
import TranscribeCore

/// Builds this device's model report (`Device.models`, `model-providers.md` §4 "The reporter") from its own rows and
/// hands it to the heartbeat, paced so that a report alone writes the record seldom:
///
/// - a changed set of keys, a row turning ready, or a change of `auto` publishes at once;
/// - a row leaving ready publishes only after it has stayed not ready for 120 s (until then it is reported ready);
/// - writes caused by the report alone are at least 60 s apart; a change held back goes out at the next `flush()`
///   (the poll tick);
/// - a change of the rest (`ctx`, `t`, `m`, `p`) is handed over without a write and goes out with the next one.
///
/// The legacy `summarizer` and `summaryModel` that V9 devices read (§4 "The legacy Device fields") are worked out here
/// from the paced statuses it publishes, never from the live ones, so a row that leaves ready for less than 120 s
/// changes neither, and a change of them alone is held by the same 60 s gap as the report's own.
///
/// It keeps, per key, when the row was first reported (`f`) and since when it is ready (`rs`), read back at launch from
/// this device's own stored report, so they survive a relaunch, and forgets them when the key leaves this device's
/// rows (found again, it is a new row). A key over D4's limits is never reported, nor are rows
/// past 32; the log gives only their count. `away` is the heartbeat's own (`noteSleep`, `noteBackground`, …); the job
/// report goes through here (`setJob`, D30).
@MainActor
public final class ModelReporter {
    /// One of this device's rows, as the providers say.
    public struct OwnRow: Sendable, Equatable {
        public var key: ModelKey
        public var status: RowStatus
        /// The provider kind it writes in `by.provider` ("apple", "localServer", "fake").
        public var provider: String?
        /// The model id it writes in `by.model`.
        public var model: String?
        public var contextSize: Int?
        public var supportsTools: Bool?

        public init(key: ModelKey, status: RowStatus, provider: String? = nil, model: String? = nil,
                    contextSize: Int? = nil, supportsTools: Bool? = nil) {
            self.key = key; self.status = status; self.provider = provider; self.model = model
            self.contextSize = contextSize; self.supportsTools = supportsTools
        }
    }

    /// A row that leaves ready is reported ready this long first.
    public static let leaveReadyAfter: TimeInterval = 120
    /// Writes caused by the report alone are at least this far apart.
    public static let reportGap: TimeInterval = 60
    /// A job report is written at most this often (D30).
    public static let jobGap: TimeInterval = 60

    public let heartbeat: DeviceHeartbeat
    let clock: AppClock
    /// The device's label (D19), nil when it reports none. Read off the main actor after launch, so it may be set
    /// later: it goes out with the next write, never causing one.
    public var name: String?

    /// The report last handed to the heartbeat.
    public private(set) var published: DeviceReport?
    private var firstReported: [String: Int64] = [:]
    private var readySince: [String: Int64] = [:]
    private var leftReadyAt: [String: Date] = [:]
    private var lastReportWrite: Date?
    private var lastJobWrite: Date?
    private var inputs: (rows: [OwnRow], auto: Bool, order: [ModelKey]?)?
    /// The legacy values last handed to the heartbeat with `published`.
    public private(set) var publishedLegacy: Legacy?

    /// The legacy `summarizer` and `summaryModel` of a report.
    public struct Legacy: Sendable, Equatable {
        public var state: SummarizerState
        public var model: String?
    }
    private let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "devices")

    public init(heartbeat: DeviceHeartbeat, clock: AppClock, name: String? = nil) {
        self.heartbeat = heartbeat
        self.clock = clock
        self.name = name
        if let id = heartbeat.store.deviceRecordID, let row = try? heartbeat.store.deviceRow(id),
           let stored = ModelRowCodec.decodeReport(row.modelsData) {
            for r in stored.rows {
                let k = ModelKey(r.k).raw
                firstReported[k] = r.f
                if r.status == .ready, let rs = r.rs { readySince[k] = rs }
            }
        }
    }

    /// This device has a ready row and automatic summaries on, as last published.
    public var hasReadyRow: Bool {
        guard let published else { return false }
        return published.auto && published.rows.contains { $0.status == .ready }
    }

    /// This device's rows and its automatic summaries switch. `order` is this device's rows as the model list holds
    /// them, top first, removed rows left out (nil: `rows`' order): the legacy values V9 devices read come from it
    /// (`legacy(of:rows:order:)`). Returns whether the record was written.
    @discardableResult
    public func update(rows: [OwnRow], auto: Bool, order: [ModelKey]? = nil) -> Bool {
        inputs = (rows, auto, order)
        return publish()
    }

    /// The legacy values of a published report (§4): `summarizer` from the paced statuses of this device's listed rows
    /// in list order (`SummaryJobs.legacyState`), `summaryModel` the model id of the first of them that is ready.
    nonisolated static func legacy(of report: DeviceReport, rows: [OwnRow], order: [ModelKey]?) -> Legacy {
        var status: [String: RowStatus] = [:]
        for r in report.rows where status[r.k] == nil { status[r.k] = r.status }
        var model: [String: String] = [:]
        for r in rows where model[r.key.raw] == nil { if let m = r.model { model[r.key.raw] = m } }
        let keys = order ?? rows.map(\.key)
        let listed = keys.map { (key: $0, status: status[$0.raw]) }
        let top = listed.first { $0.key.isChoosable && $0.status == .ready }
        return Legacy(state: SummaryJobs.legacyState(rows: listed, auto: report.auto),
                      model: top.flatMap { model[$0.key.raw] })
    }

    /// The poll tick: a change held back by the 120 s or 60 s rules goes out now if it may. Returns whether it wrote.
    @discardableResult
    public func flush() -> Bool { publish() }

    /// D30: this device starts an automatic job on `recordingID` while another device could take it. Written at once,
    /// but at most once a minute. Returns whether it wrote.
    @discardableResult
    public func setJob(_ recordingID: UUID) -> Bool {
        let now = clock.now
        if let last = lastJobWrite, now.timeIntervalSince(last) < Self.jobGap { return false }
        let wrote = heartbeat.setJob(DeviceReport.Job(r: recordingID, s: Int64(now.timeIntervalSince1970.rounded(.down))))
        if wrote { lastJobWrite = now }
        return wrote
    }

    /// D30: the job ended. With a saved summary the report is cleared at the next write; without one it is written
    /// cleared at once.
    @discardableResult
    public func endJob(savedSummary: Bool) -> Bool {
        heartbeat.setJob(nil, quietly: savedSummary)
    }

    // MARK: Building and pacing

    private func publish() -> Bool {
        guard let inputs else { return false }
        let now = clock.now
        let report = build(inputs.rows, auto: inputs.auto, now: now)
        let legacy = Self.legacy(of: report, rows: inputs.rows, order: inputs.order)
        if let published, let publishedLegacy, Self.core(published) == Self.core(report), publishedLegacy == legacy {
            self.published = report
            return heartbeat.setReport(report, legacy: legacy.state, model: legacy.model)
        }
        if published != nil, let last = lastReportWrite, now.timeIntervalSince(last) < Self.reportGap { return false }
        self.published = report
        publishedLegacy = legacy
        let ready = Set(report.rows.filter { $0.status == .ready }.map(\.k))
        leftReadyAt = leftReadyAt.filter { ready.contains($0.key) }
        let wrote = heartbeat.setReport(report, legacy: legacy.state, model: legacy.model)
        if wrote { lastReportWrite = now }
        return wrote
    }

    private static func core(_ r: DeviceReport) -> [String] {
        ["auto=\(r.auto)"] + r.rows.map { "\($0.k)=\($0.s)" }.sorted()
    }

    private func build(_ rows: [OwnRow], auto: Bool, now: Date) -> DeviceReport {
        let nowS = Int64(now.timeIntervalSince1970.rounded(.down))
        var seen = Set<String>()
        var out: [DeviceReport.Row] = []
        var tooLong = 0, tooMany = 0
        let wasReady = Set((published?.rows ?? []).filter { $0.status == .ready }.map(\.k))
        for row in rows {
            let k = row.key.raw
            guard row.key.isReportable else { tooLong += 1; continue }
            guard seen.insert(k).inserted else { continue }
            guard out.count < ModelRowCodec.maxReportRows else { tooMany += 1; continue }
            let f = min(firstReported[k] ?? nowS, nowS)
            firstReported[k] = f
            var status = row.status
            var rs: Int64?
            if status == .ready {
                leftReadyAt[k] = nil
                rs = min(readySince[k] ?? nowS, nowS)
                readySince[k] = rs
            } else if let left = leftReadyAt[k] ?? (wasReady.contains(k) ? now : nil) {
                // Kept until a report without it ready is published (`publish`), so a write held back by the 60 s gap
                // does not start the 120 s again.
                leftReadyAt[k] = left
                if now.timeIntervalSince(left) < Self.leaveReadyAfter {
                    status = .ready   // still reported ready for 120 s
                    rs = readySince[k]
                } else {
                    readySince[k] = nil
                }
            } else {
                readySince[k] = nil
            }
            out.append(DeviceReport.Row(k: k, s: status.rawValue, f: f, rs: rs, p: row.provider, m: row.model,
                                        ctx: row.contextSize, t: row.supportsTools))
        }
        for k in leftReadyAt.keys where !seen.contains(k) { leftReadyAt[k] = nil }
        // A model that is no longer one of this device's rows is forgotten: found again, it is new and lands at the
        // bottom (D5), as it would after a relaunch.
        for k in firstReported.keys where !seen.contains(k) { firstReported[k] = nil }
        for k in readySince.keys where !seen.contains(k) { readySince[k] = nil }
        if tooLong + tooMany > 0 {
            log.notice("Model rows not reported: \(tooLong, privacy: .public) over the length limit, \(tooMany, privacy: .public) over the row limit")
        }
        return DeviceReport(auto: auto, name: name, rows: out)
    }
}
