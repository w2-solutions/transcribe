import Foundation
import os
import TranscribeCore

/// One owned record as the diff reads it (`OwnedCopy`, made Sendable and plain).
struct OwnedRecordState: Equatable, Sendable {
    var contentHash: String
    var writer: String
    var pv: Int64
    var tombstone: Bool
    var contested: Int

    init(contentHash: String, writer: String, pv: Int64, tombstone: Bool, contested: Int = 0) {
        self.contentHash = contentHash; self.writer = writer; self.pv = pv; self.tombstone = tombstone
        self.contested = contested
    }

    init(_ row: OwnedCopy) {
        self.init(contentHash: row.contentHash, writer: row.writer, pv: Int64(row.pv), tombstone: row.isTombstone,
                  contested: row.contested)
    }
}

/// A removal the diff found: a record in the zone that the projection no longer holds.
struct ShareRemoval: Equatable, Sendable {
    var name: ShareRecordName
    /// This device's user caused it (a recording or tag they touched since the last pass): it goes at once.
    var local: Bool
    /// Another device wrote the record: deleting it is contested.
    var contested: Bool
    /// An `xa.` delete that removes neither a copy nor the person's own summary: the person still gets the recording
    /// below the audio level, or its copy is gone already. It goes at once like the user's own (it never waits or is
    /// held), though it is not local intent (final review).
    var onlyAudio: Bool = false

    /// Goes at once (subject to the brake and the held set): the user's own, or audio only.
    var goesNow: Bool { local || onlyAudio }
}

/// What a zone needs (`sharing.md` "Per person P", step 4).
struct ShareZonePlan: Equatable, Sendable {
    /// Creates, and overwrites of this device's own records.
    var writes: [ShareCopyRecord] = []
    /// Overwrites of another device's record, and creates where a record was removed (not by this device's user).
    var contestedWrites: [ShareCopyRecord] = []
    var removals: [ShareRemoval] = []
    /// Records whose decision rested on local intent (a local removal, a create over a tombstone because the user
    /// touched the recording): if one does not go through, its recording stays local intent for the next pass.
    var localNames: Set<ShareRecordName> = []

    var hasContested: Bool { !contestedWrites.isEmpty || removals.contains(where: \.contested) }
    var isEmpty: Bool { writes.isEmpty && contestedWrites.isEmpty && removals.isEmpty }
}

/// The pure diff of a zone's target against what the owner last saw in it.
enum ShareOwnerDiff {
    /// What to do about one target record.
    enum Decision: Equatable { case none, write, contested, skipNewer }

    static func decide(_ target: ShareCopyRecord, row: OwnedRecordState?, local: Bool) -> Decision {
        guard let row else { return .write }                          // absent and no tombstone: create
        if row.tombstone { return local ? .write : .contested }         // another device (or an older build) removed it
        if row.contentHash == target.contentHash { return .none }
        if row.writer == target.writer { return .write }                // written by this device: overwrite
        if row.pv > target.pv { return .skipNewer }                     // a newer projector wrote it
        return .contested
    }

    /// Every record the projection wants (`info`, `xr.`), every live record it no longer wants (`xr.`, and `xa.` whose
    /// recording is no longer shared at the audio level), against `copies`. `isLocal` says whether this device's user
    /// touched a recording since the last pass. Audio is created by the audio step, never here.
    static func plan(_ projection: ShareZoneProjection, copies: [String: OwnedRecordState],
                     isLocal: (UUID) -> Bool) -> ShareZonePlan {
        var plan = ShareZonePlan()
        let targets = [projection.info] + projection.recordings.values.sorted { ShareRecordName.writeOrder($0.name, $1.name) }
        for target in targets {
            let local = target.name.recordingID.map(isLocal) ?? false
            let row = copies[target.name.name]
            switch decide(target, row: row, local: local) {
            case .write:
                plan.writes.append(target)
                if local, row?.tombstone == true { plan.localNames.insert(target.name) }
            case .contested: plan.contestedWrites.append(target)
            case .none, .skipNewer: break
            }
        }
        let writer = projection.info.writer
        let audio = projection.audioRecordingIDs
        for (recordName, row) in copies.sorted(by: { $0.key < $1.key }) where !row.tombstone {
            guard let name = ShareRecordName(recordName) else { continue }
            let due: Bool
            switch name {
            case .info: due = false
            case .recording(let id): due = projection.recordings[id] == nil
            case .audio(let id): due = !audio.contains(id)
            }
            guard due, let id = name.recordingID else { continue }
            let local = isLocal(id)
            var onlyAudio = false
            if case .audio = name {
                let copy = copies[ShareRecordName.recording(id).name]
                onlyAudio = projection.recordings[id] != nil || copy == nil || copy?.tombstone == true
            }
            plan.removals.append(ShareRemoval(name: name, local: local, contested: row.writer != writer,
                                              onlyAudio: onlyAudio))
            if local { plan.localNames.insert(name) }
        }
        return plan
    }
}

