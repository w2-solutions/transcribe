import Foundation
import Observation
import TranscribeCore

/// The model list as this device reads and edits it (`model-providers.md`, blueprint §4 "ModelRanking"): the one
/// object the UI binds to, and where the summary jobs and chat read which of this device's rows are ready.
///
/// `effective` is rebuilt (`refresh()`) from the counted device rows (`LibraryStore.modelDevices`) with this device's
/// own report replaced by its live rows (`LanguageProviders.ownRows()`), so this device's statuses are never older than
/// its providers'. It is rebuilt at every availability change of a provider and after every edit; whoever learns that
/// the device rows changed (a sync round, the heartbeat) calls `refresh()` too.
///
/// An edit writes this device's copy of the shared choices at once (`DeviceHeartbeat.setChoices`), stamped
/// `(maxRev + 1, this device)` (D2), within D28's limits (`ModelList.edit`). While sync is on, edits wait until the
/// account's list is known (D3a, `canEdit`).
@MainActor @Observable
public final class ModelRanking {
    public enum EditResult: Sendable, Equatable {
        case saved
        /// D28: "Your model list is full. Remove a model first."
        case listFull
        /// Not now: the list is still loading from iCloud (D3a), or this device has no install id yet.
        case notNow
    }

    /// The list, top first, as `refresh()` last built it. It never holds the live clock (`build()`), so a rebuild with
    /// nothing new leaves it as it is.
    public private(set) var effective: EffectiveList = .empty
    /// Bumped whenever the merged removals (`effective.marks`) change.
    public private(set) var marksRevision = 0
    /// The winning `list` part's stamp. Stored, and set only when it changes, so whoever observes it (the summary jobs'
    /// `followSettings`) hears an edit, never a rebuild that changed nothing it reads.
    public private(set) var listStamp: SharedChoices.Stamp?

    @ObservationIgnored public let providers: LanguageProviders
    @ObservationIgnored let store: LibraryStore
    @ObservationIgnored let heartbeat: DeviceHeartbeat
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let clock: AppClock
    /// When this device first saw each of its own rows, and since when each is ready, for rows its stored report does
    /// not hold yet (`liveReport`): stamped once, so a later rebuild reads the same values.
    @ObservationIgnored private var ownStamps = OwnStamps()

    /// This device's id while the store has no install id: its rows still list (and run), but nothing is written.
    static let noDeviceID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    public init(store: LibraryStore, providers: LanguageProviders, heartbeat: DeviceHeartbeat, settings: AppSettings,
                clock: AppClock) {
        self.store = store
        self.providers = providers
        self.heartbeat = heartbeat
        self.settings = settings
        self.clock = clock
        providers.addAvailabilityObserver { [weak self] in self?.refresh() }
        refresh()
    }

    private var syncState: HeartbeatSyncState { heartbeat.sync?() ?? .off }
    /// This device's id in the list.
    public var selfID: UUID { store.deviceRecordID ?? Self.noDeviceID }

    // MARK: Building

    /// Builds `effective` again. Assigns it (and `listStamp`) only when it changed, so views and observers are not
    /// woken for nothing.
    public func refresh() {
        let next = build()
        guard next != effective else { return }
        if next.marks != effective.marks { marksRevision += 1 }
        if next.listStamp != listStamp { listStamp = next.listStamp }
        effective = next
    }

    /// The list from the stored device rows, with this device's report replaced by its live rows. The live clock is
    /// never put in it: this device's own `activeAt` stays as stored (the chooser and the list never age this device's
    /// own rows), and the times of rows its stored report lacks are stamped once (`ownStamps`). Otherwise every rebuild
    /// would differ from the last, and each change would wake whoever observes the list, who rebuilds it again.
    private func build() -> EffectiveList {
        let state = syncState
        let now = clock.now
        let selfID = selfID
        var devices = (try? store.modelDevices(syncOn: state.syncOn, accountHash: state.account)) ?? []
        let platform = DevicePlatform(channel: store.localChannel) ?? providers.platform
        if let i = devices.firstIndex(where: { $0.id == selfID }) {
            devices[i].report = Self.liveReport(providers.ownRows(), stored: devices[i].report,
                                                auto: settings.autoSummaries, now: now, stamps: &ownStamps)
        } else {
            let born = ownStamps.bornAt ?? now
            ownStamps.bornAt = born
            devices.append(DeviceSnapshot(id: selfID, platform: platform, createdAt: born, activeAt: born,
                                          report: Self.liveReport(providers.ownRows(), stored: nil,
                                                                  auto: settings.autoSummaries, now: now,
                                                                  stamps: &ownStamps)))
        }
        return ModelList.effective(selfID: selfID, devices: devices, syncOn: state.syncOn, now: now)
    }

