import Foundation
import os
import TranscribeCore

/// Removals (`sharing.md` "Per person P", step 5), removed people's zones, the sweep, and Remove iCloud Copy.
///
/// A removal deletes the person's copy and any summary they made of it, so only this device's user's own actions remove
/// at once (and an `xa.` delete that removes neither: `ShareRemoval.onlyAudio`). A removal nobody here caused (another device untagged, deleted or merged; or an older build that says
/// nothing about sharing did) waits 10 minutes, for the device whose user acted, and is then held for the owner. The
/// mass brake holds more than 25 recordings' removals over half a zone's copies in one pass. While a person has held
/// removals nothing is removed for them, until `confirmRemovals` or `keepRemovals`; a removal this device's user causes
/// meanwhile waits apart (`waitingLocal`) and goes as theirs once the owner answered, whatever the answer.
extension ShareOwnerCoordinator {
    /// The removals that go now for one person's zone, out of those the diff found; the rest wait, or are held.
    func removalsToSend(_ due: [ShareRemoval], personID: UUID, zone: String, liveCopies: Int) -> [ShareRemoval] {
        let now = clock.now
        let dueNames = Set(due.map(\.name))
        var pending = Dictionary(due.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })

        // Timers of removals no longer due go.
        let prefix = zone + "|"
        for key in removalDueSince.keys where key.hasPrefix(prefix)
            && !dueNames.contains(where: { prefix + $0.name == key }) {
            removalDueSince[key] = nil
        }
        // Kept for this launch: never removed (forgotten once no longer due).
        if let k = kept[personID] {
            let still = k.intersection(dueNames)
            kept[personID] = still.isEmpty ? nil : still
            for name in still { pending[name] = nil }
        }
        // Confirmed by the owner: they go, uncontested.
        var go: [ShareRemoval] = []
        if let c = confirmed[personID] {
            let still = c.intersection(dueNames)
            confirmed[personID] = still.isEmpty ? nil : still
            for name in still.sorted(by: { $0.name < $1.name }) {
                if var r = pending.removeValue(forKey: name) {
                    r.contested = false
                    go.append(r)
                }
            }
        }
        // The user's own removals that waited for an answer about held ones are still theirs.
        if let w = waitingLocal[personID] {
            let still = w.intersection(dueNames)
            waitingLocal[personID] = still.isEmpty ? nil : still
            for name in still { pending[name]?.local = true }
        }
        // While some are held, nothing else is removed for the person: new ones nobody here caused join the held set,
        // the user's own wait apart for the owner's answer.
        if let h = held[personID] {
            let mine = pending.values.filter { $0.goesNow && !h.contains($0.name) }.map(\.name)
            if !mine.isEmpty { waitingLocal[personID, default: []].formUnion(mine) }
            let still = h.intersection(dueNames).union(pending.values.filter { !$0.goesNow }.map(\.name))
            let brake = heldByBrake[personID]?.intersection(still) ?? []
            heldByBrake[personID] = brake.isEmpty ? nil : brake
            held[personID] = still.isEmpty ? nil : still
            return go
        }
        var local = pending.values.filter(\.goesNow).sorted { $0.name.name < $1.name.name }
        var toHold = Set<ShareRecordName>()
        var byBrake = Set<ShareRecordName>()
        for removal in pending.values where !removal.goesNow {
            let key = prefix + removal.name.name
            let since = removalDueSince[key] ?? now
            removalDueSince[key] = since
            if now.timeIntervalSince(since) >= Self.remoteRemovalWait { toHold.insert(removal.name) }
        }
        let localRecordings = Set(local.compactMap { r -> UUID? in
            guard r.local, case .recording(let id) = r.name else { return nil }
            return id
        })
        if localRecordings.count > Self.brakeMinimum,
           Double(localRecordings.count) > Self.brakeFraction * Double(liveCopies) {
            log.notice("share \(zone, privacy: .public): \(localRecordings.count, privacy: .public) of \(liveCopies, privacy: .public) copies would go in one pass: held")
            // The copies (and their audio) are held; an audio-only delete is no copy and goes on as below, so a held
            // set never holds audio alone and the prompt's "Stop sharing" is always what happens (final review).
            byBrake = Set(local.filter { !$0.onlyAudio }.map(\.name))
            toHold.formUnion(byBrake)
            local = local.filter(\.onlyAudio)
        }
        guard toHold.isEmpty else {
            // The user's own removals of this pass, and audio-only ones, wait apart (the brake's are held above).
            if !local.isEmpty { waitingLocal[personID, default: []].formUnion(local.map(\.name)) }
            for name in toHold { removalDueSince[prefix + name.name] = nil }
            heldByBrake[personID] = byBrake.isEmpty ? nil : byBrake
            held[personID] = toHold
            log.notice("share \(zone, privacy: .public): \(toHold.count, privacy: .public) removals held for the owner")
            return go
        }
        return go + local
    }

    /// For a zone this pass does not write to (paused for a full iCloud, its fetch failed): the recordings whose `xa.`
    /// delete `removalsToSend` would let go now, from the zone's cache, starting no timer and holding nothing. Their
    /// person leaves those audio shares now and the pointer delete waits for the zone: less access, never more. A
    /// removal that is kept, held, waiting for the owner's answer, nobody here caused, or that the brake would hold
    /// keeps its place.
    func audioRemovalsThatWouldGo(_ projection: ShareZoneProjection, scope: SharingScope,
                                  isLocal: (UUID) -> Bool) -> Set<UUID> {
        let zone = projection.zoneName, person = projection.personID, prefix = zone + "|", now = clock.now
        let cache = copies(scope, zone)
        let keptNames = kept[person] ?? [], confirmedNames = confirmed[person] ?? []
        let waiting = waitingLocal[person] ?? []
        var pending: [ShareRemoval] = []
        var go: [ShareRemoval] = []
        for var removal in ShareOwnerDiff.plan(projection, copies: cache, isLocal: isLocal).removals
        where !keptNames.contains(removal.name) {
            if confirmedNames.contains(removal.name) {
                removal.contested = false
                go.append(removal)
            } else {
                if waiting.contains(removal.name) { removal.local = true }
                pending.append(removal)
            }
        }
        if held[person] == nil {
            let local = pending.filter(\.goesNow)
            let wouldHold = pending.contains { r in
                !r.goesNow && removalDueSince[prefix + r.name.name].map { now.timeIntervalSince($0) >= Self.remoteRemovalWait } == true
            }
            let localRecordings = Set(local.compactMap { r -> UUID? in
                guard r.local, case .recording(let id) = r.name else { return nil }
                return id
            })
            let liveCopies = cache.filter { !$0.value.tombstone && $0.key.hasPrefix("xr.") }.count
            let brake = localRecordings.count > Self.brakeMinimum
                && Double(localRecordings.count) > Self.brakeFraction * Double(liveCopies)
            if !wouldHold, !brake { go += local }
        }
        return Set(go.compactMap { r -> UUID? in
            guard case .audio(let id) = r.name,
                  !r.contested || (cache[r.name.name]?.contested ?? 0) < Self.contestedCap else { return nil }
            return id
        })
    }

    // MARK: Removed people

    /// The zones of people no longer here whose `shp.` delete has been acknowledged (no state row left; a held or
    /// parked delete keeps its row, so Restore still finds the zone).
    func removedPeoplesZones(_ scope: SharingScope) -> [String] {
        guard let sync else { return [] }
        let people = Set(((try? store.people()) ?? []).map(\.id))
        return ((try? sharingStore.ownedZones(scope)) ?? []).compactMap { zone in
            guard let id = ShareZoneName.personID(zoneName: zone.zoneName), !people.contains(id) else { return nil }
            let name = SyncRecordID(type: .sharePerson, entityID: id).recordName
            return (try? sync.detector.stateRow(named: name)) == nil ? zone.zoneName : nil
        }
    }

    /// The zones of removed people (`removedPeoplesZones`) go (`zoneNotFound` counts as done), each only once the
    /// person left every audio share (`removeFromAudioShares`): their pointers go with the zone.
    func deleteZonesOfRemovedPeople(_ zones: [String], scope: SharingScope, audio: AudioStep, epoch e: Int) async {
        for zone in zones {
            guard let id = ShareZoneName.personID(zoneName: zone) else { continue }
            guard await removeFromAudioShares(zone: zone, step: audio, epoch: e) else {
                guard alive(e) else { return }
                continue
            }
            guard alive(e) else { return }
            do {
                try await transport.deleteShareZone(zone)
            } catch {
                noteFailure(error, zone: zone, what: "zone delete")
                continue
            }
            try? sharingStore.deleteOwnedZone(scope, zoneName: zone)
            heldByBrake[id] = nil
            held[id] = nil
            confirmed[id] = nil
            kept[id] = nil
            waitingLocal[id] = nil
            revision += 1
            log.notice("share \(zone, privacy: .public): deleted, the person was removed")
            guard alive(e) else { return }
        }
    }

    // MARK: Sweep

    /// The daily sweep is due (it also reads every audio share from nil, `reconcileAudio`).
    var sweepDue: Bool {
        let now = clock.now
        guard let last = settings.shareOwnerLastSweep, last <= now else { return true }
        return now.timeIntervalSince(last) >= Self.sweepInterval
    }

    /// At most daily: share zones over a day old whose person is not here are deleted only when the server has no
    /// `shp.<id>` either (a by-id check); a missing `Library` zone aborts the sweep. (The same pass's audio step read
    /// every audio share from nil and deleted those nobody is kept on, or whose blob is gone.)
    func sweepIfDue(_ scope: SharingScope, people: Set<UUID>, epoch e: Int) async {
        let now = clock.now
        guard sweepDue else { return }
        do {
            let zones = try await transport.listOwnedShareZones()
            guard alive(e) else { return }
            var deleted = 0
            for zone in zones where !people.contains(zone.personID) {
                guard let created = zone.created, now.timeIntervalSince(created) > Self.sweepMinimumAge else { continue }
                let exists = try await transport.personExists(zone.personID)
                guard alive(e) else { return }
                guard !exists else { continue }
                try await transport.deleteShareZone(zone.zoneName)
                try? sharingStore.deleteOwnedZone(scope, zoneName: zone.zoneName)
                deleted += 1
                log.notice("share sweep: deleted \(zone.zoneName, privacy: .public), no person on the server")
                guard alive(e) else { return }
            }
            settings.shareOwnerLastSweep = now
            log.notice("share sweep: \(zones.count, privacy: .public) zones, \(deleted, privacy: .public) deleted")
        } catch ShareTransportError.zoneMissing {
            log.notice("share sweep aborted: the Library zone is missing")
        } catch {
            noteFailure(error, zone: "", what: "sweep")
        }
    }

    // MARK: Remove iCloud Copy

    /// Remove iCloud Copy, before the `Library` zone goes (`SyncCoordinator.disable(removeCloudCopy:)`): no pass starts,
    /// the pass in flight ends, every audio share is deleted (so nobody keeps the audio once their pointer goes), then
    /// every `Share-` zone. A failure throws (the caller leaves the `Library` zone and the switch as they are) and ends
    /// the removal.
    func beginRemoval() async throws {
        removing = true
        await stopAndWait()
        let scope = self.scope
        do {
            try await deleteEveryAudioShare()
            let zones = try await transport.listOwnedShareZones()
            for zone in zones {
                try await transport.deleteShareZone(zone.zoneName)
                if let scope { try? sharingStore.deleteOwnedZone(scope, zoneName: zone.zoneName) }
            }
            if let scope {
                for zone in (try? sharingStore.ownedZones(scope)) ?? [] {
                    try? sharingStore.deleteOwnedZone(scope, zoneName: zone.zoneName)
                }
            }
            log.notice("share zones removed from iCloud: \(zones.count, privacy: .public)")
        } catch {
            log.error("removing share zones failed: \(String(describing: error), privacy: .public)")
            endRemoval()
            throw error
        }
    }

    /// After the `Library` zone was deleted: one more listing, and what it finds goes (best effort), for another
    /// device's pass that made a zone meanwhile.
    func removeListedAfterZoneDelete() async {
        do {
            let zones = try await transport.listOwnedShareZones()
            for zone in zones { try await transport.deleteShareZone(zone.zoneName) }
            if !zones.isEmpty { log.notice("share zones removed after the Library zone: \(zones.count, privacy: .public)") }
        } catch {
            log.error("listing share zones after the Library zone failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// The removal ended (done or failed): passes may run again once sync runs.
    func endRemoval() {
        removing = false
        heldByBrake = [:]
        held = [:]
        confirmed = [:]
        kept = [:]
        waitingLocal = [:]
        removalDueSince = [:]
        revision += 1
    }
}