extension ShareOwnerCoordinator {
    // MARK: The pass

    /// One pass (`sharing.md` "Decisions: the owner"): the gates and a refresh; every person's zone read and planned;
    /// `info` and `xr.` saves; shared audio (who is on each audio share, `reconcileAudio`); pointers, pointer deletes and
    /// `xr.` deletes; the zones of people removed here; the sweep.
    func pass(epoch e: Int) async {
        guard alive(e), let sync, let scope else { return }
        let people = (try? store.people()) ?? []
        let zones = (try? sharingStore.ownedZones(scope)) ?? []
        guard !people.isEmpty || !zones.isEmpty else { return }
        guard await sync.currentAccountMatches(), alive(e) else { return }
        let intent = (intentRecordings, intentTags)
        intentRecordings = []
        intentTags = []
        var finished = false
        // The share sheet and the transcript's sharing line read the zone caches (`copyState`): they redraw when the
        // pass changed which copies are on the server, and only then (a quiet pass leaves `revision` alone). The
        // store counts those changes (`liveCopiesGeneration`), so no zone's rows are read for it.
        let copiesBefore = sharingStore.liveCopiesGeneration
        defer {
            if !finished {
                intentRecordings.formUnion(intent.0)
                intentTags.formUnion(intent.1)
            }
            if sharingStore.liveCopiesGeneration != copiesBefore { revision += 1 }
        }
        guard await refreshForPass(epoch: e) else { return }
        passCount += 1
        ruleTargets = currentRuleTargets()
        resetAudioMemoryIfNeeded(scope)
        identityFresh = []
        let sweep = sweepDue

        let isLocal = localCheck(recordings: intent.0, tags: intent.1)
        guard var projections = project() else { return }
        var plans: [UUID: ShareZonePlan] = [:]
        for projection in projections {
            guard alive(e) else { return }
            guard await zoneIsReady(projection, scope: scope, epoch: e),
                  await fetchOwnedCopies(projection, scope: scope, epoch: e) else { continue }
            plans[projection.personID] = ShareOwnerDiff.plan(projection, copies: copies(scope, projection.zoneName),
                                                             isLocal: isLocal)
        }
        // A contested write or removal is sent only if, after a second refresh, a fresh fetch of the zone and a
        // recompute, it still differs. Every planned zone is planned again from that refresh (its fetch goes on from
        // the token, so it is cheap), so no zone sends what the first projection held after the second one changed it.
        if plans.values.contains(where: \.hasContested) {
            guard await refreshForPass(epoch: e), let again = project() else { return }
            projections = again
            let planned = Set(plans.keys)
            plans = [:]
            for projection in projections where planned.contains(projection.personID) {
                guard alive(e) else { return }
                guard await fetchOwnedCopies(projection, scope: scope, epoch: e) else { continue }
                plans[projection.personID] = ShareOwnerDiff.plan(projection, copies: copies(scope, projection.zoneName),
                                                                 isLocal: isLocal)
            }
        }
        // Local intent is kept for the next pass only for the recordings whose own local removal (or create over a
        // tombstone) did not go through, or is pending in a shared zone this pass could not work on (paused, a failed
        // fetch): so the user's removal still goes at once when it can, and nothing else the user touched stays local.
        var carried = Set<UUID>()
        var sends: [UUID: ZoneSends] = [:]
        for projection in projections {
            guard let plan = plans[projection.personID] else {
                carried.formUnion(pendingLocalRecordings(projection, scope: scope, isLocal: isLocal))
                continue
            }
            sends[projection.personID] = zoneSends(plan, projection, scope: scope)
        }
        // 1. `info` and `xr.` saves.
        var stopped = Set<UUID>()
        for projection in projections {
            guard let send = sends[projection.personID], !send.saves.isEmpty else { continue }
            guard alive(e) else { return }
            let outcome = await write(projection.zoneName, saves: send.saves, deletes: [], scope: scope, epoch: e)
            let notThrough = outcome.notThrough.union(outcome.stopped ? send.audioDeletes + send.recordingDeletes : [])
            carried.formUnion(send.localNames.intersection(notThrough).compactMap(\.recordingID))
            if outcome.stopped { stopped.insert(projection.personID) }
        }
        guard alive(e) else { return }
        // 2. Shared audio: who is on each recording's audio share (removals before adds), and the pointers that follow.
        // Who leaves which audio share: the pointer deletes the removal rules let go, for every zone, written to or
        // not. A zone this pass does not write to (paused, a failed fetch or write) still loses those places now; its
        // pointer deletes wait for the zone (review: lowering a level while a zone is paused must still cut the audio).
        let ready = Set(sends.keys).subtracting(stopped)
        var leaving: [UUID: Set<UUID>] = [:]
        for projection in projections {
            let ids = sends[projection.personID].map { Set($0.audioDeletes.compactMap(\.recordingID)) }
                ?? audioRemovalsThatWouldGo(projection, scope: scope, isLocal: isLocal)
            if !ids.isEmpty { leaving[projection.personID] = ids }
        }
        let removed = removedPeoplesZones(scope)
        let audio = await reconcileAudio(projections, ready: ready, leaving: leaving, scope: scope, sweep: sweep,
                                         mustRead: !removed.isEmpty, epoch: e)
        guard alive(e) else { return }
        // 3. Pointers, then the pointer deletes whose removal went through, then `xr.` deletes.
        for projection in projections where ready.contains(projection.personID) {
            guard let send = sends[projection.personID] else { continue }
            guard alive(e) else { return }
            let pointers = pointerSaves(audio.pointers[projection.personID] ?? [], projection, scope: scope,
                                        isLocal: isLocal)
            let blocked = audio.blocked[projection.personID] ?? []
            let isBlocked = { (name: ShareRecordName) in name.recordingID.map(blocked.contains) ?? false }
            let notThrough = await sendRest(projection.zoneName, pointers: pointers,
                                            audioDeletes: send.audioDeletes.filter { !isBlocked($0) },
                                            recordingDeletes: send.recordingDeletes.filter { !isBlocked($0) },
                                            scope: scope, epoch: e)
                .union(send.audioDeletes.filter(isBlocked)).union(send.recordingDeletes.filter(isBlocked))
            carried.formUnion(send.localNames.intersection(notThrough).compactMap(\.recordingID))
        }
        guard alive(e) else { return }
        await deleteZonesOfRemovedPeople(removed, scope: scope, audio: audio, epoch: e)
        guard alive(e) else { return }
        await sweepIfDue(scope, people: Set(((try? store.people()) ?? []).map(\.id)), epoch: e)
        finished = true
        intentRecordings.formUnion(carried)
    }