    /// The times `liveReport` gave this device's rows that its stored report did not hold, kept so they never move.
    struct OwnStamps: Sendable, Equatable {
        /// First reported, unix seconds, by key.
        var firstReported: [String: Int64] = [:]
        /// Ready since, unix seconds, by key, while the row stays ready.
        var readySince: [String: Int64] = [:]
        /// This device's `createdAt` and `activeAt` while it has no stored row.
        var bornAt: Date?
    }

    /// This device's report with its live rows: `f` and `rs` kept from the stored report for the same key; for a row
    /// it lacks, first reported (or ready since) the first time this device saw it so, kept in `stamps`. `away`,
    /// `name` and `job` stay as stored.
    nonisolated static func liveReport(_ rows: [ModelReporter.OwnRow], stored: DeviceReport?, auto: Bool,
                                       now: Date, stamps: inout OwnStamps) -> DeviceReport {
        let nowS = Int64(now.timeIntervalSince1970.rounded(.down))
        var before: [String: DeviceReport.Row] = [:]
        for r in stored?.rows ?? [] where before[ModelKey(r.k).raw] == nil { before[ModelKey(r.k).raw] = r }
        var seen = Set<String>()
        var out: [DeviceReport.Row] = []
        for row in rows where row.key.isReportable && seen.insert(row.key.raw).inserted {
            let k = row.key.raw
            let old = before[k]
            let f: Int64
            if let stored = old?.f {
                f = stored
            } else {
                f = stamps.firstReported[k] ?? nowS
                stamps.firstReported[k] = f
            }
            var rs: Int64?
            if row.status == .ready {
                if old?.status == .ready, let stored = old?.rs {
                    rs = stored
                } else {
                    rs = stamps.readySince[k] ?? nowS
                    stamps.readySince[k] = rs
                }
            } else {
                stamps.readySince[k] = nil
            }
            out.append(DeviceReport.Row(k: k, s: row.status.rawValue, f: f, rs: rs, p: row.provider,
                                        m: row.model, ctx: row.contextSize, t: row.supportsTools))
        }
        return DeviceReport(auto: auto, away: stored?.away ?? false, name: stored?.name, job: stored?.job, rows: out)
    }

    // MARK: Reading

    /// D3a: an edit can be written now (sync off or paused, or the account's list is known).
    public var canEdit: Bool {
        let state = syncState
        return store.deviceRecordID != nil && (!state.syncOn || (state.listReady && state.account != nil))
    }

    /// The custom prompt, nil for the default (D25).
    public var promptText: String? { effective.promptText }
    public var waitMinutes: Int { effective.waitMinutes }

    /// The first of this device's rows that is ready and has a provider: what Summarise by hand and a new chat use.
    public func firstReadyOwn() -> RowRef? {
        effective.rows.first { row in
            row.isThisDevice && row.ref.key.isChoosable && row.status == .ready
                && providers.provider(for: row.ref.key) != nil
        }?.ref
    }

    /// This device's Apple row is in the list (not removed): shared copies, which only ever use Apple's model, may
    /// be summarised and chatted about here (§4 "Shared copies").
    public var hasOwnAppleRow: Bool {
        effective.rows.contains { $0.isThisDevice && $0.ref.key == .apple }
    }

    /// A new chat's row and provider (D18).
    public func chatProvider() -> (RowRef, any LanguageProviding)? {
        guard let ref = firstReadyOwn(), let provider = providers.provider(for: ref.key) else { return nil }
        return (ref, provider)
    }

    /// This device's rows that are ready now, for the chooser (`ModelChooser.Input.ownReady`).
    public var ownReady: Set<RowRef> {
        Set(effective.rows.filter { $0.isThisDevice && $0.status == .ready }.map(\.ref))
    }

    /// What this device's rows write in `by`, from the providers (`ModelChooser.Input.ownIdentity`).
    public func ownIdentity() -> [RowRef: ModelChooser.Identity] {
        let selfID = selfID
        var out: [RowRef: ModelChooser.Identity] = [:]
        for row in providers.ownRows() {
            guard let provider = row.provider, let model = row.model else { continue }
            out[RowRef(device: selfID, key: row.key)] = ModelChooser.Identity(provider: provider, model: model)
        }
        return out
    }

    /// This device's local rows whose server is not running while its app is installed and not running (D23,
    /// `ModelChooser.Input.openable`). Empty without an opener or a local source.
    public func openable(with opener: (any ServerAppOpening)?) -> Set<RowRef> {
        guard let opener, let local = providers.local else { return [] }
        return Set(effective.rows.filter { row in
            guard row.isThisDevice, row.status == .notRunning, let kind = local.serverKind(of: row.ref.key) else {
                return false
            }
            return opener.isInstalled(kind) && !opener.isRunning(kind)
        }.map(\.ref))
    }

