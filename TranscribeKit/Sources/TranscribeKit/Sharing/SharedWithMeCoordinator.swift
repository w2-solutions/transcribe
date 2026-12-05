import Foundation
import Observation
import os
import SwiftData
import TranscribeCore

/// What a fetch removed, for the UI's notice (`sharing.md` "Applying a page": `recentRemoval`): the sender's name as
/// last received, the copy keys that went, and whether the whole sender went (a deleted zone, a revoke, Stop
/// Receiving). Never logged.
public struct SharedRemovalNotice: Equatable, Sendable {
    public var senderName: String?
    public var keys: [String]
    public var wholeSender: Bool
    /// The sender's owner key (the Mac's in-place notice stays only while the sidebar shows that sender).
    public var ownerKey: String?

    public init(senderName: String?, keys: [String], wholeSender: Bool, ownerKey: String? = nil) {
        self.senderName = senderName; self.keys = keys; self.wholeSender = wholeSender; self.ownerKey = ownerKey
    }
}

/// What the summary jobs need to make the recipient's own summary of a copy (`SummaryJobs.makeOwnSummary`): read on
/// the main actor from `Sharing.store`, then summarised off it. Never logged.
public struct SharedSummarySource: Equatable, Sendable {
    public var copyKey: String
    public var ownerKey: String
    public var recordingID: UUID
    /// The copy's level (nil for a level this build does not know).
    public var level: ShareLevel?
    public var transcriptData: Data?
    public var language: String?
    public var speakers: [SharedSpeaker]
    /// The owner's summary as the copy carries it (`ShareCopyContent.readSentSummary`).
    public var sender: StoredSummary

    public init(copyKey: String, ownerKey: String, recordingID: UUID, level: ShareLevel?, transcriptData: Data?,
                language: String?, speakers: [SharedSpeaker], sender: StoredSummary) {
        self.copyKey = copyKey; self.ownerKey = ownerKey; self.recordingID = recordingID; self.level = level
        self.transcriptData = transcriptData; self.language = language; self.speakers = speakers; self.sender = sender
    }

    /// The `ReceivedSummary` id of (owner, recording): also the id the summary jobs track this job by.
    public var receivedSummaryID: UUID { ReceivedSummaryID.id(ownerKey: ownerKey, recordingID: recordingID) }
}

/// The recipient's side of sharing (`sharing.md` "Decisions: the recipient"): accepts invitations, fetches the shared
/// database and each sender's zone into `Sharing.store`, removes copies only on an explicit server signal, downloads
/// shared audio, and leaves. Owned by `AppEnvironment` as `sharedWithMe`. It needs no sync switch: fetches and the
/// subscription run while Sync with iCloud is on, or this account and environment has a sender, or an accept is under
/// way on this device.
///
/// One fetch at a time (`requestFetch`), started at launch, on activation, by a shared-database push, by Sync Now, by
/// its own 60 s check while in front, and at the end of an accept or a leave. Its memory (backoff, the subscription
/// saved this launch, the audio retry times) is forgotten at relaunch; everything else is in `Sharing.store`.
@MainActor @Observable
public final class SharedWithMeCoordinator {
    /// Bumps whenever the copies, the senders or a download's state changed: views that list copies read it.
    public internal(set) var revision = 0
    /// The (account, environment) whose copies show: the one fetched last (kept while signed out, so the last
    /// account's copies stay visible); nil before any fetch of this install.
    public internal(set) var scope: SharingScope?
    /// The last fetch found no readable account (signed out, or iCloud not ready): nothing was fetched or removed.
    public internal(set) var signedOut = false
    /// The visible pair has at least one sender: fetches, the subscription and push registration run with sync off.
    public internal(set) var hasSenders = false
    /// The last removal a fetch or a probe made (a server signal; never the user's own leave), for the UI's notice.
    public var recentRemoval: SharedRemovalNotice?
    /// Every such removal since the views last took them (`takeRemovals`): one fetch can remove several senders (or a
    /// sender and some copies of another), and the notice must find the copy that was on screen among all of them.
    public internal(set) var pendingRemovals: [SharedRemovalNotice] = []
    /// Downloads in flight, by copy key (0 to 1).
    public internal(set) var downloadProgress: [String: Double] = [:]

    // MARK: Set by `AppEnvironment` (defaults suit tests)