    /// The recordings whose removal or create over a tombstone in a shared zone this pass did not work on rests on
    /// local intent, from the zone's cache (empty for a zone nobody besides the owner is in).
    func pendingLocalRecordings(_ projection: ShareZoneProjection, scope: SharingScope,
                                isLocal: (UUID) -> Bool) -> Set<UUID> {
        guard let row = try? sharingStore.ownedZone(scope, zoneName: projection.zoneName), row.shareExists,
              OwnedShareParticipants.read(row.participantsData)?.hasOthers == true else { return [] }
        let plan = ShareOwnerDiff.plan(projection, copies: copies(scope, projection.zoneName), isLocal: isLocal)
        return Set(plan.localNames.compactMap(\.recordingID))
    }

    /// `SyncCoordinator.refreshForSharing()`, then the gates again and sync settled. Round ends it causes start no pass.
    func refreshForPass(epoch e: Int) async -> Bool {
        guard let sync else { return false }
        ownRefreshes += 1
        let fetched = await sync.refreshForSharing()
        ownRefreshes -= 1
        guard fetched, alive(e), sync.isSettledForSharing else {
            if alive(e) { log.notice("share pass stopped: the refresh did not go through, or sync is not settled") }
            return false
        }
        return true
    }

    /// Whether this device's user touched recording `id` (or one of its tags, or a rule naming either) since the last
    /// pass.
    func localCheck(recordings: Set<UUID>, tags: Set<UUID>) -> (UUID) -> Bool {
        let store = self.store
        return { id in
            if recordings.contains(id) { return true }
            guard !tags.isEmpty, let r = try? store.recording(id) else { return false }
            // V11: a space rule is a tag rule whose id is the recording's space (`ShareProjector.reaches`).
            return !r.tagIDSet.isDisjoint(with: tags) || (r.spaceID.map(tags.contains) ?? false)
        }
    }

