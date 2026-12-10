import Foundation
import SwiftData
import TranscribeCore

/// What a device can do about summaries, as its `Device` record says (`LibraryDevice.summarizerRaw`; `summaries.md`
/// "Decisions: device records"). The raw values are stored and synced, so they never change.
public enum SummarizerState: String, Sendable, Codable, CaseIterable {
    /// Its provider is available and automatic summaries are on.
    case ready
    /// Its provider is available and automatic summaries are off.
    case off
    /// Apple Intelligence is turned off on it.
    case appleIntelligenceOff
    /// Apple's model is still getting ready (`modelNotReady`).
    case preparing
    /// It cannot make summaries (`deviceNotEligible`, or a provider that is only a stub is chosen).
    case unsupported
}

/// Another device of the library as the views name it.
public struct DeviceInfo: Sendable, Equatable {
    public var id: UUID
    public var platform: DevicePlatform
    public var activeAt: Date
    /// How the model list names it (D19: the name it reported, else "your iPhone", "your other Mac"); nil: the views
    /// name it by its platform.
    public var label: String?

    public init(id: UUID, platform: DevicePlatform, activeAt: Date, label: String? = nil) {
        self.id = id; self.platform = platform; self.activeAt = activeAt; self.label = label
    }
}

/// Who makes a recording's summary, as its route says (`DeviceDirectory.summaryWait`, `model-providers.md` §8
/// "Wording elsewhere"). A model is named as its row names it ("qwen3:14b", "Apple's model").
public enum SummaryWait: Sendable, Equatable {
    /// A row of this device makes it (the model of the row it would run; nil while its rows are backed off).
    case here(String?)
    /// This device cannot, and sync is off, so no other device's summary can arrive.
    case needsSync
    /// An available row on another device will make it, given until `until` (D9).
    case elsewhere(DeviceInfo, model: String, until: Date)
    /// Another device reports it is making it (D30), with its first ready model when it reported one.
    case working(DeviceInfo, model: String?)
    /// A higher row is waited for until `until`: its server app is being opened, or the custom wait (D10, D23).
    /// `DeviceInfo` nil: a row of this device.
    case waitingHigher(DeviceInfo?, model: String, until: Date)
    /// No row is available now; the first other device's row that is ready but not open now (asleep, closed, away or
    /// not seen for `freshFor`) makes it once Transcribe is open there.
    case notOpen(DeviceInfo, model: String)
    /// The first other device's row could make it once Apple Intelligence is ready there.
    case preparingElsewhere(DeviceInfo)
    /// The first other device's row could make it once Apple Intelligence is turned on there.
    case aiOffElsewhere(DeviceInfo)
    /// The first other device's row is ready but that device has automatic summaries off.
    case offElsewhere(DeviceInfo)
    /// No row of the list can make it now.
    case noModel
}

/// Who the user waits for (`summaries.md` "Who the user waits for", `model-providers.md` §8). Pure: it reads the route
/// and the list it is given and the clock it is given.
public enum DeviceDirectory {
    /// A device inactive this long is ignored (rows are never deleted automatically).
    public static let staleAfter: TimeInterval = 30 * 24 * 3600

    /// One device row as the directory reads it.
    public struct Device: Sendable, Equatable {
        public var id: UUID
        /// The capture channel (`kind`): "iphone", "ipad" or "mac".
        public var kind: String
        /// nil for a value this build does not know (a newer build's state).
        public var summarizer: SummarizerState?
        public var activeAt: Date

        public init(id: UUID, kind: String, summarizer: SummarizerState?, activeAt: Date) {
            self.id = id; self.kind = kind; self.summarizer = summarizer; self.activeAt = activeAt
        }

        @MainActor public init(_ row: LibraryDevice) {
            self.init(id: row.id, kind: row.kind, summarizer: SummarizerState(rawValue: row.summarizerRaw), activeAt: row.activeAt)
        }
    }