    /// A recording or processing runs: automatic audio downloads wait (Download Now does not).
    @ObservationIgnored public var isBusy: @MainActor () -> Bool = { false }
    /// The app is in front (the iPhone downloads automatically only then; the Mac always counts as in front).
    @ObservationIgnored public var isInFront: @MainActor () -> Bool = { true }
    /// The short background time a download in flight holds when the iPhone app leaves the front (nil: none).
    @ObservationIgnored public var background: (any BackgroundTaskBridge)?
    /// The iCloud environment this build talks to (`SyncCoordinator.cloudEnvironment`); nil with a fake iCloud.
    @ObservationIgnored public var environment: @MainActor () -> String? = { nil }
    /// Waits before a fetch after a transient failure, one per failure in a row; the last repeats.
    @ObservationIgnored public var retryDelays: [Duration] = [.seconds(3), .seconds(15), .seconds(60), .seconds(300)]
    /// The check while in front (`setForeground`).
    @ObservationIgnored public var pollInterval: Duration = .seconds(60)
    /// Shared audio files were deleted (`deleteFiles`): `AppEnvironment` unloads the player if it holds one of them.
    @ObservationIgnored public var onAudioFilesDeleted: @MainActor ([URL]) -> Void = { _ in }

    @ObservationIgnored let store: LibraryStore
    @ObservationIgnored let sharingStore: SharingStore
    @ObservationIgnored let transport: any ShareTransport
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let clock: AppClock
    @ObservationIgnored let conditions: any DeviceConditions
    @ObservationIgnored let platform: DevicePlatform
    @ObservationIgnored let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "sharing")
    var paths: AppPaths { store.paths }

    // MARK: Memory (forgotten at relaunch)

    @ObservationIgnored var fetchTask: Task<Void, Never>?
    @ObservationIgnored var refetch = false
    /// Accepts under way on this device: fetches run for them whatever the switch and the senders.
    @ObservationIgnored var acceptsPending = 0
    /// An accept went through and no fetch has gone through since: fetches (the backoff's, a push's) still run for it,
    /// so a failed fetch right after an accept, with sync off and no sender yet, is tried again rather than gated
    /// until the next accept (M24 review). Cleared by a fetch that went through.
    @ObservationIgnored var acceptedUnfetched = false
    /// Zones accepted in this run that have no sender row yet, with the fetches left to try them (final review): each
    /// fetch reads them by id even when the shared database's listing leaves them out (a feed that lags right after
    /// the accept), and a fetch that ends with one still missing its sender is not settled, so it is tried again with
    /// the backoff. A zone missing or gone then removes nothing (there is nothing to remove). Forgotten at relaunch.
    @ObservationIgnored var acceptedZones: [SharedZoneID: Int] = [:]
    static let acceptedZoneTries = 6
    /// A leave is under way: no fetch starts (one that started first is awaited before the leave).
    @ObservationIgnored var leaving = false
    /// The pairs whose shared-database subscription was saved this launch (a failed save is tried again).
    @ObservationIgnored var subscribed: Set<SharingScope> = []
    /// The fetch running met another account than its own (`accountStill`): it ends with nothing removed or saved.
    @ObservationIgnored var accountChangedMidFetch = false
    @ObservationIgnored var retryAttempt = 0
    @ObservationIgnored var retryTask: Task<Void, Never>?
    @ObservationIgnored var pollTask: Task<Void, Never>?
    @ObservationIgnored var inFront = false
    /// Audio downloads: the one in flight, the failures in a row and the next try per copy, the copies asked for by
    /// hand (Download Now).
    @ObservationIgnored var downloadTask: Task<Void, Never>?
    @ObservationIgnored var downloadAgain = false
    @ObservationIgnored var audioFailures: [String: Int] = [:]
    @ObservationIgnored var audioRetryAt: [String: Date] = [:]
    @ObservationIgnored var askedDownloads: [String] = []
    /// The audio share link each copy's download accepted (or found accepted) this launch, so the next download of
    /// that copy skips the metadata read; a download the server refuses forgets it. Never stored or logged.
    @ObservationIgnored var acceptedAudioLinks: [String: URL] = [:]
    /// Copies whose shared transcript was opened this launch (`transcriptOpened`): their audio downloads by itself
    /// whatever their age, as audio sync's opened transcripts do.
    @ObservationIgnored var openedCopies: Set<String> = []
    /// The iPhone's short background time held for the download in flight, and whether that time ran out (the download
    /// was then cancelled, which counts as no failure: it runs again in front).
    @ObservationIgnored var backgroundToken: BackgroundToken?
    @ObservationIgnored var downloadStoppedForBackground = false
    /// Tests: how many shared-database fetches started, and how many fetches the gates turned away.
    @ObservationIgnored var databaseFetches = 0
    @ObservationIgnored var gatedFetches = 0
    /// The lists as last built (`sections()`), and how many times they were built (tests).
    struct ListCache {
        /// `SharingStore.receivedGeneration` when built: the lists change only with a save of a copy or a sender.
        let generation: Int
        let scope: SharingScope?
        let sections: [SharedSection]
    }
    @ObservationIgnored var listCache: ListCache?
    @ObservationIgnored var listBuilds = 0

    public init(store: LibraryStore, sharingStore: SharingStore, transport: any ShareTransport, settings: AppSettings,
                clock: AppClock, conditions: any DeviceConditions, platform: DevicePlatform = .current) {
        self.store = store
        self.sharingStore = sharingStore
        self.transport = transport
        self.settings = settings
        self.clock = clock
        self.conditions = conditions
        self.platform = platform
        self.scope = settings.sharedWithMeLastScope.flatMap(Self.decodeScope)
        refreshSenders()
        conditions.addOnChange { [weak self] in
            Task { @MainActor in self?.pumpDownloads() }
        }
    }

    // MARK: Triggers

    /// Launch (after `SharingStore.launchCleanUp`): a fetch, and the downloads left waiting.
    public func launched() {
        requestFetch()
        pumpDownloads()
    }

    /// The app came to the front (true) or left it. In front: a fetch now, then one every `pollInterval` while it
    /// stays in front (the Mac's background 60 s check covers records only, `sharing.md` "Fetch triggers").
    /// Leaving it on the iPhone, a download in flight holds a short background task and is cancelled when that ends
    /// (as audio sync's transfers, `audio-sync.md`), to run again next time in front.
    public func setForeground(_ active: Bool) {
        inFront = active
        pollTask?.cancel()
        pollTask = nil
        guard active else {
            holdDownloadInBackground()
            return
        }
        requestFetch()
        pumpDownloads()
        let interval = pollInterval
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self, self.inFront else { return }
                self.requestFetch()
            }
        }
    }

    /// A push about the shared database, or Sync Now: a fetch now (Sync Now also ends the backoff).
    public func remoteChangeNotified() { requestFetch() }

    public func syncNow() {
        retryAttempt = 0
        retryTask?.cancel()
        retryTask = nil
        audioFailures = [:]
        audioRetryAt = [:]
        requestFetch()
        pumpDownloads()
    }

    /// Starts a fetch if none runs; while one runs, it runs once more after.
    public func requestFetch() {
        guard !leaving else { refetch = true; return }
        guard fetchTask == nil else { refetch = true; return }
        refetch = false
        fetchTask = Task { [weak self] in
            await self?.fetchOnce()
            guard let self else { return }
            self.fetchTask = nil
            if self.refetch { self.requestFetch() }
        }
    }

    /// A fetch now, waiting until it (and any fetch asked for meanwhile) has ended.
    public func fetchNow() async {
        requestFetch()
        while let task = fetchTask { await task.value }
    }

    /// A fetch after a transient failure, with backoff (3 s, 15 s, 60 s, then every 5 min).
    func scheduleRetry() {
        guard retryTask == nil, let last = retryDelays.last else { return }
        let delay = retryAttempt < retryDelays.count ? retryDelays[retryAttempt] : last
        retryAttempt += 1
        log.notice("shared fetch again in \(delay.description, privacy: .public) (attempt \(self.retryAttempt, privacy: .public))")
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.retryTask = nil
            self.requestFetch()
        }
    }

    // MARK: Gates

    /// A fetch may reach iCloud for `scope`: the switch is on, an accept is under way or not yet fetched, or the pair
    /// has a sender.
    func mayFetch(_ scope: SharingScope) -> Bool {
        settings.syncEnabled || acceptsPending > 0 || acceptedUnfetched
            || !((try? sharingStore.senders(scope)) ?? []).isEmpty
    }

    /// Whether any reason to reach iCloud could hold, before the account is read (a fetch with sync off, no accept and
    /// no sender in any pair asks iCloud nothing at all).
    var mightFetch: Bool {
        if settings.syncEnabled || acceptsPending > 0 || acceptedUnfetched { return true }
        var d = FetchDescriptor<SharedSender>()
        d.fetchLimit = 1
        return ((try? sharingStore.context.fetchCount(d)) ?? 0) > 0
    }

    // MARK: Accept and leave

    /// Accepts an invitation from the system or a fake (`sharing.md` "Accept"): the owner's own share, and one known to
    /// have ended, are refused (`ShareInvitation.refusal`),
    /// accepting again changes nothing, and a fetch follows at once. Throws `ShareAcceptError`.
    @discardableResult
    public func accept(_ invitation: ShareInvitation) async throws -> AcceptedShare {
        if let refusal = invitation.refusal { throw refusal }
        acceptsPending += 1
        defer { acceptsPending -= 1 }
        let accepted = try await transport.accept(invitation)
        acceptedUnfetched = true
        acceptedZones[accepted.zone] = Self.acceptedZoneTries
        log.notice("shared \(accepted.zone.logName, privacy: .public): accepted")
        await fetchNow()
        return accepted
    }

    /// A pasted link's invitation, read without accepting it (Paste Invite Link… then asks in `AcceptShareSheet`, as
    /// for an invitation from the system: final review). The user's own share is refused here already. Throws
    /// `ShareAcceptError`. Not an accept under way: no fetch of the shared database may follow from it.
    public func invitation(forLink text: String) async throws -> ShareInvitation {
        guard let url = ShareInvitation.link(in: text) else { throw ShareAcceptError.notAShare }
        let invitation = try await transport.invitation(forLink: url)
        if let refusal = invitation.refusal { throw refusal }
        return invitation
    }

    /// A pasted link: its invitation read (`invitation(forLink:)`), then accepted as `accept`. Throws
    /// `ShareAcceptError`.
    @discardableResult
    public func acceptLink(_ text: String) async throws -> AcceptedShare {
        try await accept(try await invitation(forLink: text))
    }

    /// Stop Receiving: first leaves every record-level audio share of that owner (`leaveAudioShares`, best effort: a
    /// failure is logged and does not stop the leave; the owner's next pass removes this account from them anyway),
    /// then leaves the sender's share (`leaveShare`), and on success removes the sender, their copies,
    /// their files and the recipient's own summaries no other copy keeps, as for a deleted zone; the recipient's other
    /// devices see the zone deleted. On failure nothing changes and the error is thrown.
    /// Returns whether a leave was sent: false only when the sender has already gone, before the call or in the fetch
    /// it waited for (nothing to leave, so the views say nothing). No visible pair (nothing fetched yet on this
    /// install), or another pair shown once that fetch ended (an account change), throws
    /// `ShareTransportError.noAccount`, since nothing was left and the share stays accepted.
    @discardableResult
    public func leave(ownerKey: String, zoneName: String) async throws -> Bool {
        guard let scope else { throw ShareTransportError.noAccount }
        guard let sender = try sharingStore.sender(scope, ownerKey: ownerKey, zoneName: zoneName) else { return false }
        let zone = try zoneID(of: sender)
        leaving = true
        defer {
            leaving = false
            requestFetch()
        }
        while let task = fetchTask { await task.value }
        // The fetch waited for may have changed what the user chose from (M24 review): another account is now shown
        // (a leave would go to that account's shared database, where the zone is not found and counts as gone, and
        // the old pair's copies would then be removed with no server signal), or it applied the owner's withdrawal of
        // this sender (nothing to leave; its own notice says so). Neither sends a leave.
        guard self.scope == scope else { throw ShareTransportError.noAccount }
        guard try sharingStore.sender(scope, ownerKey: ownerKey, zoneName: zoneName) != nil else { return false }
        do {
            try await transport.leaveAudioShares(owner: zone)
        } catch {
            let e = (error as? ShareTransportError) ?? .other(code: (error as NSError).code)
            log.error("shared \(zone.logName, privacy: .public): leaving the audio shares failed: \(String(describing: e), privacy: .public)")
        }
        try await transport.leaveShare(zone)
        acceptedZones[zone] = nil
        acceptedAudioLinks = acceptedAudioLinks.filter { copy(key: $0.key).map { $0.ownerKey != ownerKey } ?? false }
        log.notice("shared \(zone.logName, privacy: .public): left")
        // The user's own leave is no server signal: no `recentRemoval`, so no "Sam stopped sharing" notice (the views
        // say "You stopped receiving recordings from Sam." themselves; `sharing-ui.md` "Withdrawn").
        try removeSender(scope, zone: zone, reason: "left", notice: false)
        return true
    }

    /// The zone id of a sender, from the owner name its row keeps (`SharedSender.ownerName`).
    func zoneID(of sender: SharedSender) throws -> SharedZoneID {
        guard let owner = sender.ownerName else { throw ShareTransportError.notFound }
        return SharedZoneID(zoneName: sender.zoneName, ownerName: owner)
    }

    // MARK: Reading (the visible pair)

    /// The visible pair's senders, first seen first.
    public func senders() -> [SharedSender] {
        _ = revision
        guard let scope else { return [] }
        return (try? sharingStore.senders(scope)) ?? []
    }

    /// The visible pair's copies, newest recording first.
    public func copies() -> [SharedCopy] {
        _ = revision
        guard let scope else { return [] }
        return (try? sharingStore.copies(scope)) ?? []
    }

    /// The visible pair's lists (`SharedListModel.items`): a section per sender by name, items newest first. Built once
    /// per save that changed a copy or a sender (`SharingStore.receivedGeneration`), and per pair, and kept: building
    /// one decodes every copy's transcript for its preview, and the sidebar, the Library's entry row and the lists
    /// redraw for many reasons that change no copy, every fetch included (each bumps `revision`, which views follow).
    public func sections() -> [SharedSection] {
        _ = revision
        let current = sharingStore.receivedGeneration
        if let cache = listCache, cache.generation == current, cache.scope == scope { return cache.sections }
        let built = SharedListModel.items(copies().map(SharedListModel.Copy.init),
                                          senders: senders().map(SharedSenderItem.init))
        listCache = ListCache(generation: current, scope: scope, sections: built)
        listBuilds += 1
        return built
    }

    /// Some item of the visible pair is unseen (the entry row's and a sender's dot), from the kept lists.
    public var hasUnseen: Bool { sections().contains { $0.items.contains(where: \.isUnseen) } }

    /// A copy of the visible pair by key; nil when it is gone or another pair's.
    public func copy(key: String) -> SharedCopy? {
        _ = revision
        guard let scope, let copy = try? sharingStore.copy(key: key), copy.accountHash == scope.accountHash,
              copy.environment == scope.environment else { return nil }
        return copy
    }

    /// Opening an item (`sharing-ui.md` "Lists"): every copy of its owner's recording in the visible pair is seen, so
    /// the unseen dots of the item, its sender and the entry row go.
    public func markSeen(key: String) {
        guard let scope, let copy = copy(key: key) else { return }
        do {
            if try sharingStore.markSeen(scope, ownerKey: copy.ownerKey, recordingID: copy.recordingID) { revision += 1 }
        } catch {
            log.error("shared copy: marking seen failed")
        }
    }

    /// The recipient's own summary of a copy (`ReceivedSummary` in `Library.store`), if one is here.
    public func ownSummary(of copy: SharedCopy) -> ReceivedSummary? {
        try? store.receivedSummary(ownerKey: copy.ownerKey, recordingID: copy.recordingID)
    }

    /// A removed own summary of the copy's (owner, recording) still waits for its delete to reach iCloud, so a new one
    /// cannot be made yet (`sharing.md` rule 1; `SharedSummaryPresentation`'s `deletePending`).
    public func ownSummaryDeletePending(_ copy: SharedCopy) -> Bool {
        store.receivedSummaryDeletePending(ownerKey: copy.ownerKey, recordingID: copy.recordingID)
    }

    /// What the summary jobs read to make the recipient's own summary of a copy (`SummaryJobs.makeOwnSummary`).
    public func summarySource(copyKey: String) -> SharedSummarySource? {
        guard let copy = copy(key: copyKey) else { return nil }
        return SharedSummarySource(copyKey: copy.key, ownerKey: copy.ownerKey, recordingID: copy.recordingID,
                                   level: copy.level, transcriptData: copy.transcriptData, language: copy.language,
                                   speakers: copy.speakers ?? [],
                                   sender: ShareCopyContent.readSentSummary(copy.summaryData))
    }

    // MARK: Helpers

    func refreshSenders() {
        let has = scope.map { !((try? sharingStore.senders($0)) ?? []).isEmpty } ?? false
        if hasSenders != has { hasSenders = has }
        revision += 1
    }

    /// Shows `scope`'s copies from now on, and remembers it across launches.
    func show(_ scope: SharingScope) {
        if self.scope != scope {
            self.scope = scope
            settings.sharedWithMeLastScope = Self.encodeScope(scope)
        }
        refreshSenders()
    }

    nonisolated static func encodeScope(_ scope: SharingScope) -> String { scope.accountHash + "|" + scope.environment }

    nonisolated static func decodeScope(_ text: String) -> SharingScope? {
        let parts = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return SharingScope(accountHash: parts[0], environment: parts[1])
    }

    /// Plans and makes a whole sender's removal: the recipient's own summaries of (owner, recording) pairs no copy is
    /// left of first, then the copies and the sender in one save, then the freed files (`SharedRemoval`).
    /// `notice`: a server signal sets `recentRemoval`; the user's own leave does not.
    func removeSender(_ scope: SharingScope, zone: SharedZoneID, reason: String, notice: Bool = true) throws {
        let ownerKey = zone.ownerKey
        let name = try sharingStore.sender(scope, ownerKey: ownerKey, zoneName: zone.zoneName)?.senderName
        let removal = try sharingStore.planSenderRemoval(scope, ownerKey: ownerKey, zoneName: zone.zoneName)
        guard !removal.isEmpty else { return }
        try deleteOrphanedSummaries(removal)
        try sharingStore.inOneSave { try sharingStore.commit(removal) }
        deleteFiles(removal.freedAudioFiles)
        removeExports(removal.copyKeys)
        log.notice("shared \(zone.logName, privacy: .public): removed (\(reason, privacy: .public)), \(removal.copyKeys.count, privacy: .public) copies")
        if notice {
            noteRemoval(SharedRemovalNotice(senderName: name, keys: removal.copyKeys, wholeSender: true, ownerKey: ownerKey))
        }
        refreshSenders()
    }

    /// The recipient's own summaries a removal orphans, deleted in `Library.store` before the removal is committed.
    func deleteOrphanedSummaries(_ removal: SharedRemoval) throws {
        for ref in removal.orphanedRecordings {
            try store.deleteReceivedSummary(ownerKey: ref.ownerKey, recordingID: ref.recordingID)
        }
    }

    /// How many removals wait for the views at most (`pendingRemovals`): the Mac fetches with no window open, and no
    /// view takes them then; the oldest go first (a removal only matters while its copy is on screen).
    static let pendingRemovalsCap = 20

    /// Records a removal from a server signal for the views' notice (`recentRemoval`, `pendingRemovals`).
    func noteRemoval(_ notice: SharedRemovalNotice) {
        recentRemoval = notice
        pendingRemovals.append(notice)
        if pendingRemovals.count > Self.pendingRemovalsCap {
            pendingRemovals.removeFirst(pendingRemovals.count - Self.pendingRemovalsCap)
        }
    }

    /// The removals since the views last asked, oldest first, and forgets them (`recentRemoval` too). Only the keys of
    /// copies that are still gone are kept (a copy withdrawn and shared again since, under the same key, is no
    /// withdrawal), and a removal with none left is dropped. The views announce one only when it holds a copy that is
    /// on screen (`sharing-ui.md` "Withdrawn").
    public func takeRemovals() -> [SharedRemovalNotice] {
        let taken = pendingRemovals
        if !pendingRemovals.isEmpty { pendingRemovals = [] }
        if recentRemoval != nil { recentRemoval = nil }
        return taken.compactMap { removal in
            var gone = removal
            gone.keys = removal.keys.filter { copy(key: $0) == nil }
            return gone.keys.isEmpty ? nil : gone
        }
    }

    /// The text files a removed copy's Share… and Export… wrote (`SharedCopyText.export`): they go with the copy.
    func removeExports(_ keys: [String]) {
        for key in keys { SharedCopyText.removeExports(copyKey: key) }
    }

    /// Deletes shared audio files (a removal, a level below audio, new audio), then tells `onAudioFilesDeleted`, so a
    /// player that has one of them loaded lets it go (whatever screen is open, and before the same file name is
    /// downloaded again with other audio).
    func deleteFiles(_ names: [String]) {
        guard !names.isEmpty else { return }
        let fm = FileManager.default
        let urls = names.map { paths.sharedAudioURL(fileName: $0) }
        for url in urls { try? fm.removeItem(at: url) }
        onAudioFilesDeleted(urls)
    }

    // MARK: Tests

    /// Until no fetch or download is left.
    func drain() async {
        while fetchTask != nil || downloadTask != nil {
            if let task = fetchTask { await task.value }
            if let task = downloadTask { await task.value }
        }
    }

    /// Stops the timers and the work in flight (a test's relaunch).
    func stop() {
        pollTask?.cancel()
        retryTask?.cancel()
        fetchTask?.cancel()
        downloadTask?.cancel()
    }
}