    /// Every person's zone as it should be (nil when it cannot be worked out: no input, no salt or no install id).
    func project() -> [ShareZoneProjection]? {
        do {
            let input = try store.shareProjectionInput()
            let salt = try sharingStore.writerSalt()
            return ShareProjector.project(input, installID: installID(), salt: salt)
        } catch {
            log.error("share projection failed: \(String(describing: type(of: error)), privacy: .public)")
            return nil
        }
    }

    func copies(_ scope: SharingScope, _ zoneName: String) -> [String: OwnedRecordState] {
        var out: [String: OwnedRecordState] = [:]
        for row in (try? sharingStore.ownedCopies(scope, zoneName: zoneName)) ?? [] { out[row.recordName] = OwnedRecordState(row) }
        return out
    }

    // MARK: Steps 1 and 2: the share and its participants

    /// Whether copies may be written to the person's zone: a share exists here (invited from some owner device),
    /// participants read when due (`participantsReadInterval`, and once a launch; read-write ones set read-only),
    /// not changed outside
    /// Transcribe, someone besides the owner in it, and no quota pause.
    func zoneIsReady(_ projection: ShareZoneProjection, scope: SharingScope, epoch e: Int) async -> Bool {
        let zone = projection.zoneName, person = projection.personID
        let row = try? sharingStore.ownedZone(scope, zoneName: zone)
        let checked = row?.participantsCheckedAt
        // Read at least once a launch: who the person is (for their audio shares) is kept in memory only.
        let due = participantsDue.contains(person) || checked == nil || !identityRead.contains(zone)
            || clock.now.timeIntervalSince(checked ?? .distantPast) >= participantsReadInterval(person, row: row)
        if due {
            switch await readParticipants(zone: zone, person: person, scope: scope, epoch: e) {
            case .read: break
            case .zoneMissing, .failed: return false
            }
        }
        guard let current = try? sharingStore.ownedZone(scope, zoneName: zone), current.shareExists else { return false }
        if current.problem != nil {
            log.notice("share \(zone, privacy: .public): paused, changed outside Transcribe")
            return false
        }
        guard OwnedShareParticipants.read(current.participantsData)?.hasOthers == true else { return false }
        if let until = current.quotaBlockedUntil, until > clock.now { return false }
        return true
    }

    enum ParticipantsRead { case read, zoneMissing, failed }

