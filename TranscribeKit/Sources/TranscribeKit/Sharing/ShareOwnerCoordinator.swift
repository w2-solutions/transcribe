import Foundation
import Observation
import os
import SwiftData
import TranscribeCore

/// Why a person's removals are held (`ShareOwnerCoordinator.heldCauses`): the brake held removals this device's user
/// made, nobody here made them (another device, an older build, or a change made here while sync was off), or both.
public enum ShareHeldCause: Sendable, Equatable {
    case brake, notHere, both
}

/// The owner's side of sharing (`sharing.md` "Decisions: the owner"): keeps each person's share zone equal to the
/// share projection, from every owner device at once, safely. Owned by `SyncCoordinator` as `sharing` (the `audio`
/// pattern); it runs only while `Library` sync runs, since people and rules converge only through it.
///
/// One pass at a time (`pump()`), started by a settled sync round, an audio file landing, an invite's outcome, a
/// confirmed removal, or Sync Now. A pass captures `epoch` and, after every `await`, goes on only while the epoch is
/// unchanged and the gates hold (`alive`): sync running, not paused, both catch-ups done, a non-empty install id. It
/// starts with `SyncCoordinator.refreshForSharing()` and goes on only if that fetch went through and sync is settled.
///
/// Its memory (local intent, removal timers, held and kept removals, backoff) is forgotten at relaunch; the zone caches
/// (`OwnedZone`, `OwnedCopy`) live in `Sharing.store`.
@MainActor @Observable
public final class ShareOwnerCoordinator {
    /// Bumps when something the owner's UI reads changes (held removals, a quota pause, a zone's participants, and
    /// the people, rules, tags or ready recordings the index reads, wherever the change came from: `refreshShareCounts`).
    public internal(set) var revision = 0
    /// Removals waiting for the owner to confirm, by person: the recordings whose copies would go (`confirmRemovals`,
    /// `keepRemovals`).
    public internal(set) var heldRemovals: [UUID: Set<UUID>] = [:]
    /// Why each person's removals are held, for the prompt's words (final review: the brake held the owner's own
    /// removals, and the prompt said another device made them).
    public internal(set) var heldCauses: [UUID: ShareHeldCause] = [:]
    /// How many people get at least one ready recording (`SharingIndex.peopleSharedWith`), for the privacy wording
    /// (`DeviceCopy.sharingPeople`). Recounted after local changes, settled rounds and the owner's own actions
    /// (`refreshShareCounts`).
    public internal(set) var peopleSharedWithCount = 0
    /// Someone gets a ready recording at the audio level (`SharingIndex.sharesAudio`), so its audio is kept in iCloud
    /// (once) even with Sync audio off: the privacy wording says so (`DeviceCopy.sharesAudio`). Recounted with the
    /// people.
    public internal(set) var sharesAudio = false

    /// This install's id (the `writer` and the empty-install gate). Defaults to the library's device identity.
    @ObservationIgnored public var installID: @MainActor () -> String
    /// Waits before a pass after a retryable failure, one per failure in a row; the last repeats.
    @ObservationIgnored public var retryDelays: [Duration] = [.seconds(3), .seconds(15), .seconds(60), .seconds(300)]

    /// Participants are read again at most this often (and at once after the system sharing UI closed, whatever it
    /// reported, after the engine saw the zone change while nobody had accepted, or when asked).
    static let participantsInterval: TimeInterval = 600
    /// How often they are read instead while nobody has accepted the person's share yet (nobody but the owner on it, or
    /// only a pending invitee), within `inviteWatchWindow` of this device's last invitation for the person. The system
    /// sharing UI does not reliably report a save (first real use, 2026-12-05: the iPhone reported none and the Mac an
    /// error, though the person was added), and a person can be added after it closed, so copies must not wait for
    /// `participantsInterval`; a quick read also turns "Invited" into "Accepted" soon after the invitee accepts. Passes
    /// run with every settled sync round, so in front (the iPhone's 60 s check; the Mac's runs whenever sync runs) the
    /// read comes within about a minute.
    static let participantsIntervalWhileWaiting: TimeInterval = 30
    /// How long after this device's last invitation for a person (`prepareInvite`, `inviteFinished`) the shorter
    /// interval may apply: bounded, so a share nobody is ever added to is not read every minute for good.
    static let inviteWatchWindow: TimeInterval = 3600
    /// A removal this device's user did not cause waits this long before it is checked again (then held).
    static let remoteRemovalWait: TimeInterval = 600
    /// The sweep runs at most this often, and never deletes a zone younger than `sweepMinimumAge`.
    static let sweepInterval: TimeInterval = 86_400
    static let sweepMinimumAge: TimeInterval = 86_400
    /// Contested writes of one record per launch toward one target, after which it is left alone (`share copy
    /// contested`). A new target (an edit here) starts the count again (`contestedTargets`).
    static let contestedCap = 2
    /// Records per write request (a `var` so tests can split small zones).
    @ObservationIgnored var requestLimit = 200
    /// The mass brake: more than this many recordings' copies removed in one pass, and over this share of the
    /// zone's copies, are held for the owner.
    static let brakeMinimum = 25
    static let brakeFraction = 0.5

