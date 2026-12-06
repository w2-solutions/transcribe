import Foundation
import os
import TranscribeCore

/// Shared audio, kept once (`one-copy` design, sections 1 and 2, C to L, U and V): a recording shared at the audio level
/// gets one record-level share `as.<id>` on its blob `af.<id>` in the owner's `Audio` zone, and each person on that
/// share gets an `xa.<id>` pointer (its link and what the audio is, never an asset) in their zone. Nothing is uploaded
/// here: `AudioSync` keeps the blob, uploading or moving a recording sharing asks for (`sharingDemand`).
///
/// The privacy line every step keeps: a person is on an audio share, and holds a pointer, only for a recording they get
/// at the audio level (or whose pointer is held for the owner), and a removal reaches the server before the pointer
/// goes. So, in every pass:
/// - participants are removed before any are added, and a pointer delete goes only after its person's removal went
///   through (or the share is gone); a failed removal keeps the pointer, to be tried again;
/// - a participant is added before their pointer is written; a pointer is written only for someone on the share;
/// - adds come only from the target (the add set D), keeps from the target and the live pointers (the keep set K);
/// - a participant the pass cannot identify is removed only once every person's zone share was read this launch, and
///   a share whose participants cannot be identified is never changed one person at a time: it is rebuilt.
/// A stop between any two steps therefore leaves less access, never more.
extension ShareOwnerCoordinator {
    /// What the audio step decided for the zones the pass works on.
    struct AudioStep {
        /// The pointers each person should hold now (person → targets): only recordings whose share lists them.
        var pointers: [UUID: [ShareCopyRecord]] = [:]
        /// Pointer deletes that must wait (person → recordings): their person's removal did not go through.
        var blocked: [UUID: Set<UUID>] = [:]
        /// The keep set per recording, for the zones of removed people (`deleteZonesOfRemovedPeople`).
        var keep: [UUID: Set<ShareParticipantIdentity>] = [:]
        /// Every share was read and reconciled with every identity known and nothing failed: no participant is left on
        /// a share outside its keep set.
        var complete = false
        /// The step read the shares this pass (`audioShares` is current).
        var read = false
    }

    // MARK: Identities

    /// The person's identity from their zone share: its one accepted participant's, when the share is not changed
    /// outside Transcribe; nil otherwise (no share, nobody or more than one, pending, unreadable, paused).
    static func identity(of status: ShareStatus?) -> ShareParticipantIdentity? {
        guard let status, !status.isChangedOutside else { return nil }
        let others = status.others
        guard others.count == 1, let only = others.first, only.acceptance == .accepted else { return nil }
        return only.identity
    }

    /// Remembers what the zone's share says about its person (in memory, this launch, this scope).
    func noteIdentity(_ scope: SharingScope, zone: String, status: ShareStatus?) {
        resetAudioMemoryIfNeeded(scope)
        identityRead.insert(zone)
        identityFresh.insert(zone)
        zoneIdentities[zone] = Self.identity(of: status)
    }

    /// The audio memory belongs to one (account, environment): another one forgets it.
    func resetAudioMemoryIfNeeded(_ scope: SharingScope) {
        guard audioMemoryScope != scope else { return }
        audioMemoryScope = scope
        forgetAudioMemory()
    }

    func forgetAudioMemory() {
        identityRead = []
        identityFresh = []
        zoneIdentities = [:]
        audioShares = nil
        audioSharesToken = nil
        audioShareFull = []
    }

    /// The person's identity as read this launch; nil when not read yet or when it says nobody.
    func identity(zone: String) -> ShareParticipantIdentity? {
        identityRead.contains(zone) ? zoneIdentities[zone] ?? nil : nil
    }

    /// The `xa.` pointers the zone's cache holds live, by recording.
    func livePointers(_ scope: SharingScope, _ zone: String) -> [UUID: OwnedRecordState] {
        var out: [UUID: OwnedRecordState] = [:]
        for (name, row) in copies(scope, zone) where !row.tombstone {
            if case .audio(let id)? = ShareRecordName(name) { out[id] = row }
        }
        return out
    }