    /// Reads the person's zone share now (read-write participants set read-only) into the zone's cache and the
    /// identity memory. A missing zone forgets its cache (nobody invited the person from any owner device yet, or the
    /// zone was deleted).
    func readParticipants(zone: String, person: UUID, scope: SharingScope, epoch e: Int) async -> ParticipantsRead {
        do {
            let status = try await transport.shareStatus(zone)
            guard alive(e) else { return .failed }
            participantsDue.remove(person)
            if var status {
                if status.needsReadOnly {
                    status = try await transport.setParticipantsReadOnly(zone)
                    guard alive(e) else { return .failed }
                    log.notice("share \(zone, privacy: .public): a participant was set read-only")
                }
                let read = OwnedShareParticipants(status)
                log.notice("share \(zone, privacy: .public): participants read, \(read.others, privacy: .public) besides the owner, \(read.accepted, privacy: .public) accepted")
                try recordParticipants(scope, zone: zone, status: status)
            } else {
                try markNotShared(scope, zone: zone)
            }
            return .read
        } catch ShareTransportError.zoneMissing {
            participantsDue.remove(person)
            try? sharingStore.deleteOwnedZone(scope, zoneName: zone)
            try? markNotShared(scope, zone: zone)
            return .zoneMissing
        } catch {
            noteFailure(error, zone: zone, what: "participants")
            return .failed
        }
    }

    /// How old the person's cached participants may be before a pass reads them again: `participantsIntervalWhileWaiting`
    /// while their share exists, is not changed outside Transcribe, nobody has accepted it yet, and this device opened
    /// or closed the system sharing UI for them within `inviteWatchWindow`; else `participantsInterval`.
    func participantsReadInterval(_ person: UUID, row: OwnedZone?) -> TimeInterval {
        guard let row, row.shareExists, row.problem == nil,
              let invited = lastInviteAt[person], clock.now.timeIntervalSince(invited) < Self.inviteWatchWindow,
              (OwnedShareParticipants.read(row.participantsData)?.accepted ?? 0) == 0
        else { return Self.participantsInterval }
        return Self.participantsIntervalWhileWaiting
    }

    func markNotShared(_ scope: SharingScope, zone: String) throws {
        noteIdentity(scope, zone: zone, status: nil)
        try sharingStore.updateOwnedZone(scope, zoneName: zone) {
            $0.shareExists = false
            $0.participantsData = nil
            $0.problemRaw = nil
            $0.participantsCheckedAt = clock.now
        }
        revision += 1
    }

    // MARK: Step 3: what the zone holds

    /// The zone's changes since its token (metadata keys only) into `OwnedCopy`, with the token, in one save: our
    /// names only, deletions as tombstones, and a complete fetch from nil as server truth. False when the zone is
    /// missing or the fetch failed.
    func fetchOwnedCopies(_ projection: ShareZoneProjection, scope: SharingScope, epoch e: Int) async -> Bool {
        let zone = projection.zoneName
        let token = (try? sharingStore.ownedZone(scope, zoneName: zone))?.token.map(ShareChangeToken.init(data:))
        do {
            switch try await transport.fetchOwned(zone, since: token) {
            case .zoneMissing:
                guard alive(e) else { return false }
                await zoneWentMissing(projection.personID, scope: scope, epoch: e)
                return false
            case .changes(let changes):
                guard alive(e) else { return false }
                try sharingStore.inOneSave {
                    var listed = Set<String>()
                    for r in changes.records where r.name != nil {
                        listed.insert(r.recordName)
                        try sharingStore.recordOwnedCopy(scope, zoneName: zone, recordName: r.recordName,
                                                         contentHash: r.contentHash ?? "", writer: r.writer ?? "",
                                                         pv: Int(r.pv ?? 0))
                    }
                    for d in changes.deletions where ShareRecordName(d.recordName) != nil {
                        try sharingStore.tombstoneOwnedCopy(scope, zoneName: zone, recordName: d.recordName)
                    }
                    if changes.complete { try sharingStore.dropOwnedCopies(scope, zoneName: zone, keeping: listed) }
                    try sharingStore.updateOwnedZone(scope, zoneName: zone) { $0.token = changes.token.data }
                }
                return true
            }
        } catch {
            noteFailure(error, zone: zone, what: "fetch")
            return false
        }
    }