    @ObservationIgnored let store: LibraryStore
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let clock: AppClock
    @ObservationIgnored let dependencies: ShareDependencies
    @ObservationIgnored weak var sync: SyncCoordinator?
    @ObservationIgnored let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "sharing")

    var sharingStore: SharingStore { dependencies.store }
    var transport: any ShareTransport { dependencies.transport }
    var paths: AppPaths { store.paths }

    // MARK: Memory (forgotten at relaunch)

    @ObservationIgnored var epoch = 0
    /// Remove iCloud Copy is under way: no pass starts.
    @ObservationIgnored var removing = false
    @ObservationIgnored var passTask: Task<Void, Never>?
    @ObservationIgnored var rerun = false
    /// The pass's own refreshes are in flight: the round ends they cause start no pass.
    @ObservationIgnored var ownRefreshes = 0
    /// Recordings and tags this device's user touched since the last pass (`noteLocalChanges`): their removals go at
    /// once; every other removal waits and is then held.
    @ObservationIgnored var intentRecordings: Set<UUID> = []
    @ObservationIgnored var intentTags: Set<UUID> = []
    /// Every rule's target as last seen, so a rule deleted here still names what it shared.
    @ObservationIgnored var ruleTargets: [UUID: ShareTarget] = [:]
    /// When a removal this device's user did not cause was first due, by `zone|record name`.
    @ObservationIgnored var removalDueSince: [String: Date] = [:]
    /// Removals held for the owner, confirmed, and kept, by person (record names).
    @ObservationIgnored var held: [UUID: Set<ShareRecordName>] = [:] { didSet { publishHeld() } }
    /// The held removals this device's user caused, held by the brake (a subset of `held`; set before it).
    @ObservationIgnored var heldByBrake: [UUID: Set<ShareRecordName>] = [:]
    @ObservationIgnored var confirmed: [UUID: Set<ShareRecordName>] = [:]
    @ObservationIgnored var kept: [UUID: Set<ShareRecordName>] = [:]
    /// Removals this device's user caused while some of the person's removals were held: they wait for the owner's
    /// answer about the held ones, then go as the user's own. They never join the held set, so the prompt never
    /// blames another device for them and Keep Sharing never keeps them (final review).
    @ObservationIgnored var waitingLocal: [UUID: Set<ShareRecordName>] = [:]
    /// People whose participants are read at the next pass whatever their age.
    @ObservationIgnored var participantsDue: Set<UUID> = []
    /// When this device last opened or closed the system sharing UI for each person (`participantsReadInterval`).
    @ObservationIgnored var lastInviteAt: [UUID: Date] = [:]
    /// Shared audio (`ShareOwnerCoordinator+Audio.swift`), in memory only, for `audioMemoryScope`: never stored, never
    /// logged. The zones whose share was read this launch, and the identity each read gave (nil: nobody to trust).
    @ObservationIgnored var identityRead: Set<String> = []
    /// The zones whose share was read in the pass under way: an add, or a removal of someone not leaving, rests only
    /// on these (another owner device may have seen an acceptance or a removal since an earlier read).
    @ObservationIgnored var identityFresh: Set<String> = []
    @ObservationIgnored var zoneIdentities: [String: ShareParticipantIdentity?] = [:]
    /// The `Audio` zone's record-level shares as last read (nil: not read this launch) and the feed's token.
    @ObservationIgnored var audioShares: [UUID: AudioShareState]?
    @ObservationIgnored var audioSharesToken: ShareChangeToken?
    /// Shares at CloudKit's participant limit this launch: nobody more is added (`audio share full`).
    @ObservationIgnored var audioShareFull: Set<UUID> = []
    @ObservationIgnored var audioMemoryScope: SharingScope?
    @ObservationIgnored var retryAttempt = 0
    @ObservationIgnored var retryTask: Task<Void, Never>?
    /// Records left out of a write as too large even alone, by `zone|record name`, with the content hash that was too
    /// large: not sent again this launch until their content changes.
    @ObservationIgnored var tooLarge: [String: String] = [:]
    /// The target each record's contested count was counted toward, by `account|environment|zone|record name`: the
    /// content hash of a contested write, or `contestedRemoval`. The cap stops two devices bouncing one record
    /// between two targets, not ordinary edits taking turns on two owner devices, so a new target (a level drop, a
    /// rename, a new summary) starts the count again (final review).
    @ObservationIgnored var contestedTargets: [String: String] = [:]
    static let contestedRemoval = "removal"
    /// Passes that went past the refresh (tests).
    @ObservationIgnored var passCount = 0
    /// The index as `refreshShareCounts` last read it: a different one bumps `revision`, so the views redraw after a
    /// person, rule, tag or ready recording changed here, on another device or in another window.
    @ObservationIgnored var lastIndex: SharingIndex?
    /// The index the lists draw from (`index()`), with the `revision` it was read at; read again after `revision`
    /// moves or the library saved (`librarySaved`), so a redraw with nothing changed reads nothing.
    @ObservationIgnored var cachedIndex: (revision: Int, index: SharingIndex?)?
    @ObservationIgnored let librarySaved: ContextSaveFlag
    /// Full index reads (tests: a redraw with nothing changed reads none).
    @ObservationIgnored var indexReads = 0

    init(store: LibraryStore, settings: AppSettings, clock: AppClock, dependencies: ShareDependencies,
         sync: SyncCoordinator) {
        self.store = store
        self.settings = settings
        self.clock = clock
        self.dependencies = dependencies
        self.sync = sync
        let identity = store.deviceIdentity
        self.installID = { identity.installID() }
        self.librarySaved = ContextSaveFlag(context: store.context)
        refreshShareCounts()
    }

    // MARK: Gates

    /// The pass may run: sync on, running, not crashed or paused; both catch-ups done (no input is unknown); a
    /// non-empty install id; no Remove iCloud Copy under way.
    var gatesOpen: Bool {
        guard !removing, let sync, sync.audioMayRun else { return false }
        let done = SyncCoordinator.accountRow(store.context, create: false)?.catchUpsDone ?? []
        guard done.contains(SyncCoordinator.CatchUp.recordingFields), done.contains(SyncCoordinator.CatchUp.sharing)
        else { return false }
        return !installID().isEmpty
    }

    /// The pass that started at `e` may go on.
    func alive(_ e: Int) -> Bool { e == epoch && gatesOpen }

    /// The (account, environment) every row of this pass belongs to: the account this library syncs with.
    var scope: SharingScope? {
        guard let hash = SyncCoordinator.accountRow(store.context, create: false)?.accountHash else { return nil }
        return SharingScope(accountHash: hash, environment: sync?.cloudEnvironment)
    }

    // MARK: Triggers

    /// A sync round ended settled. Round ends caused by the pass's own refresh start nothing (the pass reads what that
    /// refresh brought; else every pass would start the next).
    func roundSettled() {
        refreshShareCounts()
        guard ownRefreshes == 0 else { return }
        pump()
    }

    /// Starts a pass if one may run; while one runs, it runs once more after. A rerun asked for while a pass of an
    /// ended epoch unwinds (after `stop()`) starts a pass of the current one, if the gates are open.
    func pump() {
        guard passTask == nil else { rerun = true; return }
        guard gatesOpen else { return }
        rerun = false
        let e = epoch
        passTask = Task { [weak self] in
            await self?.runPasses(epoch: e)
            guard let self else { return }
            self.passTask = nil
            if self.rerun { self.pump() }
        }
    }

    /// Passes of epoch `e` while one is asked for. A rerun asked for once `e` ended is left for `pump()`.
    private func runPasses(epoch e: Int) async {
        while alive(e) {
            rerun = false
            await pass(epoch: e)
            guard rerun else { return }
        }
    }

    /// Local changes the change detector found (`SyncCoordinator.flushAndEnqueue`): the recordings, tags and rule
    /// targets this device's user touched. Remote changes never reach it.
    func noteLocalChanges(saves: [SyncRecordID], deletes: [SyncRecordID]) {
        let ids = saves + deletes
        guard ids.contains(where: { [.recording, .folder, .shareRule, .sharePerson].contains($0.type) }) else { return }
        refreshShareCounts()
        let current = currentRuleTargets()
        for id in ids {
            switch id.type {
            case .recording: intentRecordings.insert(id.entityID)
            case .folder: intentTags.insert(id.entityID)
            case .shareRule:
                switch current[id.entityID] ?? ruleTargets[id.entityID] {
                case .recording(let r)?: intentRecordings.insert(r)
                case .tag(let t)?: intentTags.insert(t)
                case nil: break
                }
            default: break
            }
        }
        ruleTargets.merge(current) { _, new in new }
    }

    func currentRuleTargets() -> [UUID: ShareTarget] {
        var out: [UUID: ShareTarget] = [:]
        for rule in (try? store.shareRules()) ?? [] { if let t = rule.target { out[rule.id] = t } }
        return out
    }

    /// Sync Now: quota pauses and backoff end, and a pass runs.
    func clearBackoff() {
        retryAttempt = 0
        retryTask?.cancel()
        retryTask = nil
        if let scope {
            for zone in (try? sharingStore.ownedZones(scope)) ?? [] where zone.quotaBlockedUntil != nil {
                try? sharingStore.updateOwnedZone(scope, zoneName: zone.zoneName) { $0.quotaBlockedUntil = nil }
            }
        }
        revision += 1
    }

    /// A pass after a retryable failure, with backoff (3 s, 15 s, 60 s, then every 5 min).
    func scheduleRetry() {
        guard retryTask == nil, let delay = Self.retryDelay(attempt: retryAttempt, delays: retryDelays) else { return }
        retryAttempt += 1
        log.notice("share pass again in \(delay.description, privacy: .public) (attempt \(self.retryAttempt, privacy: .public))")
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.retryTask = nil
            self.pump()
        }
    }

    /// The wait before retry `attempt` (0 first): its own delay, the last one once they run out; nil with none.
    static func retryDelay(attempt: Int, delays: [Duration]) -> Duration? {
        guard let last = delays.last else { return nil }
        return attempt < delays.count ? delays[max(0, attempt)] : last
    }

    // MARK: Lifecycle

    /// Sync stopped (off, paused, crashed, an account change): the pass in flight ends at its next await.
    func stop() {
        epoch += 1
        passTask?.cancel()
        retryTask?.cancel()
        retryTask = nil
    }

    /// `stop()`, then waits for the pass in flight to end.
    func stopAndWait() async {
        let running = passTask
        stop()
        await running?.value
    }

    /// The sync state was cleared (an environment change, an account merge, a removed zone): forget the memory.
    func reset() {
        stop()
        intentRecordings = []
        intentTags = []
        removalDueSince = [:]
        heldByBrake = [:]
        held = [:]
        confirmed = [:]
        kept = [:]
        waitingLocal = [:]
        participantsDue = []
        lastInviteAt = [:]
        forgetAudioMemory()
        retryAttempt = 0
        tooLarge = [:]
        contestedTargets = [:]
        revision += 1
    }

    // MARK: The owner's actions

    /// Invite (and Send Invite Again): the person's zone and its zone-wide share, created when missing, and what the
    /// system sharing UI needs. Needs sync running on the account this library syncs with. A share the owner stopped
    /// in the system UI is made again here, and only here.
    public func prepareInvite(personID: UUID) async throws -> SystemShareHandle? {
        guard let sync, sync.audioMayRun, let scope, await sync.currentAccountMatches() else {
            throw ShareTransportError.noAccount
        }
        _ = try store.person(personID)
        let zone = ShareZoneName.zoneName(personID: personID)
        try await transport.ensureZone(zone)
        let status = try await transport.ensureZoneShare(zone)
        try recordParticipants(scope, zone: zone, status: status)
        lastInviteAt[personID] = clock.now
        log.notice("share \(zone, privacy: .public): invitation prepared")
        return try await transport.systemShareHandle(zone)
    }

    /// What the system sharing UI reported for the person's invitation. Whatever it reported short of Stop Sharing, the
    /// participants are read at the next pass and one runs: the UI can add a person and report no save (the iPhone)
    /// or an error (the Mac), as on the first real use (2026-12-05), and copies go only once someone is on the share.
    public func inviteFinished(personID: UUID, outcome: InviteOutcome) {
        let zone = ShareZoneName.zoneName(personID: personID)
        log.notice("share \(zone, privacy: .public): invitation \(outcome.rawValue, privacy: .public)")
        switch outcome {
        case .saved, .cancelled, .failed:
            // Read the participants at the next pass, also after a relaunch (a pass may not run before it).
            participantsDue.insert(personID)
            lastInviteAt[personID] = clock.now
            if let scope { try? sharingStore.updateOwnedZone(scope, zoneName: zone) { $0.participantsCheckedAt = nil } }
            pump()
        case .stoppedSharing:
            guard let scope else { return }
            try? sharingStore.updateOwnedZone(scope, zoneName: zone) {
                $0.shareExists = false
                $0.participantsData = nil
                $0.problemRaw = nil
                $0.participantsCheckedAt = clock.now
            }
            // Nobody to trust on that zone any more: the next pass takes the person off every audio share (I).
            noteIdentity(scope, zone: zone, status: nil)
            revision += 1
            pump()
        }
    }

    /// The engine saw these zones of the private database change (`SyncEvent.shareZonesChanged`): a person added to
    /// or accepting a share changes its zone. The participants of each share zone nobody has accepted yet (as this
    /// device last saw it) are read at the next pass; the round the fetch ends starts one. Zones with an accepted
    /// participant keep `participantsInterval`, so this device's own writes there cost no extra read.
    func shareZonesChanged(_ zoneNames: [String]) {
        guard let scope else { return }
        for name in zoneNames {
            guard let person = ShareZoneName.personID(zoneName: name) else { continue }
            let row = try? sharingStore.ownedZone(scope, zoneName: name)
            guard (OwnedShareParticipants.read(row?.participantsData)?.accepted ?? 0) == 0 else { continue }
            participantsDue.insert(person)
        }
    }

    /// Reads the person's participants at the next pass, whatever their age, and runs one.
    public func refreshParticipants(personID: UUID) {
        participantsDue.insert(personID)
        pump()
    }

    /// The owner confirmed the person's held removals: they go at the next pass.
    public func confirmRemovals(personID: UUID) {
        heldByBrake[personID] = nil
        guard let names = held.removeValue(forKey: personID) else { return }
        confirmed[personID, default: []].formUnion(names)
        log.notice("share \(ShareZoneName.zoneName(personID: personID), privacy: .public): \(names.count, privacy: .public) held removals confirmed")
        pump()
    }

    /// The owner kept the person's held removals: those copies stay for the rest of this launch.
    public func keepRemovals(personID: UUID) {
        heldByBrake[personID] = nil
        guard let names = held.removeValue(forKey: personID) else { return }
        kept[personID, default: []].formUnion(names)
        log.notice("share \(ShareZoneName.zoneName(personID: personID), privacy: .public): \(names.count, privacy: .public) held removals kept")
    }

    /// Stop Sharing with a person: the person and their rules go (`deletePerson`). With sync on, their zone is
    /// deleted by a pass once the person's delete reached iCloud. With sync off (no pass runs) the zone is deleted
    /// first, directly through the share transport (it needs no `Library` convergence; gone counts as done), and the
    /// person only once that went through: a failure throws and changes nothing, so the owner can try again.
    public func stopSharing(personID: UUID) async throws {
        let zone = ShareZoneName.zoneName(personID: personID)
        guard !settings.syncEnabled else {
            try store.deletePerson(id: personID)
            refreshShareCounts()
            revision += 1
            pump()
            return
        }
        _ = try store.person(personID)
        // The person leaves every audio share before their pointers go with the zone.
        try await removeFromAudioSharesWithSyncOff(zone: zone)
        try await transport.deleteShareZone(zone)
        try store.deletePerson(id: personID)
        refreshShareCounts()
        revision += 1
        if let hash = await transport.accountHash() {
            try? sharingStore.deleteOwnedZone(SharingScope(accountHash: hash, environment: sync?.cloudEnvironment),
                                              zoneName: zone)
        }
        log.notice("share \(zone, privacy: .public): deleted with sync off")
    }

    // MARK: State for views

    /// Reads the index again (ids, stages and tags only: `SharingIndex.read`), counts the people shared with
    /// (`peopleSharedWithCount`, the privacy wording) and bumps `revision` when the index changed, so Settings → Sharing
    /// and the person detail redraw. Runs at init, after a settled round (changes from other devices), after local
    /// changes of people, rules, recordings or tags (`noteLocalChanges`), and after the owner's own actions.
    public func refreshShareCounts() {
        var any = FetchDescriptor<SharePerson>()
        any.fetchLimit = 1
        let next: SharingIndex? = ((try? store.context.fetchCount(any)) ?? 0) == 0 ? nil : try? SharingIndex.read(store)
        let n = next?.peopleSharedWith ?? 0
        if n != peopleSharedWithCount { peopleSharedWithCount = n }
        let audio = next?.sharesAudio ?? false
        if audio != sharesAudio { sharesAudio = audio }
        if next != lastIndex {
            lastIndex = next
            revision += 1
        }
    }

    /// Where the share with a person stands for the person rows ("Not invited", "Invited", "Accepted", "Paused"), from
    /// their zone as this device last saw it (`SharePersonStatus.make`).
    public func personStatus(personID: UUID) -> SharePersonStatus {
        let zone = ownedZone(personID: personID)
        return SharePersonStatus.make(shareExists: zone?.shareExists ?? false,
                                      participants: OwnedShareParticipants.read(zone?.participantsData),
                                      changedOutside: zone?.problem == .changedOutside, syncOn: settings.syncEnabled)
    }

    // MARK: People and rules for views (the library store is not part of `LibraryStoring`)

    /// Who and what is shared (`SharingIndex`), for drawing: the Library lists, the Mac sidebar, the tag picker, the
    /// share sheet and the sharing line call it on every redraw. It is read again only when `revision` moved, the
    /// library saved since the last read (here, from another device or another window), or the library holds unsaved
    /// changes; otherwise the last read is returned. The prompts that decide a removal use `freshIndex()`.
    public func index() -> SharingIndex? {
        let r = revision
        let saved = librarySaved.take()
        if !saved, !store.context.hasChanges, let cached = cachedIndex, cached.revision == r { return cached.index }
        let next = freshIndex()
        cachedIndex = (r, next)
        return next
    }

    /// The index read now, for what decides a removal (the level prompts, the untag question, the delete, tag delete
    /// and merge wording). With no person at all it is empty without reading the recordings. Nil when the read failed.
    public func freshIndex() -> SharingIndex? {
        _ = revision
        indexReads += 1
        var any = FetchDescriptor<SharePerson>()
        any.fetchLimit = 1
        if (try? store.context.fetchCount(any)) == 0 { return SharingIndex(people: [], rules: [], recordings: [], tags: []) }
        return try? SharingIndex.read(store)
    }

    /// How many people Remove iCloud Copy takes something from: those who get a ready recording and were invited (a
    /// zone with a share and someone in it besides the owner, whatever sync is doing now). A person never invited has
    /// nothing in iCloud to lose. Read now, for the dialog.
    public func peopleWithCopiesCount() -> Int {
        guard let index = freshIndex() else { return 0 }
        let shared = Set(index.make().values.flatMap { $0.map(\.personID) })
        return shared.filter { id in
            let zone = ownedZone(personID: id)
            return SharePersonStatus.make(shareExists: zone?.shareExists ?? false,
                                          participants: OwnedShareParticipants.read(zone?.participantsData),
                                          changedOutside: zone?.problem == .changedOutside, syncOn: true) != .notInvited
        }.count
    }

    /// Where the person's copy of a recording stands (the share sheet's status line, the transcript's sharing line):
    /// from the person's status and their zone's records as this device last saw them. `level` is the person's
    /// effective level of the recording (nil: not shared, no state).
    public func copyState(recordingID: UUID, personID: UUID, level: ShareLevel?) -> ShareCopyState? {
        guard level != nil else { return nil }
        let zone = ShareZoneName.zoneName(personID: personID)
        // Two keyed lookups (`xr.` and `xa.`), never the zone's rows: the sheet and the line ask on every redraw.
        func has(_ name: ShareRecordName) -> Bool {
            guard let scope else { return false }
            return (try? sharingStore.hasLiveOwnedCopy(scope, zoneName: zone, recordName: name.name)) ?? false
        }
        return ShareCopyState.make(status: personStatus(personID: personID), quotaPaused: isQuotaPaused(personID: personID),
                                   level: level, hasCopy: has(.recording(recordingID)), hasAudio: has(.audio(recordingID)))
    }

    /// Every person, oldest first.
    public func people() -> [SharePerson] {
        _ = revision
        return (try? store.people()) ?? []
    }

    /// The person, or nil when gone (also when deleted on another device: it reads `revision`).
    public func person(_ id: UUID) -> SharePerson? {
        _ = revision
        return try? store.person(id)
    }

    /// The owner's name a new person sees by default: the name of the voice marked as the user ("Me"), else nil (Add
    /// Person then asks for it).
    public func defaultSenderName() -> String? {
        let me = (try? store.context.fetch(FetchDescriptor<VoiceProfile>()))?.first { $0.isMe }?.name
        return me.flatMap { (try? LibraryStore.validShareName($0)) }
    }

    /// Adds a person (`LibraryStore.createPerson`): throws `StoreError.invalidName` for a name that is empty or over 40
    /// characters.
    @discardableResult
    public func createPerson(label: String, senderName: String) throws -> UUID {
        let id = try store.createPerson(label: label, senderName: senderName)
        refreshShareCounts()
        revision += 1
        return id
    }

    public func setSenderName(personID: UUID, _ name: String) throws {
        try store.setSenderName(personID: personID, name)
        refreshShareCounts()
        revision += 1
    }

    /// Shares `target` with the person at `level`, or stops (nil) (`LibraryStore.setShare`).
    public func setShare(personID: UUID, target: ShareTarget, level: ShareLevel?) throws {
        try store.setShare(personID: personID, target: target, level: level)
        refreshShareCounts()
        revision += 1
    }

    /// Whether the person's zone is paused because its iCloud is full.
    public func isQuotaPaused(personID: UUID) -> Bool {
        (ownedZone(personID: personID)?.quotaBlockedUntil ?? .distantPast) > clock.now
    }

    /// Some share zone is paused for a full iCloud.
    public var isQuotaPaused: Bool {
        _ = revision
        guard let scope else { return false }
        let now = clock.now
        return ((try? sharingStore.ownedZones(scope)) ?? []).contains { ($0.quotaBlockedUntil ?? .distantPast) > now }
    }

    /// The person's zone as this device last saw it (nil before any pass or invitation here).
    public func ownedZone(personID: UUID) -> OwnedZone? {
        _ = revision
        guard let scope else { return nil }
        return try? sharingStore.ownedZone(scope, zoneName: ShareZoneName.zoneName(personID: personID))
    }

    private func publishHeld() {
        var out: [UUID: Set<UUID>] = [:]
        var causes: [UUID: ShareHeldCause] = [:]
        for (person, names) in held where !names.isEmpty {
            out[person] = Set(names.compactMap(\.recordingID))
            let brake = heldByBrake[person]?.intersection(names) ?? []
            causes[person] = brake.isEmpty ? .notHere : brake.count == names.count ? .brake : .both
        }
        if heldRemovals != out { heldRemovals = out }
        if heldCauses != causes { heldCauses = causes }
    }

    // MARK: Tests

    /// Until no pass is left: starts one if it may run and waits until it (and any rerun) has ended.
    func drain() async {
        pump()
        while let task = passTask { await task.value }
    }

    // MARK: Helpers

    func recordParticipants(_ scope: SharingScope, zone: String, status: ShareStatus) throws {
        noteIdentity(scope, zone: zone, status: status)
        let summary = OwnedShareParticipants(status)
        try sharingStore.updateOwnedZone(scope, zoneName: zone) {
            $0.shareExists = true
            $0.participantsData = summary.encoded
            $0.participantsCheckedAt = clock.now
            $0.problemRaw = summary.changedOutside ? OwnedZoneProblem.changedOutside.rawValue : nil
        }
        revision += 1
    }
}

/// Whether a `ModelContext` saved since the flag was last taken (`ModelContext.didSave`), for a cache read from it.
/// Starts set, so the first read reads.
final class ContextSaveFlag: Sendable {
    private let flag = OSAllocatedUnfairLock(initialState: true)
    nonisolated(unsafe) private var token: (any NSObjectProtocol)?

    @MainActor init(context: ModelContext) {
        let flag = flag
        token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { _ in
            flag.withLock { $0 = true }
        }
    }

    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }

    /// Whether it saved since the last call; clears the flag.
    func take() -> Bool {
        flag.withLock { saved in
            defer { saved = false }
            return saved
        }
    }
}