    /// The marker's descriptor of a recording whose blob is on the server: what its pointers say.
    func audioDescriptor(_ id: UUID) -> AudioDescriptor? {
        guard let f = sync?.audio?.audioRow(id)?.audioFacts, f.marker == .onServer else { return nil }
        return f.descriptor
    }

    // MARK: The shares

    /// The `Audio` zone's shares now: its changes since the token merged into the snapshot (every share from nil when
    /// `fromNil`, or on the first read of the launch). No `Audio` zone means no share. Nil when the read failed.
    func readAudioShares(fromNil: Bool, epoch e: Int) async -> [UUID: AudioShareState]? {
        do {
            let changes = try await transport.fetchAudioShares(since: fromNil ? nil : audioSharesToken)
            guard alive(e) else { return nil }
            var shares = changes.complete ? [:] : (audioShares ?? [:])
            for id in changes.deleted { shares[id] = nil }
            shares.merge(changes.shares) { _, new in new }
            audioShares = shares
            audioSharesToken = changes.token
            return shares
        } catch ShareTransportError.zoneMissing {
            guard alive(e) else { return nil }
            audioShares = [:]
            audioSharesToken = nil
            return [:]
        } catch {
            noteAudioFailure(error, what: "audio shares read", zones: [])
            return nil
        }
    }