    /// `zoneNotFound` on a fetch or a write: after a refresh, the zone is made again (a new share with no
    /// participants, so nothing reaches anyone until the owner invites again) only if the person is still here and
    /// `shp.<id>` is on the server (which also needs the `Library` zone); else its cache goes. A refresh that does not
    /// go through keeps the cache (from its token on), so the next pass meets the missing zone and decides again.
    func zoneWentMissing(_ personID: UUID, scope: SharingScope, epoch e: Int) async {
        let zone = ShareZoneName.zoneName(personID: personID)
        log.notice("share \(zone, privacy: .public): zone not found")
        try? sharingStore.updateOwnedZone(scope, zoneName: zone) { $0.token = nil }
        guard await refreshForPass(epoch: e) else { return }
        do {
            guard (try? store.person(personID)) != nil, try await transport.personExists(personID) else {
                guard alive(e) else { return }
                try? sharingStore.deleteOwnedZone(scope, zoneName: zone)
                revision += 1
                log.notice("share \(zone, privacy: .public): not made again, the person was removed")
                return
            }
            guard alive(e) else { return }
            try await transport.ensureZone(zone)
            let status = try await transport.ensureZoneShare(zone)
            guard alive(e) else { return }
            try? sharingStore.deleteOwnedZone(scope, zoneName: zone)
            try recordParticipants(scope, zone: zone, status: status)
            log.notice("share \(zone, privacy: .public): made again with a new share")
        } catch {
            noteFailure(error, zone: zone, what: "recreate")
        }
    }

    // MARK: Steps 4 to 6: writes and removals

    /// What a zone's plan sends this pass, after the contested cap, the removal rules and `tooLarge`.
    struct ZoneSends {
        /// `info` and `xr.` saves, in write order.
        var saves: [ShareCopyRecord] = []
        /// `xa.` pointer deletes that go now (once their person's audio share removal went through).
        var audioDeletes: [ShareRecordName] = []
        var recordingDeletes: [ShareRecordName] = []
        /// The plan's records that rest on local intent.
        var localNames: Set<ShareRecordName> = []
    }

    /// A zone's plan, filtered: contested items within the per-launch cap, removals by the removal rules
    /// (`removalsToSend`, which also starts timers and holds), a record left out as too large not sent again until its
    /// content changes.
    func zoneSends(_ plan: ShareZonePlan, _ projection: ShareZoneProjection, scope: SharingScope) -> ZoneSends {
        let zone = projection.zoneName
        var saves = plan.writes.filter { fits($0, zone: zone) }
        for record in plan.contestedWrites
        where fits(record, zone: zone) && admitContested(scope, zone: zone, name: record.name, target: record.contentHash) {
            saves.append(record)
        }
        saves.sort { ShareRecordName.writeOrder($0.name, $1.name) }
        let liveCopies = copies(scope, zone).filter { !$0.value.tombstone && $0.key.hasPrefix("xr.") }.count
        let removals = removalsToSend(plan.removals, personID: projection.personID, zone: zone, liveCopies: liveCopies)
            .filter { removal in
                !removal.contested
                    || admitContested(scope, zone: zone, name: removal.name, target: Self.contestedRemoval)
            }
            .map(\.name)
        return ZoneSends(saves: saves,
                         audioDeletes: removals.filter { if case .audio = $0 { true } else { false } },
                         recordingDeletes: removals.filter { if case .recording = $0 { true } else { false } },
                         localNames: plan.localNames)
    }

    /// Not left out as too large (or its content changed since).
    func fits(_ record: ShareCopyRecord, zone: String) -> Bool {
        tooLarge[zone + "|" + record.name.name] != record.contentHash
    }

    /// The pointers the audio step wants in a zone, decided as every copy is (`ShareOwnerDiff.decide`): created,
    /// overwritten when this device wrote them or they hold an older form (an `xa.` with an asset is rewritten, which
    /// clears the asset), contested within the cap, never over a newer projector's.
    func pointerSaves(_ targets: [ShareCopyRecord], _ projection: ShareZoneProjection, scope: SharingScope,
                      isLocal: (UUID) -> Bool) -> [ShareCopyRecord] {
        let zone = projection.zoneName
        let held = copies(scope, zone)
        var out: [ShareCopyRecord] = []
        for target in targets where fits(target, zone: zone) {
            let local = target.name.recordingID.map(isLocal) ?? false
            switch ShareOwnerDiff.decide(target, row: held[target.name.name], local: local) {
            case .write: out.append(target)
            case .contested:
                if admitContested(scope, zone: zone, name: target.name, target: target.contentHash) { out.append(target) }
            case .none, .skipNewer: break
            }
        }
        return out.sorted { $0.name.name < $1.name.name }
    }

