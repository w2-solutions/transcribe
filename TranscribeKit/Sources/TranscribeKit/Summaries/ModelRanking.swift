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
    /// The id of the winning summary instructions (`SummaryPrompts.promptID`; nil for the default). Stored, and set only
    /// when it changes: a change of the instructions alone moves neither `listStamp` nor the marks, and the summary
    /// jobs must hear it to retry what was declined under the old ones.
    public private(set) var promptStamp: String?
    /// `canEdit` as the last `refresh()` read it, observed by Settings (the sync state itself is not observable): whoever
    /// learns that it may have changed (a sync round, the switch) calls `refresh()`.
    public private(set) var editable = false
    /// `syncOn` as the last `refresh()` read it, observed by Settings for the sync-off note (D7).
    public private(set) var listsOtherDevices = false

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
        if next != effective {
            if next.marks != effective.marks { marksRevision += 1 }
            if next.listStamp != listStamp { listStamp = next.listStamp }
            effective = next
            let prompt = SummaryPrompts.promptID(next.promptText)
            if prompt != promptStamp { promptStamp = prompt }
            chooseOffered()
            chooseHosted()
        }
        let state = syncState
        if editable != canEdit { editable = canEdit }
        if listsOtherDevices != state.syncOn { listsOtherDevices = state.syncOn }
        pinFirstWhenFound()
        joinGroups()
    }

    /// Set while `joinGroups` writes, so the refreshes its edit makes don't start another.
    @ObservationIgnored private var joining = false

    /// A Claude model in the list is one row for all the user's devices (`ModelList.groupKey`), so a device that joins
    /// later (signed in after Claude was added, or with sync turned on since) gets its own row of it, in the group's
    /// place: the key syncs through the iCloud Keychain, so it can run it too. Only for a model the list holds on another
    /// device that this device has no row of and never removed (a gone mark of its own is left alone), only where this
    /// build has Claude, and only once the list can be edited (D3a). The user's pin (`pinFirstWhenFound`) is kept.
    private func joinGroups() {
        guard !joining, providers.hosted != nil, canEdit else { return }
        let selfID = selfID
        let own = Set(effective.rows.filter(\.isThisDevice).map(\.ref.key))
        var keys: [ModelKey] = []
        for row in effective.rows where !row.isThisDevice && row.explicit {
            guard let g = ModelList.groupKey(row.ref.key), !own.contains(g), !keys.contains(g),
                  effective.marks[RowRef(device: selfID, key: g).string]?.gone != true else { continue }
            keys.append(g)
        }
        guard !keys.isEmpty else { return }
        joining = true
        defer { joining = false }
        for key in keys {
            guard apply(.add(RowRef(device: selfID, key: key))) == .saved else { return }
        }
    }

    /// D21: the offered models (`mlx_lm.server`) this device's list holds, because the user added them, are rows of the
    /// local source from then on; one the user removed again goes back to being offered. Setting the same set again
    /// changes nothing, so the source's change (which rebuilds the list) comes only when the set changes.
    private func chooseOffered() {
        guard let local = providers.local else { return }
        let chosen = Set(effective.rows.filter { row in
            guard row.isThisDevice, row.explicit, case .local(let server, _) = row.ref.key else { return false }
            return server == .mlx
        }.map(\.ref.key))
        if local.chosenOffered != chosen { local.chosenOffered = chosen }
    }

    /// Claude's models this device's list holds (`claude-summaries.md`): the rows the user added with Add Model, one
    /// per device, are rows of the hosted source on this device. A row removed again leaves the set.
    private func chooseHosted() {
        guard let hosted = providers.hosted else { return }
        let chosen = Set(effective.rows.filter { row in
            row.isThisDevice && row.explicit && ClaudeModels.isClaude(row.ref.key)
        }.map(\.ref.key))
        if hosted.chosen != chosen { hosted.chosen = chosen }
    }

    /// Milestone 1's chosen model (`settings.pinFirstWhenFound`, `ModelSettingsMigration`) goes to the top of the list
    /// the first time this device reports it, once, and is then forgotten. It is forgotten without a move when the
    /// user edits the list first, or once `pinFirstUntil` has passed. A row the user removed is never brought back
    /// for it. While the list can't be edited yet (D3a), it waits.
    private func pinFirstWhenFound() {
        guard let model = settings.pinFirstWhenFound else { return }
        if let until = settings.pinFirstUntil, clock.now >= until {
            forgetPin()
            return
        }
        guard let row = effective.rows.first(where: { row in
            guard row.isThisDevice, case .local = row.ref.key else { return false }
            return row.ref.key.model == model
        }), canEdit else { return }
        // Forgotten before the move, so the refreshes the move makes never pin again; kept if the move must wait.
        let until = settings.pinFirstUntil
        forgetPin()
        if apply(.moveToTop(row.ref)) == .notNow {
            settings.pinFirstWhenFound = model
            settings.pinFirstUntil = until
        }
    }

    private func forgetPin() {
        guard settings.pinFirstWhenFound != nil || settings.pinFirstUntil != nil else { return }
        settings.pinFirstWhenFound = nil
        settings.pinFirstUntil = nil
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
        /// The keys of the last live report, to see which left.
        var live: Set<String> = []
        /// Keys that left this device's rows in this run and came back, with when: the stored report may still hold
        /// their old times until the reporter's next write, and those are not read.
        var returned: [String: Int64] = [:]
        /// Keys that left and have not come back yet.
        var left: Set<String> = []
    }

    /// This device's report with its live rows: `f` and `rs` kept from the stored report for the same key; for a row
    /// it lacks, first reported (or ready since) the first time this device saw it so, kept in `stamps`. A key that
    /// left the rows and came back in this run is new: its times are those of its return (as the reporter's, which
    /// forgets a key that leaves), so it lands at the bottom as after a relaunch. `away`, `name` and `job` stay as
    /// stored.
    nonisolated static func liveReport(_ rows: [ModelReporter.OwnRow], stored: DeviceReport?, auto: Bool,
                                       now: Date, stamps: inout OwnStamps) -> DeviceReport {
        let nowS = Int64(now.timeIntervalSince1970.rounded(.down))
        var before: [String: DeviceReport.Row] = [:]
        for r in stored?.rows ?? [] where before[ModelKey(r.k).raw] == nil { before[ModelKey(r.k).raw] = r }
        let liveKeys = Set(rows.filter(\.key.isReportable).map(\.key.raw))
        for k in stamps.live.subtracting(liveKeys) {
            stamps.firstReported[k] = nil
            stamps.readySince[k] = nil
            stamps.returned[k] = nil
            stamps.left.insert(k)
        }
        stamps.live = liveKeys
        var seen = Set<String>()
        var out: [DeviceReport.Row] = []
        for row in rows where row.key.isReportable && seen.insert(row.key.raw).inserted {
            let k = row.key.raw
            if stamps.left.remove(k) != nil { stamps.returned[k] = nowS }
            // Stored times from before the key left are not read.
            let old = before[k].flatMap { r in stamps.returned[k].map { r.f >= $0 ? r : nil } ?? r }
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

    /// The custom prompt, cleaned (`SummaryPrompts.customGuidance`: a text from another device or a newer build is
    /// cleaned before use too), nil for the default (D25). What the summary jobs copy into each job at its start.
    public var promptText: String? { SummaryPrompts.customGuidance(effective.promptText) }
    /// The summary instructions are the user's own, not the default ("Custom" in Settings).
    public var promptIsCustom: Bool { promptText != nil }
    /// What the instructions editor starts with: the custom text, else the default text.
    public var promptEditorText: String { promptText ?? SummaryPrompts.defaultGuidance }
    public var waitMinutes: Int { effective.waitMinutes }

    /// The first of this device's rows that is ready and has a provider: what Summarise by hand and a new chat use.
    public func firstReadyOwn() -> RowRef? {
        effective.rows.first { row in
            row.isThisDevice && row.ref.key.isChoosable && row.status == .ready
                && providers.provider(for: row.ref.key) != nil
        }?.ref
    }

    /// This device's rows that are ready and have a provider, in list order, with the name the list shows for each
    /// model: what Sort Into Spaces tries, the first one first and the next when one fails (`spaces.md` "Sort into
    /// spaces", Liam 2026-12-18: "the model selected for summaries in the same priority order"). A model not in the
    /// list is never used.
    public func readyOwnInOrder() -> [(ref: RowRef, provider: any LanguageProviding, name: String)] {
        effective.rows.compactMap { row in
            guard row.isThisDevice, row.ref.key.isChoosable, row.status == .ready,
                  let provider = providers.provider(for: row.ref.key) else { return nil }
            return (row.ref, provider, row.displayModel)
        }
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

    /// What a new chat pins (D18): the first ready row of this device (`chatProvider()`); with none ready, Apple's row
    /// while it is in the list, whose provider says why it can't run; on a device that can't run Apple's model at all
    /// (it has no Apple row), no row and Apple's provider, which is never available and says so ("Chat isn't available
    /// on this iPhone: it needs Apple Intelligence."); with Apple's row removed too, no row and a provider that is never
    /// available, so a model not in the list is never used.
    public func chatPick() -> (row: RowRef?, provider: any LanguageProviding) {
        if let (ref, provider) = chatProvider() { return (ref, provider) }
        if hasOwnAppleRow { return (RowRef(device: selfID, key: .apple), providers.onDevice) }
        if providers.onDevice.availability() == .unavailable(.deviceNotEligible) { return (nil, providers.onDevice) }
        return (nil, RemoteAPIProvider())
    }

    /// `row` is in this device's list and ready now.
    public func isReady(_ row: RowRef) -> Bool {
        effective.rows.contains { $0.ref == row && $0.status == .ready }
    }

    /// `row` was removed from the list (its winning mark is `gone`, D6).
    public func isRemoved(_ row: RowRef) -> Bool {
        effective.marks[row.string]?.gone == true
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

    // MARK: Settings

    /// What Settings → Summaries shows (`ModelListPresentation`), from the list as last built and this Mac's servers
    /// and their apps (`opener`: none on the iPhone and in a Release fake run). Whether edits can be made and whether
    /// sync is on are read from the observed mirrors (`editable`, `listsOtherDevices`), never from the sync state
    /// itself, which is not observable: a view that builds this hears a change of either at the `refresh()` that
    /// makes it, even when the list itself did not change (the first fetch ending, sync turned on or off).
    public func presentation(opener: (any ServerAppOpening)?, locale: Locale = .current) -> ModelListPresentation {
        let platform = DevicePlatform(channel: store.localChannel) ?? providers.platform
        var inputs = ModelListPresentation.Inputs(list: effective, selfID: selfID, platform: platform, labels: labels(),
                                                  syncOn: listsOtherDevices, canEdit: editable, now: clock.now)
        inputs.locale = locale
        inputs.appleIneligible = providers.onDevice.availability() == .unavailable(.deviceNotEligible)
        if let local = providers.local {
            inputs.offered = local.offered
            for row in effective.rows where row.isThisDevice {
                if let kind = local.serverKind(of: row.ref.key) { inputs.serverKinds[row.ref.key] = kind }
            }
        }
        for row in effective.rows where row.isThisDevice && row.status == .unavailable {
            if case .unavailable(let reason)? = providers.provider(for: row.ref.key)?.availability() {
                inputs.ownReasons[row.ref.key] = reason
            }
        }
        if let opener, platform == .mac {
            for kind in ModelListPresentation.openableApps {
                if opener.isInstalled(kind) { inputs.installedApps.insert(kind) }
                if opener.isRunning(kind) { inputs.runningApps.insert(kind) }
                inputs.answers[kind] = settings.serverAppAnswer(kind)
            }
        }
        inputs.takesAddresses = (providers.local as? any LocalServerAddressBook) != nil
        if let hosted = providers.hosted {
            inputs.claudeKey = hosted.keyState
            inputs.claudeKeyHint = hosted.keyHint
            inputs.claudeOffered = hosted.offered
        }
        return ModelListPresentation.make(inputs)
    }

    /// This device's rows in the list are Apple's model alone: chat gives Apple Intelligence's own reasons when it
    /// can't run (`SummaryCopy.chatUnavailable(_:onlyApple:)`). With no rows of its own, only on a device that can't
    /// run Apple's model (it never has an Apple row, so "it needs Apple Intelligence" is the reason); a device whose
    /// rows were all removed is pointed at the list instead ("Chat needs a model that's ready on this Mac…").
    public var ownRowsAreOnlyApple: Bool {
        let own = effective.rows.filter(\.isThisDevice)
        guard !own.isEmpty else { return providers.onDevice.availability() == .unavailable(.deviceNotEligible) }
        return own.allSatisfy { $0.ref.key == .apple }
    }

    // MARK: Editing

    @discardableResult public func moveToTop(_ row: RowRef) -> EditResult { userEdit(.moveToTop(row)) }
    @discardableResult public func moveUp(_ row: RowRef) -> EditResult { userEdit(.moveUp(row)) }
    @discardableResult public func moveDown(_ row: RowRef) -> EditResult { userEdit(.moveDown(row)) }
    /// The iPhone's drag in Edit (`.onMove`): the row to its new 0-based place among the visible places (a Claude
    /// model's rows are one place, `ModelList.places`), in one write. Every move takes a group's rows together.
    @discardableResult public func move(_ row: RowRef, to place: Int) -> EditResult { userEdit(.move(row, to: place)) }
    /// D6: the row is hidden on every device and never comes back by itself. A Claude model's row goes from every
    /// device at once.
    @discardableResult public func remove(_ row: RowRef) -> EditResult { userEdit(.remove(row)) }
    /// Add Model: brings a removed (or offered) row back, at the bottom.
    @discardableResult public func add(_ row: RowRef) -> EditResult { userEdit(.add(row)) }
    /// Add Model → Claude: the model as a row of every device the list counts, this one first, at the bottom, shown as
    /// one row "on all your devices" (`ModelList.groupKey`; a device that joins later is added by `joinGroups`)
    /// (`claude-summaries.md`: the key syncs through the iCloud Keychain, so each device can run it). A device without
    /// the key yet shows its row as waiting for it. Stops at the first edit that is not saved.
    @discardableResult public func addClaude(model: String) -> EditResult {
        refresh()
        let key = ClaudeModels.key(model)
        let selfID = selfID
        let others = effective.devices.map(\.id).filter { $0 != selfID }
        var result = EditResult.notNow
        for device in [selfID] + others {
            let ref = RowRef(device: device, key: key)
            if effective.rows.contains(where: { $0.ref == ref && $0.explicit }) { continue }
            result = userEdit(.add(ref))
            if result != .saved { return result }
        }
        return result == .notNow && effective.rows.contains { $0.ref.key == key } ? .saved : result
    }
    /// D10: minutes to wait for a higher row, 0 to 1,440.
    @discardableResult public func setWait(_ minutes: Int) -> EditResult { userEdit(.setWait(minutes)) }
    /// D25: the custom prompt, cleaned (control characters removed, trimmed, within the limits); nil, an empty text or
    /// the default text stores the default (nil). Waits like any edit while the list loads (`canEdit`, D3a).
    @discardableResult public func setPrompt(_ text: String?) -> EditResult { apply(.setPrompt(text)) }
    /// Reset to Default: the default prompt (nil) on every device.
    @discardableResult public func resetPrompt() -> EditResult { apply(.setPrompt(nil)) }

    /// An edit of the list by the user: once one is saved, milestone 1's pin is forgotten (the user chose the order).
    private func userEdit(_ op: ModelList.Edit) -> EditResult {
        let result = apply(op)
        if result == .saved { forgetPin() }
        return result
    }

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