    /// The audio step (`one-copy` design, section 2 C to L, and K every pass). `projections` are every person's;
    /// `ready` the people whose zone this pass writes to; `leaving` the recordings whose pointer delete the removal
    /// rules let go, by person (for a zone not written to, the delete waits but the place on the share goes); `sweep` reads every share from nil and deletes those whose blob is gone.
    func reconcileAudio(_ projections: [ShareZoneProjection], ready: Set<UUID>, leaving: [UUID: Set<UUID>],
                        scope: SharingScope, sweep: Bool, mustRead: Bool, epoch e: Int) async -> AudioStep {
        resetAudioMemoryIfNeeded(scope)
        var step = AudioStep()
        var fullRead = projections.allSatisfy { identityRead.contains($0.zoneName) }
        var sets = audioSets(projections, ready: ready, leaving: leaving, scope: scope)
        step.keep = sets.keep
        // Sharing's demand: the recordings someone with an identity gets at the audio level, not yet in `Audio`.
        if let audio = sync?.audio {
            let ids = Set(sets.wanted.keys)
            audio.removeSharingDemand(audio.sharingDemand.subtracting(ids))
            let missing = ids.filter { !audio.isInAudioZone($0) }
            if !missing.isEmpty { audio.addSharingDemand(missing) }
        }

        let relevant = mustRead || sweep || !sets.wanted.isEmpty || sets.anyLive
            || leaving.values.contains { !$0.isEmpty } || !(audioShares ?? [:]).isEmpty
        guard relevant else {
            step.complete = fullRead && audioShares != nil
            return step
        }
        guard var shares = await readAudioShares(fromNil: sweep || audioShares == nil, epoch: e) else {
            // Nothing known: every pointer delete waits for its removal.
            for (person, ids) in leaving where !ids.isEmpty { step.blocked[person] = ids }
            return step
        }
        step.read = true
        // An add, or a removal of someone not leaving, rests on identities read in this pass: the zones it depends on
        // that were read earlier this launch are read again first (another owner device may have seen an acceptance
        // or a removal since). A read that fails leaves its person out of the adds and stops such removals.
        let removing = shares.contains { r, share in
            !share.identities.subtracting(sets.keep[r] ?? []).isEmpty
                || (share.hasUnreadableIdentity && share.others.count > (sets.keep[r]?.count ?? 0))
        }
        var stale = Set<String>()
        for p in projections where !identityFresh.contains(p.zoneName) {
            let adding = identity(zone: p.zoneName).map { id in p.audioRecordingIDs.contains { r in
                sets.add[r]?.contains(id) == true && shares[r]?.identities.contains(id) != true
            } } ?? false
            if adding || removing { stale.insert(p.zoneName) }
        }
        if !stale.isEmpty {
            for p in projections where stale.contains(p.zoneName) {
                guard alive(e) else { return step }
                if await readParticipants(zone: p.zoneName, person: p.personID, scope: scope, epoch: e) == .failed {
                    fullRead = false
                }
            }
            guard alive(e) else { return step }
            sets = audioSets(projections, ready: ready, leaving: leaving, scope: scope)
            for p in projections where !identityFresh.contains(p.zoneName) {
                guard let id = identity(zone: p.zoneName) else { continue }
                for r in p.audioRecordingIDs { sets.add[r]?.remove(id) }
            }
            step.keep = sets.keep
        }
        let wanted = sets.wanted, keep = sets.keep, add = sets.add
        var failed = false
        let leavers = Dictionary(grouping: projections.filter { !(leaving[$0.personID] ?? []).isEmpty }
            .flatMap { p in (leaving[p.personID] ?? []).map { ($0, p) } }, by: \.0).mapValues { $0.map(\.1) }
        let ids = Set(shares.keys).union(add.filter { !$0.value.isEmpty }.keys).union(leavers.keys)
        for r in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard alive(e) else { return step }
            let d = add[r] ?? [], k = keep[r] ?? []
            let leavingPeople = leavers[r] ?? []
            func block() {
                for p in leavingPeople { step.blocked[p.personID, default: []].insert(r) }
            }
            // A blob gone from the server (no marker, or its delete under way): its share goes too (the sweep).
            if sweep, shares[r] != nil, let audio = sync?.audio, blobGone(r, audio) {
                if await deleteShare(r, &shares, epoch: e) { continue }
                failed = true
                block()
                continue
            }
            var share = shares[r]
            if share?.hasUnreadableIdentity == true, let current = share {
                // Never changed one person at a time: rebuilt when it needs any change (design, section 2 L).
                let newcomer = (wanted[r] ?? []).contains { p in
                    guard ready.contains(p.personID), let url = current.url, let descriptor = audioDescriptor(r) else {
                        return false
                    }
                    let target = ShareProjector.audioPointer(recordingID: r, url: url, descriptor: descriptor,
                                                             writer: p.info.writer)
                    return livePointers(scope, p.zoneName)[r]?.contentHash != target.contentHash
                }
                let needsChange = !leavingPeople.isEmpty || newcomer
                    || (fullRead && (k.isEmpty || current.others.count > k.count))
                guard needsChange else { continue }
                log.notice("audio share as.\(r.uuidString, privacy: .public): participants unreadable, rebuilt")
                guard await deleteShare(r, &shares, epoch: e) else {
                    failed = true
                    block()
                    continue
                }
                share = nil
            }
            if share == nil {
                guard !d.isEmpty, !audioShareFull.contains(r) else { continue }
                guard sync?.audio?.isInAudioZone(r) == true else { continue }   // demand asked for above
                do {
                    share = try await transport.ensureAudioShare(r)
                    guard alive(e) else { return step }
                    shares[r] = share
                    log.notice("audio share as.\(r.uuidString, privacy: .public): created")
                } catch ShareTransportError.notFound {
                    log.notice("audio share as.\(r.uuidString, privacy: .public): af. not in the Audio zone, wanted again")
                    sync?.audio?.addSharingDemand([r])
                    continue
                } catch {
                    noteAudioFailure(error, what: "audio share create", zones: zones(of: wanted[r] ?? [], ready: ready))
                    continue
                }
            }
            guard var current = share else { continue }

            // 1. Removals first: anyone outside the keep set once every identity is known, and the leaving people
            //    whose identity is known in any case.
            var remove = Set<ShareParticipantIdentity>()
            if fullRead { remove = current.identities.subtracting(k) }
            for p in leavingPeople {
                if let id = identity(zone: p.zoneName) {
                    if !k.contains(id), current.identities.contains(id) { remove.insert(id) }
                } else if !fullRead {
                    // Who they are is not known this launch yet: their pointer stays until it is.
                    step.blocked[p.personID, default: []].insert(r)
                }
            }
            if !remove.isEmpty {
                do {
                    current = try await transport.setAudioShareParticipants(
                        r, add: [], remove: remove.sorted { $0.userRecordName < $1.userRecordName })
                    guard alive(e) else { return step }
                    shares[r] = current
                    log.notice("audio share as.\(r.uuidString, privacy: .public): \(remove.count, privacy: .public) removed")
                } catch ShareTransportError.notFound {
                    guard alive(e) else { return step }
                    shares[r] = nil   // the share is gone: nobody is on it
                    continue
                } catch {
                    noteAudioFailure(error, what: "audio share removal", zones: [])
                    failed = true
                    block()
                    continue
                }
            }
            // Nobody kept: the share goes (its root stays).
            if fullRead, k.isEmpty, current.others.isEmpty {
                if !(await deleteShare(r, &shares, epoch: e)) { failed = true }
                continue
            }
            // 2. Adds, from the target only.
            var added = Set<ShareParticipantIdentity>()
            let toAdd = d.subtracting(current.identities)
            if !toAdd.isEmpty, !audioShareFull.contains(r) {
                if let after = await addParticipants(r, toAdd, wanted: wanted[r] ?? [], ready: ready, epoch: e) {
                    current = after.share
                    added = after.added
                    shares[r] = current
                }
                guard alive(e) else { return step }
            }
            // 3. Pointers, for the people on the share.
            guard let url = current.url, let descriptor = audioDescriptor(r) else { continue }
            let on = current.identities.union(added)
            for p in wanted[r] ?? [] where ready.contains(p.personID) {
                guard let id = identity(zone: p.zoneName), on.contains(id) else { continue }
                step.pointers[p.personID, default: []].append(
                    ShareProjector.audioPointer(recordingID: r, url: url, descriptor: descriptor, writer: p.info.writer))
            }
        }
        audioShares = shares
        step.complete = fullRead && !failed
        return step
    }

    /// The recording's blob is no longer on the server as this device knows it: no audio row, or its delete under way.
    private func blobGone(_ r: UUID, _ audio: AudioSync) -> Bool {
        guard let row = audio.audioRow(r) else { return true }
        return row.audioFacts?.marker == .deleting
    }

    /// Who gets what, from the identities as read: `wanted` (recording → people with an identity who get its audio),
    /// the keep set K and the add set D (`one-copy` design, section 2 K), and whether any zone holds a live pointer.
    struct AudioSets {
        var wanted: [UUID: [ShareZoneProjection]] = [:]
        var keep: [UUID: Set<ShareParticipantIdentity>] = [:]
        var add: [UUID: Set<ShareParticipantIdentity>] = [:]
        var anyLive = false
    }

    func audioSets(_ projections: [ShareZoneProjection], ready: Set<UUID>, leaving: [UUID: Set<UUID>],
                   scope: SharingScope) -> AudioSets {
        var sets = AudioSets()
        for p in projections {
            let live = livePointers(scope, p.zoneName)
            if !live.isEmpty { sets.anyLive = true }
            guard let id = identity(zone: p.zoneName) else { continue }
            for r in p.audioRecordingIDs {
                sets.wanted[r, default: []].append(p)
                sets.keep[r, default: []].insert(id)
                if ready.contains(p.personID) { sets.add[r, default: []].insert(id) }
            }
            // A live pointer keeps its place while its delete does not go (held, kept, waiting, or its removal not due).
            for r in live.keys where leaving[p.personID]?.contains(r) != true { sets.keep[r, default: []].insert(id) }
        }
        return sets
    }

    /// Adds `identities` to `as.<r>`: all in one save, or one at a time once the share is full (the rest are left
    /// out for this launch: `audio share full`). Nil when nothing could be added.
    private func addParticipants(_ r: UUID, _ identities: Set<ShareParticipantIdentity>,
                                 wanted: [ShareZoneProjection], ready: Set<UUID>,
                                 epoch e: Int) async -> (share: AudioShareState, added: Set<ShareParticipantIdentity>)? {
        let sorted = identities.sorted { $0.userRecordName < $1.userRecordName }
        let zones = zones(of: wanted.filter { p in identity(zone: p.zoneName).map(identities.contains) ?? false },
                          ready: ready)
        do {
            let share = try await transport.setAudioShareParticipants(r, add: sorted, remove: [])
            guard alive(e) else { return nil }
            log.notice("audio share as.\(r.uuidString, privacy: .public): \(sorted.count, privacy: .public) added")
            return (share, identities)
        } catch ShareTransportError.tooManyParticipants {
            guard alive(e) else { return nil }
            var last: AudioShareState?
            var added = Set<ShareParticipantIdentity>()
            for id in sorted {
                do {
                    last = try await transport.setAudioShareParticipants(r, add: [id], remove: [])
                    guard alive(e) else { return nil }
                    added.insert(id)
                } catch ShareTransportError.tooManyParticipants {
                    break
                } catch {
                    noteAudioFailure(error, what: "audio share add", zones: zones)
                    break
                }
            }
            audioShareFull.insert(r)
            log.notice("audio share full: as.\(r.uuidString, privacy: .public), \(sorted.count - added.count, privacy: .public) left out")
            return last.map { ($0, added) }
        } catch ShareTransportError.notFound {
            // The share went meanwhile, or someone could not be looked up: read again at the next pass.
            log.notice("audio share as.\(r.uuidString, privacy: .public): add found nothing to add to")
            audioSharesToken = nil
            return nil
        } catch {
            noteAudioFailure(error, what: "audio share add", zones: zones)
            return nil
        }
    }

    /// Deletes `as.<r>` (gone counts as done). False when it failed.
    func deleteShare(_ r: UUID, _ shares: inout [UUID: AudioShareState], epoch e: Int) async -> Bool {
        do {
            try await transport.deleteAudioShare(r)
            shares[r] = nil
            audioShares?[r] = nil
            audioShareFull.remove(r)
            log.notice("audio share as.\(r.uuidString, privacy: .public): deleted")
            return true
        } catch {
            noteAudioFailure(error, what: "audio share delete", zones: [])
            return false
        }
    }

    /// The zones of `people` the pass works on.
    private func zones(of people: [ShareZoneProjection], ready: Set<UUID>) -> [String] {
        people.filter { ready.contains($0.personID) }.map(\.zoneName)
    }

    /// Logs a failed audio share request (case names and codes only) and reacts: a full iCloud pauses the zones of the
    /// people it was for, as a write does (`noteFailure`); a retryable or unclassified (`.other`) one schedules a pass.
    func noteAudioFailure(_ error: any Error, what: String, zones: [String]) {
        guard let error = error as? ShareTransportError else {
            log.error("\(what, privacy: .public) failed: \(String(describing: type(of: error)), privacy: .public)")
            return
        }
        log.error("\(what, privacy: .public) failed: \(String(describing: error), privacy: .public)")
        switch error {
        case .quotaExceeded:
            guard let scope else { return }
            for zone in zones {
                try? sharingStore.updateOwnedZone(scope, zoneName: zone) {
                    $0.quotaBlockedUntil = clock.now.addingTimeInterval(AudioPolicy.quotaRetry)
                }
            }
            revision += 1
        case .networkUnavailable, .retryable, .other:
            scheduleRetry()
        default:
            break
        }
    }

    // MARK: People removed and Remove iCloud Copy

    /// Before a removed person's zone goes (`one-copy` design, section 2 H): their identity, read from the zone share
    /// now (else as read this launch), leaves every audio share that lists it, unless someone kept has the same one. A
    /// person whose identity is not known waits for a pass whose audio step left nobody outside a keep set. False when
    /// the zone must stay for now.
    func removeFromAudioShares(zone: String, step: AudioStep, epoch e: Int) async -> Bool {
        var id = identity(zone: zone)
        if let status = try? await transport.shareStatus(zone), let fresh = Self.identity(of: status) { id = fresh }
        guard alive(e) else { return false }
        if audioShares == nil, await readAudioShares(fromNil: true, epoch: e) == nil { return false }
        guard var shares = audioShares else { return false }
        guard let id else {
            if step.complete || shares.values.allSatisfy({ $0.others.isEmpty }) { return true }
            log.notice("share \(zone, privacy: .public): zone delete waits, audio access not yet confirmed removed")
            return false
        }
        for (r, share) in shares.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard alive(e) else { return false }
            if share.hasUnreadableIdentity, !(step.keep[r] ?? []).contains(id) {
                // Who is on it cannot be told apart: the share goes; a later pass makes it again for those kept.
                guard await deleteShare(r, &shares, epoch: e) else { return false }
                continue
            }
            guard share.identities.contains(id), !(step.keep[r] ?? []).contains(id) else { continue }
            do {
                let after = try await transport.setAudioShareParticipants(r, add: [], remove: [id])
                guard alive(e) else { return false }
                shares[r] = after
                log.notice("share \(zone, privacy: .public): removed from audio share as.\(r.uuidString, privacy: .public)")
                if after.others.isEmpty, (step.keep[r] ?? []).isEmpty, await deleteShare(r, &shares, epoch: e) {
                    continue
                }
            } catch ShareTransportError.notFound {
                shares[r] = nil
            } catch {
                noteAudioFailure(error, what: "audio share removal", zones: [])
                audioShares = shares
                return false
            }
        }
        audioShares = shares
        return true
    }

    /// Stop Sharing with sync off: the person's identity (their zone share now, else as read this launch) leaves every
    /// audio share that lists it before their zone goes. A failure throws, and nothing else changes.
    func removeFromAudioSharesWithSyncOff(zone: String) async throws {
        var id = identity(zone: zone)
        do {
            if let status = try await transport.shareStatus(zone), let fresh = Self.identity(of: status) { id = fresh }
        } catch ShareTransportError.zoneMissing {
            // No zone: nothing of theirs to remove (a zone goes only after its person left the audio shares).
        }
        guard let id else { return }
        let changes: AudioSharesChanges
        do {
            changes = try await transport.fetchAudioShares(since: nil)
        } catch ShareTransportError.zoneMissing {
            return
        }
        for (r, share) in changes.shares where share.identities.contains(id) || share.hasUnreadableIdentity {
            if share.hasUnreadableIdentity {
                try await transport.deleteAudioShare(r)
            } else {
                do {
                    _ = try await transport.setAudioShareParticipants(r, add: [], remove: [id])
                } catch ShareTransportError.notFound {
                    continue
                }
            }
        }
        audioShares = nil
        audioSharesToken = nil
    }

    /// Remove iCloud Copy, before any `Share-` zone goes: every audio share is deleted, so nobody keeps access to the
    /// audio through a share whose pointer has gone. A failure throws.
    func deleteEveryAudioShare() async throws {
        let changes: AudioSharesChanges
        do {
            changes = try await transport.fetchAudioShares(since: nil)
        } catch ShareTransportError.zoneMissing {
            return
        }
        for r in changes.shares.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            try await transport.deleteAudioShare(r)
        }
        if !changes.shares.isEmpty {
            log.notice("audio shares removed from iCloud: \(changes.shares.count, privacy: .public)")
        }
        audioShares = nil
        audioSharesToken = nil
    }
}