    /// The rest of a zone's sends, in order: pointer saves, then `xa.` deletes, then `xr.` deletes, each at most 200 per
    /// request. Returns what did not go through (a record that failed, or everything after the write stopped).
    func sendRest(_ zone: String, pointers: [ShareCopyRecord], audioDeletes: [ShareRecordName],
                  recordingDeletes: [ShareRecordName], scope: SharingScope, epoch e: Int) async -> Set<ShareRecordName> {
        let steps: [([ShareCopyRecord], [ShareRecordName])] = [
            (pointers, []), ([], audioDeletes), ([], recordingDeletes),
        ]
        var notThrough = Set<ShareRecordName>()
        for (index, (stepSaves, stepDeletes)) in steps.enumerated() where !stepSaves.isEmpty || !stepDeletes.isEmpty {
            let outcome = await write(zone, saves: stepSaves, deletes: stepDeletes, scope: scope, epoch: e)
            notThrough.formUnion(outcome.notThrough)
            if outcome.stopped {
                for (laterSaves, laterDeletes) in steps.dropFirst(index + 1) {
                    notThrough.formUnion(laterSaves.map(\.name) + laterDeletes)
                }
                break
            }
        }
        return notThrough
    }

    /// How a `write` ended: the records that did not go through (failed, or not sent), and whether it stopped (the
    /// zone is missing, iCloud is full, the request failed, or the pass ended) before the end.
    struct WriteOutcome: Equatable {
        var notThrough: Set<ShareRecordName> = []
        var stopped = false
    }

    /// A contested write or delete of `name` toward `target` (the write's content hash, or `contestedRemoval`) may go:
    /// fewer than `contestedCap` this launch toward the same target (then counted). A target other than the one
    /// counted starts the count again, so only a record bouncing between two devices' targets reaches the cap, never
    /// edits made in turn on two owner devices (final review). At the cap it is left alone and logged.
    func admitContested(_ scope: SharingScope, zone: String, name: ShareRecordName, target: String) -> Bool {
        let key = scope.key(zone, name.name)
        if contestedTargets[key] != target {
            contestedTargets[key] = target
            try? sharingStore.clearContested(scope, zoneName: zone, recordName: name.name)
        }
        let count = copies(scope, zone)[name.name]?.contested ?? 0
        guard count < Self.contestedCap else {
            log.notice("share copy contested: \(zone, privacy: .public)/\(name.name, privacy: .public) left alone")
            return false
        }
        _ = try? sharingStore.bumpContested(scope, zoneName: zone, recordName: name.name)
        return true
    }

