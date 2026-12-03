import Foundation
import SwiftData
import TranscribeCore

/// Each recording's current summary inputs hash, kept in memory (`summaries-engine.md` "Staleness, by hashing").
///
/// A hash is computed once per launch unless a save touches the recording. Only cheap stored values are read on the
/// main actor (`SummaryInputs.source`); the transcript's JSON is decoded, the lines rendered and the hash computed off
/// it. A `ModelContext.didSave` observer marks every recording a save touched (a `Recording`, a `RecordingSpeaker`, or
/// a `VoiceProfile` through its speakers) and hashes them again 2 s after the last such save, coalesced. When the new
/// hash differs from the old one it stamps an input change with its origin: remote when sync was applying what came
/// from iCloud at every save in the window (`SyncCoordinator.isApplyingRemote`), else local. With no old hash yet (no
/// pass has hashed the recording this run) the stored summary's `by.inputs` stands in for it, when that summary was
/// made from this build's rendering, so a remote rename seen before the first pass still waits 10 minutes. Only a
/// real input change counts, so a summary arriving (or written here) never triggers a remake, and a new recording (no
/// old hash, no summary) is no change. A recording waiting to be hashed again is "dirty": the jobs leave it alone
/// until then. Recomputes run one at a time: a batch whose wait ends while another is hashing waits for it, then takes
/// what is dirty, so a later save's hash is always written last and a recording stays dirty until the batch that read
/// its newest values has ended.
@MainActor
final class SummaryHashCache {
    /// What the jobs read per recording.
    struct Entry: Sendable, Equatable {
        var hash: String
        /// Words in the inputs (`SummaryInput.wordCount`), for eligibility.
        var words: Int
    }

    private(set) var entries: [UUID: Entry] = [:]
    /// The last input change seen this run, per recording.
    private(set) var changes: [UUID: SummaryPlanner.InputChange] = [:]
    /// Recordings a save touched, waiting to be hashed again, with the origin of their saves (local wins).
    private var dirty: [UUID: SummaryPlanner.InputChange.Origin] = [:]
    /// Recordings being hashed again now.
    private var recomputing: Set<UUID> = []
    private var recomputeTask: Task<Void, Never>?
    private var recomputeID = 0
    /// The batch hashing now, if any (one at a time).
    private var batchTask: Task<Void, Never>?
    private var observer: (any NSObjectProtocol)?

    /// The wait after the last save before hashing again (tests set zero).
    var delay: Duration = SummaryPolicy.hashRecomputeDelay
    /// Whether a save happening now applies what came from iCloud.
    var isRemote: @MainActor () -> Bool = { false }
    /// Called after a recompute (the jobs pump).
    var onRecomputed: @MainActor () -> Void = {}
    /// Tests: runs off the main actor before each hashing (a recompute's or `ensure`'s), with the recordings it hashes.
    var beforeHashing: (@Sendable ([UUID]) async -> Void)?

    let store: LibraryStore
    let clock: AppClock

    init(store: LibraryStore, clock: AppClock) {
        self.store = store
        self.clock = clock
    }