    /// Sync is on, so the other devices count (D7).
    public var syncOn: Bool { syncState.syncOn }

    /// How the list names each of its devices (D19), by id.
    public func labels() -> [UUID: String] {
        let platform = DevicePlatform(channel: store.localChannel) ?? providers.platform
        return Self.labels(devices: effective.devices, selfID: selfID, selfPlatform: platform)
    }

    /// How the list names a device (D19).
    public func label(for device: DeviceSnapshot) -> String {
        let platform = DevicePlatform(channel: store.localChannel) ?? providers.platform
        let devices = effective.devices.contains { $0.id == device.id } ? effective.devices : effective.devices + [device]
        return Self.labels(devices: devices, selfID: selfID, selfPlatform: platform)[device.id]
            ?? Self.plainLabel(device, selfPlatform: platform)
    }

    /// D19: this device is "this Mac" (or "this iPhone", "this iPad"); another is the name it reported, else "your
    /// iPhone", "your iPad", "your Mac", or "your other Mac" when it is of this device's kind. When two other devices
    /// read the same, the later ones by `createdAt` get " (2)", " (3)".
    public nonisolated static func labels(devices: [DeviceSnapshot], selfID: UUID,
                                          selfPlatform: DevicePlatform) -> [UUID: String] {
        var out: [UUID: String] = [:]
        var counts: [String: Int] = [:]
        let others = devices.filter { $0.id != selfID }.sorted {
            $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id.uuidString < $1.id.uuidString
        }
        for d in devices where d.id == selfID { out[d.id] = "this \(d.platform.noun)" }
        for d in others {
            let plain = plainLabel(d, selfPlatform: selfPlatform)
            let n = (counts[plain] ?? 0) + 1
            counts[plain] = n
            out[d.id] = n == 1 ? plain : "\(plain) (\(n))"
        }
        return out
    }

    private nonisolated static func plainLabel(_ d: DeviceSnapshot, selfPlatform: DevicePlatform) -> String {
        if let name = d.report?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        return d.platform == selfPlatform ? "your other \(d.platform.noun)" : "your \(d.platform.noun)"
    }

    // MARK: Editing

    @discardableResult public func moveToTop(_ row: RowRef) -> EditResult { apply(.moveToTop(row)) }
    @discardableResult public func moveUp(_ row: RowRef) -> EditResult { apply(.moveUp(row)) }
    @discardableResult public func moveDown(_ row: RowRef) -> EditResult { apply(.moveDown(row)) }
    /// D6: the row is hidden on every device and never comes back by itself.
    @discardableResult public func remove(_ row: RowRef) -> EditResult { apply(.remove(row)) }
    /// Add Model: brings a removed (or offered) row back, at the bottom.
    @discardableResult public func add(_ row: RowRef) -> EditResult { apply(.add(row)) }
    /// D10: minutes to wait for a higher row, 0 to 1,440.
    @discardableResult public func setWait(_ minutes: Int) -> EditResult { apply(.setWait(minutes)) }
    /// D25: the custom prompt; nil is the default.
    @discardableResult public func setPrompt(_ text: String?) -> EditResult { apply(.setPrompt(text)) }
    @discardableResult public func resetPrompt() -> EditResult { apply(.setPrompt(nil)) }

    private func apply(_ op: ModelList.Edit) -> EditResult {
        refresh()
        guard canEdit, let selfID = store.deviceRecordID else { return .notNow }
        let state = syncState
        let now = clock.now
        // This device is running, so for the edit its own `activeAt` is now (D28 never trims its marks for their age),
        // whatever its stored row says; `effective` itself never holds the clock (`build()`).
        var list = effective
        if let i = list.devices.firstIndex(where: { $0.id == selfID }) {
            list.devices[i].activeAt = max(list.devices[i].activeAt, now)
        }
        switch ModelList.edit(list, op, selfID: selfID, now: now) {
        case .failure:
            return .listFull
        case .success(let choices):
            guard let data = ModelRowCodec.encode(choices) else { return .listFull }
            // With sync on, the copy is the account's. With sync off or paused it keeps the account it belonged to (none
            // for a copy that never synced): a copy adopted from one Apple Account and edited while paused for a switch
            // must never be published to the next account as a copy of no account (D29).
            let account = state.syncOn ? state.account : (try? store.deviceRow(selfID))?.choicesAccount
            guard heartbeat.setChoices(data, account: account) else { return .notNow }
            refresh()
            return .saved
        }
    }
}
