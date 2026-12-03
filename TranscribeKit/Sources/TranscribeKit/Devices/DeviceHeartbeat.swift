import Foundation
import os
import SwiftData
import TranscribeCore

/// Keeps this device's own `LibraryDevice` row (the `Device` record) current, on a cadence (`summaries.md` "Cadence"):
///
/// - at once when no row exists, or when its `kind`, `appVersion`, `summarizer` or `summaryModel` differ from this
///   device's (any call, `setSummarizer` included; after this heartbeat's first write, compared with what it last
///   wrote, so a row a fetch overwrote, as with two cloned Macs, waits for the age rules);
/// - at launch and on coming to the front when its `activeAt` is over 15 minutes old;
/// - at a Mac poll tick when it is over 1 hour old.
///
/// Why: the iPhone can say "your Mac was last active 2 hours ago" without a silent push to it every minute. Each write
/// sets `activeAt` to now and saves once; sync sends it like any local change (only this row of the device list ever
/// syncs from here, `SyncEntity.isSyncable`). A device with no install id writes nothing.
@MainActor
public final class DeviceHeartbeat {
    /// At launch and on coming to the front, a row older than this is written again.
    public static let foregroundInterval: TimeInterval = 15 * 60
    /// At a Mac poll tick, a row older than this is written again.
    public static let tickInterval: TimeInterval = 3600

    let store: LibraryStore
    /// The capture channel this device records on ("iphone", "ipad", "mac").
    public let kind: String
    /// The app's version (`CFBundleShortVersionString`).
    public let appVersion: String
    public private(set) var summarizer: SummarizerState
    /// The model id while a provider is chosen (`"apple.core3"`).
    public private(set) var summaryModel: String?
    private let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "devices")

    /// `kind` defaults to the store's capture channel. Until the summary jobs say otherwise (`setSummarizer`) the device
    /// says it cannot make summaries.
    public init(store: LibraryStore, appVersion: String, kind: String? = nil, summarizer: SummarizerState = .unsupported,
                summaryModel: String? = nil) {
        self.store = store
        self.appVersion = appVersion
        self.kind = kind ?? store.localChannel
        self.summarizer = summarizer
        self.summaryModel = summaryModel
    }

    /// The app finished launching.
    @discardableResult public func noteLaunch() -> Bool { beat(ifOlderThan: Self.foregroundInterval) }

    /// The app came to the front.
    @discardableResult public func noteForeground() -> Bool { beat(ifOlderThan: Self.foregroundInterval) }

    /// The Mac's 60 s check ran.
    @discardableResult public func tick() -> Bool { beat(ifOlderThan: Self.tickInterval) }

    /// What this device can do about summaries changed (`SummaryJobs.localCapability`). Written at once when it
    /// differs from the row.
    @discardableResult public func setSummarizer(_ state: SummarizerState, model: String?) -> Bool {
        summarizer = state
        summaryModel = model
        return beat(ifOlderThan: nil)
    }

    /// The values this heartbeat last wrote, kept in memory.
    private struct Values: Equatable {
        var kind: String, appVersion: String, summarizerRaw: String, summaryModel: String?
    }
    private var current: Values {
        Values(kind: kind, appVersion: appVersion, summarizerRaw: summarizer.rawValue, summaryModel: summaryModel)
    }
    private var lastWritten: Values?

    /// Writes the row when it is missing or differs, or when its `activeAt` is older than `age` (nil: never for age
    /// alone). Returns whether it wrote.
    ///
    /// Once this heartbeat has written, "differs" means this device's values changed since that write, not that the
    /// stored row differs: two Macs cloned with Migration Assistant share one record, and a fetch replaces this Mac's
    /// row with the other Mac's values. Comparing with the row would then write again at every 60 s tick on both, so
    /// the record (and a silent push to every device) would change about once a minute. A row a fetch overwrote is
    /// written again only on the age rules. Before the first write of this run the row is compared, so an update (a new
    /// app version) is written at launch.
    private func beat(ifOlderThan age: TimeInterval?) -> Bool {
        guard let id = store.deviceRecordID else { return false }
        let now = store.clock.now
        let row = try? store.deviceRow(id)
        let values = current
        let differs: Bool
        if row == nil {
            differs = true
        } else if let lastWritten {
            differs = lastWritten != values
        } else {
            differs = row.map {
                Values(kind: $0.kind, appVersion: $0.appVersion, summarizerRaw: $0.summarizerRaw,
                       summaryModel: $0.summaryModel) != values
            } ?? true
        }
        let old = age.map { a in row.map { now.timeIntervalSince($0.activeAt) > a } ?? true } ?? false
        guard differs || old else { return false }
        do {
            try store.writeDeviceRow(id: id, kind: kind, appVersion: appVersion, summarizer: summarizer,
                                     summaryModel: summaryModel, now: now)
            lastWritten = values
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

    /// Writes this device's row (creating it the first time) with `activeAt = now`. One save.
    func writeDeviceRow(id: UUID, kind: String, appVersion: String, summarizer: SummarizerState, summaryModel: String?,
                        now: Date) throws {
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
        row.activeAt = now
        try context.save()
    }
}