    /// Who the user waits for, from a recording's route (`ModelChooser.choose`):
    ///
    /// - `.run` and `.backoff` → `.here` (this device makes it; its hold or failure shows);
    /// - `.elsewhere` → `.elsewhere` with that row's device and model; `.working` → `.working`;
    /// - `.waitForHigher` → `.waitingHigher` (no device for a row of this device);
    /// - `.noModel`: sync off → `.needsSync`; else the first row on another device (not seen in 30 days: skipped)
    ///   that is ready but not open now → `.notOpen`, ready with automatic summaries off there → `.offElsewhere`,
    ///   getting ready → `.preparingElsewhere`, Apple Intelligence off → `.aiOffElsewhere`; else `.noModel`. A row on
    ///   an iPhone or iPad is skipped for a recording older than `SummaryPolicy.handheldWindow` (D12): that device
    ///   never makes it by itself, as the chooser decided.
    ///
    /// `createdAt` is the recording's (nil: made now). A device is named by `labels` (D19) when given. A device active
    /// "in the future" (its clock runs ahead) counts as active now.
    public static func summaryWait(route: ModelChooser.Choice, list: EffectiveList, selfID: UUID, syncOn: Bool,
                                   labels: [UUID: String] = [:], createdAt: Date? = nil, now: Date) -> SummaryWait {
        let made = createdAt ?? now
        func row(_ ref: RowRef) -> ListedRow? { list.rows.first { $0.ref == ref } }
        func info(_ d: DeviceSnapshot) -> DeviceInfo {
            DeviceInfo(id: d.id, platform: d.platform, activeAt: d.activeAt, label: labels[d.id])
        }
        func model(_ ref: RowRef) -> String { row(ref)?.displayModel ?? ModelList.displayModel(ref.key) }
        switch route {
        case .run(let ref, _):
            return .here(model(ref))
        case .backoff:
            return .here(nil)
        case .elsewhere(let ref, let until):
            guard let r = row(ref) else { return .noModel }
            return .elsewhere(info(r.device), model: r.displayModel, until: until)
        case .working(let id, _):
            guard let d = list.devices.first(where: { $0.id == id }) else { return .noModel }
            let first = list.rows.first { $0.ref.device == id && $0.status == .ready && $0.ref.key.isChoosable }
            return .working(info(d), model: first?.displayModel)
        case .waitForHigher(let ref, let until):
            let device = ref.device == selfID ? nil : row(ref).map { info($0.device) }
            return .waitingHigher(device, model: model(ref), until: until)
        case .noModel:
            guard syncOn else { return .needsSync }
            for r in list.rows where r.ref.device != selfID && r.ref.key.isChoosable {
                let d = r.device
                guard now.timeIntervalSince(min(d.activeAt, now)) <= staleAfter else { continue }
                // D12: a handheld never makes a recording outside its window by itself.
                if d.platform != .mac, now.timeIntervalSince(made) > SummaryPolicy.handheldWindow { continue }
                switch r.status {
                case .ready?:
                    if !d.auto { return .offElsewhere(info(d)) }
                    // Open there and past its hand-over time: it is still the one that can make it.
                    if ModelChooser.isAvailable(r, createdAt: made, now: now) {
                        return .elsewhere(info(d), model: r.displayModel, until: now)
                    }
                    return .notOpen(info(d), model: r.displayModel)
                case .preparing?: return .preparingElsewhere(info(d))
                case .aiOff?: return .aiOffElsewhere(info(d))
                default: continue
                }
            }
            return .noModel
        }
    }
}

public extension LibraryStore {
    /// Every device row of the library, this device's included, as the directory reads them.
    func libraryDevices() throws -> [DeviceDirectory.Device] {
        try context.fetch(FetchDescriptor<LibraryDevice>()).map(DeviceDirectory.Device.init)
    }
}

extension LibraryStore {
    /// The device rows that count: every row while sync is off; while it is on, this device's row and the rows whose
    /// record came from the current account's zone since sync last joined. A row left from a previous account (an
    /// account merge) or from before Remove iCloud Copy stays in the store (rows are never deleted) but is not a device
    /// of this library now; it counts again once its record arrives in the zone.
    internal func countedDeviceRows(syncOn: Bool) throws -> [LibraryDevice] {
        var rows = try context.fetch(FetchDescriptor<LibraryDevice>())
        if syncOn {
            let raw = SyncRecordType.device.rawValue
            let synced = Set(try context.fetch(FetchDescriptor<SyncRecordState>(predicate: #Predicate { $0.typeRaw == raw }))
                .filter { $0.systemFields != nil }.map(\.entityID))
            rows = rows.filter { $0.id == deviceRecordID || synced.contains($0.id) }
        }
        return rows
    }

    /// The devices of the model list (`model-providers.md` §4 "Counting devices"): the counted rows, of a known kind,
    /// with their report and choices decoded (a payload that does not decode reads as none). This device's own copy of
    /// the choices is given only when it counts (D29): with sync on, only while it belongs to `accountHash`; with sync
    /// off, always. Another device's copy is given as stored.
    internal func modelDevices(syncOn: Bool, accountHash: String?) throws -> [DeviceSnapshot] {
        try countedDeviceRows(syncOn: syncOn).compactMap { row in
            guard let platform = DevicePlatform(channel: row.kind) else { return nil }
            let own = row.id == deviceRecordID
            let choicesCount = !own || !syncOn || RecordProjector.choicesCount(row, account: accountHash)
            return DeviceSnapshot(id: row.id, platform: platform, createdAt: row.createdAt, activeAt: row.activeAt,
                                  report: ModelRowCodec.decodeReport(row.modelsData),
                                  legacySummarizer: SummarizerState(rawValue: row.summarizerRaw),
                                  legacyModel: row.summaryModel,
                                  choices: choicesCount ? ModelRowCodec.decodeChoices(row.choicesData) : nil)
        }
    }
}