    /// Writes in requests of at most `requestLimit` records (halved on `.tooLarge`; a record too large alone, or one
    /// the request reports too large by itself, is left out and remembered in `tooLarge`); records each result in
    /// `OwnedCopy`. A retryable failure schedules a pass.
    func write(_ zone: String, saves: [ShareCopyRecord], deletes: [ShareRecordName], scope: SharingScope,
               epoch e: Int) async -> WriteOutcome {
        enum Item { case save(ShareCopyRecord), delete(ShareRecordName) }
        let items = saves.map(Item.save) + deletes.map(Item.delete)
        func name(_ item: Item) -> ShareRecordName {
            switch item { case .save(let r): r.name; case .delete(let n): n }
        }
        var size = max(1, requestLimit)
        var i = 0
        var outcome = WriteOutcome()
        func stop() -> WriteOutcome {
            outcome.notThrough.formUnion(items[i...].map(name))
            outcome.stopped = true
            return outcome
        }
        while i < items.count {
            guard alive(e) else { return stop() }
            let chunk = items[i..<min(i + size, items.count)]
            let chunkSaves = chunk.compactMap { if case .save(let r) = $0 { r } else { nil } }
            let chunkDeletes = chunk.compactMap { if case .delete(let n) = $0 { n } else { nil } }
            let results: [ShareRecordName: ShareWriteResult]
            do {
                results = try await transport.write(zone, saves: chunkSaves, deletes: chunkDeletes)
            } catch ShareTransportError.tooLarge {
                if chunk.count > 1 {
                    size = max(1, chunk.count / 2)
                    log.notice("share write \(zone, privacy: .public): too large, \(size, privacy: .public) per request")
                } else {
                    if case .save(let record) = items[i] { leaveOutTooLarge(record, zone: zone) }
                    i += 1
                }
                continue
            } catch {
                if case ShareTransportError.zoneMissing = error {
                    if let person = ShareZoneName.personID(zoneName: zone) {
                        await zoneWentMissing(person, scope: scope, epoch: e)
                    }
                } else {
                    noteFailure(error, zone: zone, what: "write")
                }
                return stop()
            }
            var ok = true
            for item in chunk {
                switch item {
                case .save(let record):
                    switch results[record.name] {
                    case .saved?:
                        try? sharingStore.recordOwnedCopy(scope, zoneName: zone, recordName: record.name.name,
                                                          contentHash: record.contentHash, writer: record.writer,
                                                          pv: Int(record.pv))
                        wentThrough(scope, zone: zone)
                    case .failed(.tooLarge)?:
                        leaveOutTooLarge(record, zone: zone)
                    case .failed(let error)?:
                        noteFailure(error, zone: zone, what: "write \(record.name.name)")
                        outcome.notThrough.insert(record.name)
                        if error == .quotaExceeded { ok = false }
                    case .deleted?, nil:
                        outcome.notThrough.insert(record.name)
                    }
                case .delete(let name):
                    switch results[name] {
                    case .deleted?:
                        try? sharingStore.tombstoneOwnedCopy(scope, zoneName: zone, recordName: name.name)
                        confirmed[ShareZoneName.personID(zoneName: zone) ?? UUID()]?.remove(name)
                    case .failed(let error)?:
                        noteFailure(error, zone: zone, what: "delete \(name.name)")
                        outcome.notThrough.insert(name)
                    case .saved?, nil:
                        outcome.notThrough.insert(name)
                    }
                }
            }
            log.notice("share write \(zone, privacy: .public): \(chunkSaves.count, privacy: .public) saves, \(chunkDeletes.count, privacy: .public) deletes")
            i += chunk.count
            guard ok else { return stop() }
        }
        return outcome
    }

    /// A record too large even alone: left out, and not sent again this launch until its content changes.
    func leaveOutTooLarge(_ record: ShareCopyRecord, zone: String) {
        tooLarge[zone + "|" + record.name.name] = record.contentHash
        log.error("share write \(zone, privacy: .public): one record is too large, left out")
    }

    /// A write went through: a quota pause of the zone and the retry backoff end.
    func wentThrough(_ scope: SharingScope, zone: String) {
        retryAttempt = 0
        if let row = try? sharingStore.ownedZone(scope, zoneName: zone), row.quotaBlockedUntil != nil {
            try? sharingStore.updateOwnedZone(scope, zoneName: zone) { $0.quotaBlockedUntil = nil }
            revision += 1
        }
    }

    /// Logs a failure (case names and codes only) and reacts: a full iCloud pauses the zone for a day; a retryable one
    /// schedules a pass with backoff.
    func noteFailure(_ error: any Error, zone: String, what: String) {
        guard let error = error as? ShareTransportError else {
            log.error("share \(what, privacy: .public) \(zone, privacy: .public) failed: \(String(describing: type(of: error)), privacy: .public)")
            return
        }
        log.error("share \(what, privacy: .public) \(zone, privacy: .public) failed: \(String(describing: error), privacy: .public)")
        switch error {
        case .quotaExceeded:
            guard let scope else { return }
            try? sharingStore.updateOwnedZone(scope, zoneName: zone) {
                $0.quotaBlockedUntil = clock.now.addingTimeInterval(AudioPolicy.quotaRetry)
            }
            revision += 1
        case .networkUnavailable, .retryable:
            scheduleRetry()
        default:
            break
        }
    }
}
