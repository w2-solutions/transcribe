import Foundation
import SwiftData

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

    public init(id: UUID, platform: DevicePlatform, activeAt: Date) {
        self.id = id; self.platform = platform; self.activeAt = activeAt
    }
}

/// Who makes a recording's summary when this device does not (`DeviceDirectory.summaryWait`).
public enum SummaryWait: Sendable, Equatable {
    /// This device makes it.
    case here
    /// This device cannot, and sync is off, so no other device's summary can arrive.
    case needsSync
    /// A device that can make it was active in the last 75 minutes (Transcribe is open there).
    case making(DeviceInfo)
    /// A device that can make it was last active longer ago (up to 30 days).
    case waiting(DeviceInfo)
    /// The newest other device could make it once Apple Intelligence is ready there.
    case preparingElsewhere(DeviceInfo)
    /// The newest other device could make it once Apple Intelligence is turned on there.
    case aiOffElsewhere(DeviceInfo)
    /// The newest other device has automatic summaries off.
    case offElsewhere(DeviceInfo)
    /// No device of the library (active in the last 30 days) can make it.
    case noDevice
}

/// The library's devices and who the user waits for (`summaries.md` "Who the user waits for"). Pure: it reads the
/// device rows it is given and the clock it is given.
public enum DeviceDirectory {
    /// A row inactive this long is ignored (rows are never deleted automatically).
    public static let staleAfter: TimeInterval = 30 * 24 * 3600
    /// A `ready` device active this recently is taken to be running: the Mac writes its row at least hourly while it
    /// runs (`DeviceHeartbeat.tickInterval`), so 75 minutes leaves a margin. A guess (see "Not yet verified").
    public static let makingWindow: TimeInterval = 75 * 60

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

    /// Who the user waits for; the first rule that applies wins:
    /// 1. this device is `ready` → `.here`;
    /// 2. sync is off → `.needsSync`;
    /// 3. another `ready` device active in the last 30 days, newest first → `.making` if active within 75 minutes, else
    ///    `.waiting`;
    /// 4. another device that is `preparing`, `appleIntelligenceOff` or `off`, newest first → `.preparingElsewhere`,
    ///    `.aiOffElsewhere`, `.offElsewhere`;
    /// 5. otherwise `.noDevice`.
    ///
    /// "Another" device is any row whose id is not `selfID`, active in the last 30 days, of a known kind and state. A
    /// row active "in the future" (another device's clock runs ahead) counts as active now.
    public static func summaryWait(here: SummarizerState, syncOn: Bool, devices: [Device], selfID: UUID?,
                                   now: Date) -> SummaryWait {
        if here == .ready { return .here }
        guard syncOn else { return .needsSync }
        let others = devices
            .filter { $0.id != selfID && now.timeIntervalSince($0.activeAt) <= staleAfter }
            .compactMap { d -> (Device, DeviceInfo, SummarizerState)? in
                guard let state = d.summarizer, let platform = DevicePlatform(channel: d.kind) else { return nil }
                return (d, DeviceInfo(id: d.id, platform: platform, activeAt: d.activeAt), state)
            }
            .sorted { $0.1.activeAt != $1.1.activeAt ? $0.1.activeAt > $1.1.activeAt : $0.1.id.uuidString < $1.1.id.uuidString }
        if let (_, info, _) = others.first(where: { $0.2 == .ready }) {
            return now.timeIntervalSince(info.activeAt) <= makingWindow ? .making(info) : .waiting(info)
        }
        for (_, info, state) in others {
            switch state {
            case .preparing: return .preparingElsewhere(info)
            case .appleIntelligenceOff: return .aiOffElsewhere(info)
            case .off: return .offElsewhere(info)
            case .ready, .unsupported: continue
            }
        }
        return .noDevice
    }

    /// The kinds (capture channels) of the other devices that are `ready` and were active in the last 30 days.
    public static func readyChannels(devices: [Device], selfID: UUID?, now: Date) -> Set<String> {
        Set(devices.filter { $0.id != selfID && $0.summarizer == .ready && now.timeIntervalSince($0.activeAt) <= staleAfter }
            .map(\.kind))
    }
}

public extension LibraryStore {
    /// Every device row of the library, this device's included, as the directory reads them.
    func libraryDevices() throws -> [DeviceDirectory.Device] {
        try context.fetch(FetchDescriptor<LibraryDevice>()).map(DeviceDirectory.Device.init)
    }

    /// Who the user waits for on this device (`DeviceDirectory.summaryWait`), from the stored rows.
    ///
    /// While sync is on, another device's row counts only when its record came from the current account's zone since
    /// sync last joined: its `dv.<id>` state row holds the server's system fields. A row left from a previous account
    /// (an account merge) or from before Remove iCloud Copy stays in the store (rows are never deleted) but is not a
    /// device of this library now, so it is not waited for. It counts again once the record arrives in the zone.
    func summaryWait(here: SummarizerState, syncOn: Bool) throws -> SummaryWait {
        DeviceDirectory.summaryWait(here: here, syncOn: syncOn, devices: try countedDevices(syncOn: syncOn),
                                    selfID: deviceRecordID, now: clock.now)
    }

    /// The capture channels of the other devices that make summaries (`ready`, active in the last 30 days, counted as
    /// `summaryWait` counts them). The summary jobs wait 30 minutes before summarising a recording of such a channel,
    /// since its own device usually summarises it first (`summaries-engine.md` "Planner").
    func readySummarizerChannels(syncOn: Bool) throws -> Set<String> {
        DeviceDirectory.readyChannels(devices: try countedDevices(syncOn: syncOn), selfID: deviceRecordID, now: clock.now)
    }

    /// The device rows that count: every row while sync is off; while it is on, this device's row and the rows whose
    /// record came from the current account's zone since sync last joined.
    private func countedDevices(syncOn: Bool) throws -> [DeviceDirectory.Device] {
        var devices = try libraryDevices()
        if syncOn {
            let raw = SyncRecordType.device.rawValue
            let synced = Set(try context.fetch(FetchDescriptor<SyncRecordState>(predicate: #Predicate { $0.typeRaw == raw }))
                .filter { $0.systemFields != nil }.map(\.entityID))
            devices = devices.filter { $0.id == deviceRecordID || synced.contains($0.id) }
        }
        return devices
    }
}