    func startObserving() {
        guard observer == nil else { return }
        let key = ModelContext.NotificationKey.self
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: store.context,
                                                          queue: nil) { [weak self] note in
            let info = note.userInfo ?? [:]
            let changed = (info[key.insertedIdentifiers.rawValue] as? [PersistentIdentifier] ?? [])
                + (info[key.updatedIdentifiers.rawValue] as? [PersistentIdentifier] ?? [])
            let work: @MainActor @Sendable () -> Void = { self?.saved(changed) }
            if Thread.isMainThread { MainActor.assumeIsolated { work() } } else { Task { @MainActor in work() } }
        }
    }

    func stopObserving() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        recomputeTask?.cancel()
        recomputeTask = nil
    }

    func entry(_ id: UUID) -> Entry? { entries[id] }
    func change(_ id: UUID) -> SummaryPlanner.InputChange? { changes[id] }
    func isDirty(_ id: UUID) -> Bool { dirty[id] != nil || recomputing.contains(id) }

    /// The entry of a recording, computed now on the main actor when it is missing (a view asking about one
    /// recording). Never stamps a change.
    func entryNow(_ r: Recording) -> Entry {
        if let e = entries[r.id] { return e }
        let input = SummaryInputs.make(r)
        let e = Entry(hash: input.hash, words: input.wordCount)
        if !isDirty(r.id) { entries[r.id] = e }
        return e
    }

    /// Fills the missing entries of these recordings (not the dirty ones): their stored values read here, the inputs
    /// decoded, rendered and hashed off the main actor. Never stamps a change.
    func ensure(_ recordings: [Recording]) async {
        let missing = recordings.filter { entries[$0.id] == nil && !isDirty($0.id) }
        guard !missing.isEmpty else { return }
        let sources = missing.map { ($0.id, SummaryInputs.source($0)) }
        let computed = await Self.hash(sources, before: beforeHashing)
        for (id, e) in computed where entries[id] == nil && !isDirty(id) { entries[id] = e }
    }

    /// Forgets everything (a relaunch forgets it too).
    func forget(_ id: UUID) {
        entries[id] = nil
        changes[id] = nil
        dirty[id] = nil
    }

    /// Tests: hashes what is dirty now, without the wait, and returns once every recompute has ended.
    func settle() async {
        if !dirty.isEmpty {
            recomputeTask?.cancel()
            recomputeTask = nil
            await recompute()
        }
        while true {
            if let task = recomputeTask {
                await task.value
            } else if let task = batchTask {
                await task.value
            } else {
                return
            }
        }
    }

    // MARK: Saves

    private func saved(_ changed: [PersistentIdentifier]) {
        var ids: Set<UUID> = []
        for pid in changed {
            switch store.context.model(for: pid) {
            case let r as Recording: ids.insert(r.id)
            case let s as RecordingSpeaker: if let id = s.recording?.id { ids.insert(id) }
            case let p as VoiceProfile: for s in p.speakers { if let id = s.recording?.id { ids.insert(id) } }
            default: break
            }
        }
        guard !ids.isEmpty else { return }
        let origin: SummaryPlanner.InputChange.Origin = isRemote() ? .remote : .local
        for id in ids {
            dirty[id] = dirty[id] == .local ? .local : origin
        }
        schedule()
    }

    /// Hashes the dirty recordings again `delay` after the last save that touched one.
    private func schedule() {
        recomputeTask?.cancel()
        recomputeID += 1
        let id = recomputeID, delay = self.delay
        recomputeTask = Task { [weak self] in
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            await self.recompute()
            if self.recomputeID == id { self.recomputeTask = nil }
        }
    }

    /// Hashes what is dirty now, after the batch in flight (if any) has ended: batches never overlap, so an older
    /// batch can never write its out-of-date hash (or stamp a change) after a newer one, and a recording saved again
    /// during a batch stays dirty until a batch that read its new values has ended.
    private func recompute() async {
        // Each batch clears `batchTask` itself before it ends, so a waiter woken here finds it nil or a newer batch.
        while let previous = batchTask { await previous.value }
        let task = Task { @MainActor [weak self] in
            await self?.recomputeBatch()
            self?.batchTask = nil
        }
        batchTask = task
        await task.value
    }

    private func recomputeBatch() async {
        let batch = dirty
        guard !batch.isEmpty else { return }
        dirty = [:]
        recomputing.formUnion(batch.keys)
        var sources: [(UUID, SummaryInputs.Source)] = []
        // The stored summary's `by.inputs`, when it was made from this build's rendering: the old hash when none is
        // cached yet.
        var summarised: [UUID: String] = [:]
        for id in batch.keys {
            guard let r = try? store.recording(id) else {
                entries[id] = nil
                changes[id] = nil
                continue
            }
            sources.append((id, SummaryInputs.source(r)))
            if let s = r.storedSummary.summary, s.by.inputsVersion == SummaryInput.version {
                summarised[id] = s.by.inputs
            }
        }
        let computed = await Self.hash(sources, before: beforeHashing)
        let now = clock.now
        for (id, e) in computed {
            if let origin = batch[id], let old = entries[id]?.hash ?? summarised[id], old != e.hash {
                changes[id] = SummaryPlanner.InputChange(origin: origin, at: now)
            }
            entries[id] = e
        }
        recomputing.subtract(batch.keys)
        onRecomputed()
    }

    /// The inputs of these sources decoded and rendered, and their hashes and word counts, all off the main actor.
    private static func hash(_ sources: [(UUID, SummaryInputs.Source)],
                             before: (@Sendable ([UUID]) async -> Void)?) async -> [(UUID, Entry)] {
        await Task.detached {
            await before?(sources.map(\.0))
            return sources.map { id, source in
                let input = SummaryInputs.make(source)
                return (id, Entry(hash: input.hash, words: input.wordCount))
            }
        }.value
    }
}
