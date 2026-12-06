import Foundation
import os
import TranscribeCore

/// The recipient's fetch (`sharing.md` "A fetch", "Applying a page", "Only explicit server signals remove"): the
/// shared database's changes since its cursor, then each changed sender's zone, page by page, into `Sharing.store`.
///
/// Removals come only from a zone deleted (or purged) in the shared database's feed, a probe that says `.gone`, a
/// record deleted in a zone's feed, or a complete from-nil zone fetch that no longer lists a copy. A failed or partial
/// fetch, a network error, a sign-out, an account or an environment change removes nothing. The account is read again
/// after the shared database's fetch and before every removal: one that changed mid-fetch ends the fetch with nothing
/// removed or saved, and another fetch follows (for the new account).
extension SharedWithMeCoordinator {
    /// One fetch: the account, the gates, the subscription, the shared database and the zones it names.
    func fetchOnce() async {
        accountChangedMidFetch = false
        guard mightFetch else {
            gatedFetches += 1
            return
        }
        guard let hash = await transport.accountHash() else {
            // No readable account (signed out, or iCloud not ready): the last pair's copies stay as they are.
            if !signedOut { signedOut = true }
            revision += 1
            log.notice("shared fetch: no account")
            return
        }
        if signedOut { signedOut = false }
        let scope = SharingScope(accountHash: hash, environment: environment())
        show(scope)
        guard mayFetch(scope) else {
            gatedFetches += 1
            return
        }
        // Saved once per launch and pair; a failed save is tried again at the next fetch.
        if !subscribed.contains(scope), await transport.ensureSharedSubscription() {
            subscribed.insert(scope)
        }
        databaseFetches += 1
        if await fetchDatabase(scope) {
            retryAttempt = 0
            acceptedUnfetched = false
        }
        refreshSenders()
        pumpDownloads()
    }

    /// The shared database's changes, then every zone they name, every zone a from-nil listing left out probed, and
    /// every sender whose zone has no token yet. The cursor is saved only when all of it went through (so a zone whose
    /// fetch failed is listed again next time) and, after a from-nil listing, only once every probe said `.gone` or
    /// `.present`. Returns whether it all went through.
    func fetchDatabase(_ scope: SharingScope) async -> Bool {
        let saved = (try? sharingStore.sharedDatabaseToken(scope)).flatMap { $0 }
        var fromNil = saved == nil
        var result: SharedDatabaseFetchResult
        do {
            result = try await transport.fetchSharedDatabase(since: saved.map(ShareChangeToken.init(data:)))
            if case .tokenExpired = result {
                log.notice("shared database: token expired, from nil")
                fromNil = true
                result = try await transport.fetchSharedDatabase(since: nil)
            }
        } catch {
            noteFailure(error, what: "shared database")
            return false
        }
        guard case .changes(let changes) = result else {
            noteFailure(ShareTransportError.retryable(retryAfter: nil), what: "shared database (expired twice)")
            return false
        }
        // The changes are this account's only if it is still signed in: nothing below runs otherwise.
        guard await accountStill(scope) else { return false }
        var settled = true
        var toFetch: [SharedZoneID] = []
        func want(_ zone: SharedZoneID) { if !toFetch.contains(zone) { toFetch.append(zone) } }

        // Only `Share-` zones are senders: any other zone the shared database lists (an owner's `Audio` zone, listed once
        // this account accepted one of its audio shares) is never fetched, probed or removed.
        for deletion in changes.deleted where ShareZoneName.isShareZone(deletion.zone.zoneName) {
            if deletion.reason.removes {
                do { try removeSender(scope, zone: deletion.zone, reason: deletion.reason.rawValue) } catch {
                    log.error("shared \(deletion.zone.logName, privacy: .public): removal failed")
                    settled = false
                }
            } else {
                // An encrypted data reset, or a reason a later OS adds: never a removal. The zone is fetched again
                // from nil; a probe or a complete from-nil fetch decides.
                log.notice("shared \(deletion.zone.logName, privacy: .public): deleted (\(deletion.reason.rawValue, privacy: .public)), fetched again")
                try? sharingStore.inOneSave {
                    if let s = try sharingStore.sender(scope, ownerKey: deletion.zone.ownerKey,
                                                         zoneName: deletion.zone.zoneName) { s.token = nil }
                }
                want(deletion.zone)
            }
        }
        for zone in changes.changed where ShareZoneName.isShareZone(zone.zoneName) { want(zone) }
        if fromNil {
            // A from-nil listing reports no deletions: every known sender it left out is probed.
            let listed = Set(changes.changed.map { "\($0.ownerKey)|\($0.zoneName)" })
            for sender in (try? sharingStore.senders(scope)) ?? [] where !listed.contains("\(sender.ownerKey)|\(sender.zoneName)") {
                guard let zone = try? zoneID(of: sender) else {
                    settled = false
                    continue
                }
                switch await transport.probeSharedZone(zone) {
                case .gone:
                    guard await accountStill(scope) else { return false }
                    do { try removeSender(scope, zone: zone, reason: "gone") } catch { settled = false }
                case .present:
                    want(zone)
                case .unknown:
                    log.notice("shared \(zone.logName, privacy: .public): probe unknown, nothing removed")
                    settled = false
                }
            }
        }
        // A zone whose from-nil fetch was interrupted (no token yet) is fetched again, from nil.
        for sender in (try? sharingStore.senders(scope)) ?? [] where sender.token == nil {
            if let zone = try? zoneID(of: sender) { want(zone) }
        }
        // A zone accepted in this run with no sender yet is read by id, whether or not the listing named it.
        let accepted = acceptedZones.keys.filter { !hasSender($0, scope: scope) }
            .sorted { ($0.ownerName, $0.zoneName) < ($1.ownerName, $1.zoneName) }
        for zone in accepted { want(zone) }
        for zone in toFetch {
            if !(await fetchZone(zone, scope: scope)) { settled = false }
            if accountChangedMidFetch { return false }
        }
        for zone in accepted {
            if hasSender(zone, scope: scope) {
                acceptedZones[zone] = nil
                continue
            }
            let left = (acceptedZones[zone] ?? 1) - 1
            acceptedZones[zone] = left > 0 ? left : nil
            if left > 0 {
                log.notice("shared \(zone.logName, privacy: .public): accepted, not readable yet; tried again")
                settled = false
            } else {
                log.error("shared \(zone.logName, privacy: .public): accepted, never readable; no more tries this run")
            }
        }
        if settled {
            try? sharingStore.setSharedDatabaseToken(scope, changes.token.data)
        } else {
            log.notice("shared database: cursor not saved")
            scheduleRetry()
        }
        return settled
    }

    /// Whether the pair holds a sender row for `zone`.
    func hasSender(_ zone: SharedZoneID, scope: SharingScope) -> Bool {
        (try? sharingStore.sender(scope, ownerKey: zone.ownerKey, zoneName: zone.zoneName)) != nil
    }

    /// One zone, page by page from its token (or from nil). Each page and its token go in one `Sharing.store` save,
    /// except in a from-nil fetch, whose token stays nil until its last page (an interrupted one starts from nil again
    /// and still ends complete); the last page of a from-nil fetch removes the copies it never listed. Returns whether
    /// the zone was fetched to its end (or confirmed gone).
    func fetchZone(_ zone: SharedZoneID, scope: SharingScope) async -> Bool {
        let row = try? sharingStore.sender(scope, ownerKey: zone.ownerKey, zoneName: zone.zoneName)
        var token = row?.token.map(ShareChangeToken.init(data:))
        var fromNil = token == nil
        var run = ZoneRun()
        var restarts = 0
        while true {
            let result: SharedZoneFetchResult
            do {
                result = try await transport.fetchSharedZone(zone, since: token)
            } catch {
                noteFailure(error, what: zone.logName)
                return false
            }
            switch result {
            case .zoneMissing:
                switch await transport.probeSharedZone(zone) {
                case .gone:
                    guard await accountStill(scope) else { return false }
                    do {
                        try removeSender(scope, zone: zone, reason: "zone missing")
                        return true
                    } catch {
                        return false
                    }
                case .present, .unknown:
                    log.notice("shared \(zone.logName, privacy: .public): zone missing, probe not gone; nothing removed")
                    return false
                }
            case .tokenExpired:
                restarts += 1
                guard restarts <= 2 else { return false }
                log.notice("shared \(zone.logName, privacy: .public): token expired, from nil")
                // The expired token is forgotten at once: until the last page of the fetch from nil, none is kept.
                try? sharingStore.inOneSave {
                    if let s = try sharingStore.sender(scope, ownerKey: zone.ownerKey, zoneName: zone.zoneName) { s.token = nil }
                }
                token = nil
                fromNil = true
                run = ZoneRun()
            case .page(let page):
                // A page that removes something is applied only while the account is still `scope`'s.
                if !page.deletions.isEmpty || (fromNil && !page.moreComing) {
                    guard await accountStill(scope) else { return false }
                }
                do {
                    guard try applyPage(page, zone: zone, scope: scope, fromNil: fromNil, run: &run) else { return false }
                } catch {
                    log.error("shared \(zone.logName, privacy: .public): page not applied")
                    return false
                }
                token = page.token
                if !page.moreComing {
                    return fromNil ? true : await lookUpAudio(zone, scope: scope, ids: run.audioNotSeen)
                }
            }
        }
    }

    /// What one zone fetch carries from page to page.
    struct ZoneRun {
        /// The copies the pages listed (a from-nil fetch removes the others at its end).
        var listed: Set<UUID> = []
        /// `xa.` records that came before their `xr.` (a page orders by change, not by type).
        var pendingAudio: [UUID: ShareFetchedRecord] = [:]
        /// Copies an `xr.` of this (incremental) fetch left at the audio level with no `xa.` seen. An `xa.` that stayed
        /// in the zone while the copy was below audio (a held deletion) is not in the feed again when the level is
        /// raised back, so these are read by id at the end (`lookUpAudio`).
        var audioNotSeen: Set<UUID> = []
    }

    /// Applies one page in one `Sharing.store` save, after the recipient's own summaries its removals orphan were
    /// deleted in `Library.store`; the freed audio files go after the save. Returns false when a record's
    /// `contentHash` did not match (the old copy is kept and the page's token is not saved, so the next fetch reads it
    /// again).
    func applyPage(_ page: SharedZonePage, zone: SharedZoneID, scope: SharingScope, fromNil: Bool,
                   run: inout ZoneRun) throws -> Bool {
        let ownerKey = zone.ownerKey, zoneName = zone.zoneName
        let last = !page.moreComing
        var removed = Set<UUID>(), audioDeleted = Set<UUID>()
        for d in page.deletions {
            switch ShareRecordName(d.recordName) {
            case .recording(let id)?: removed.insert(id)
            case .audio(let id)?: audioDeleted.insert(id)
            case .info?, nil: break
            }
        }
        for r in page.records { if case .recording(let id)? = r.name { run.listed.insert(id) } }
        if fromNil, last {
            let known = Set(try sharingStore.copies(scope, ownerKey: ownerKey, zoneName: zoneName).map(\.recordingID))
            let unlisted = known.subtracting(run.listed)
            if !unlisted.isEmpty {
                log.notice("shared \(zone.logName, privacy: .public): a complete fetch from nil left out \(unlisted.count, privacy: .public) copies")
            }
            removed.formUnion(unlisted)
        }
        removed.subtract(page.records.compactMap { if case .recording(let id)? = $0.name { id } else { nil } })
        let removal = removed.isEmpty ? SharedRemoval()
            : try sharingStore.planCopyRemoval(scope, ownerKey: ownerKey, zoneName: zoneName, recordingIDs: removed)
        try deleteOrphanedSummaries(removal)

        var mismatched = 0
        var freed: [String] = []
        var next = run
        try sharingStore.inOneSave {
            try sharingStore.updateSender(scope, ownerKey: ownerKey, zoneName: zoneName) { s in
                if s.ownerName != zone.ownerName { s.ownerName = zone.ownerName }
            }
            for r in page.records where r.name == .info {
                guard Self.computedHash(r) == r.contentHash else {
                    mismatched += 1
                    continue
                }
                let name = r.fields[ShareKey.senderName]?.string
                try sharingStore.updateSender(scope, ownerKey: ownerKey, zoneName: zoneName) { s in
                    if s.senderName != name { s.senderName = name }
                }
            }
            for r in page.records {
                guard case .recording(let id)? = r.name else { continue }
                switch try applyRecording(r, id: id, zone: zone, scope: scope) {
                case .mismatch: mismatched += 1
                case .applied(let file):
                    if let file { freed.append(file) }
                    if let audio = next.pendingAudio.removeValue(forKey: id) {
                        switch try applyAudio(audio, id: id, zone: zone, scope: scope) {
                        case .applied(let file): if let file { freed.append(file) }
                        case .mismatch: mismatched += 1
                        // Still below audio: it waits on (a later `xr.` of this fetch may raise it), else goes at the end.
                        case .noCopy, .belowAudio: next.pendingAudio[id] = audio
                        }
                    }
                case .noCopy, .belowAudio: break
                }
            }
            for r in page.records {
                guard case .audio(let id)? = r.name else { continue }
                switch try applyAudio(r, id: id, zone: zone, scope: scope) {
                case .applied(let file): if let file { freed.append(file) }
                case .mismatch: mismatched += 1
                // No copy yet, or one still below the audio level: its `xr.` (making it, or raising its level) may
                // come on a later page of this fetch.
                case .noCopy, .belowAudio: next.pendingAudio[id] = r
                }
            }
            for id in audioDeleted {
                next.pendingAudio[id] = nil
                let key = SharingStore.copyKey(scope, ownerKey: ownerKey, zoneName: zoneName, recordingID: id)
                if let file = try sharingStore.releaseAudio(copyKey: key) { freed.append(file) }
            }
            if last { next.pendingAudio = [:] }   // an `xa.` whose `xr.` never came (or never raised it) is ignored
            if !fromNil {
                for r in page.records { if case .recording(let id)? = r.name { next.audioNotSeen.insert(id) } }
                next.audioNotSeen = next.audioNotSeen.filter { id in
                    let key = SharingStore.copyKey(scope, ownerKey: ownerKey, zoneName: zoneName, recordingID: id)
                    guard let c = try? sharingStore.copy(key: key) else { return false }
                    return c.level?.includesAudio == true && !c.audioInCloud && !c.newerFormat
                }
            }
            try sharingStore.commit(removal)
            // The token: never in a from-nil fetch before its last page, never past a record that did not match, and
            // not while an `xa.` waits for its `xr.` or, before the last page, while a copy waits for its `xa.` to be
            // read by id (an interruption then reads those pages again).
            if mismatched == 0, !fromNil || last, next.pendingAudio.isEmpty, last || next.audioNotSeen.isEmpty {
                try sharingStore.updateSender(scope, ownerKey: ownerKey, zoneName: zoneName) { s in
                    if s.token != page.token.data { s.token = page.token.data }
                }
            }
        }
        run = next
        deleteFiles(removal.freedAudioFiles + freed)
        removeExports(removal.copyKeys)
        if !removal.isEmpty {
            let name = try? sharingStore.sender(scope, ownerKey: ownerKey, zoneName: zoneName)?.senderName
            log.notice("shared \(zone.logName, privacy: .public): \(removal.copyKeys.count, privacy: .public) copies removed")
            noteRemoval(SharedRemovalNotice(senderName: name ?? nil, keys: removal.copyKeys, wholeSender: false,
                                            ownerKey: ownerKey))
        }
        if mismatched > 0 {
            log.error("shared \(zone.logName, privacy: .public): \(mismatched, privacy: .public) records did not match their hash; kept the old copies")
        }
        revision += 1
        return mismatched == 0
    }

    /// After the last page of an incremental fetch: the `xa.` of each copy `ids` names (audio level, no audio in iCloud
    /// here), read by id with its scalars. One the owner has not uploaded yet is simply not there. A failed look-up
    /// (or an `xa.` that does not match its hash) forgets the zone's token, so the next fetch reads the zone from nil,
    /// which lists every `xa.`. Returns whether it went through.
    func lookUpAudio(_ zone: SharedZoneID, scope: SharingScope, ids: Set<UUID>) async -> Bool {
        guard !ids.isEmpty else { return true }
        let found: [UUID: ShareFetchedRecord]
        do {
            found = try await transport.fetchSharedAudioScalars(zone, recordingIDs: ids.sorted { $0.uuidString < $1.uuidString })
        } catch {
            noteFailure(error, what: "\(zone.logName) audio look-up")
            forgetToken(zone, scope: scope)
            return false
        }
        var freed: [String] = []
        var mismatched = 0
        do {
            try sharingStore.inOneSave {
                for (id, r) in found {
                    switch try applyAudio(r, id: id, zone: zone, scope: scope) {
                    case .applied(let file): if let file { freed.append(file) }
                    case .mismatch: mismatched += 1
                    case .noCopy, .belowAudio: break
                    }
                }
            }
        } catch {
            log.error("shared \(zone.logName, privacy: .public): audio look-up not applied")
            forgetToken(zone, scope: scope)
            return false
        }
        deleteFiles(freed)
        log.notice("shared \(zone.logName, privacy: .public): audio looked up for \(ids.count, privacy: .public) copies, \(found.count, privacy: .public) in iCloud")
        revision += 1
        guard mismatched == 0 else {
            log.error("shared \(zone.logName, privacy: .public): \(mismatched, privacy: .public) audio records did not match their hash")
            forgetToken(zone, scope: scope)
            return false
        }
        return true
    }

    /// The zone is read from nil next time (its sender row's token cleared).
    func forgetToken(_ zone: SharedZoneID, scope: SharingScope) {
        try? sharingStore.inOneSave {
            if let s = try sharingStore.sender(scope, ownerKey: zone.ownerKey, zoneName: zone.zoneName), s.token != nil {
                s.token = nil
            }
        }
    }

    enum Applied {
        /// Applied; the `SharedAudio/` file it freed, if any (deleted after the save).
        case applied(String?)
        case mismatch
        /// An `xa.` whose copy is not here (yet).
        case noCopy
        /// An `xa.` whose copy is here below the audio level (its raising `xr.` may come later in the fetch).
        case belowAudio
    }

    /// An `xr.` record: a newer `sv` keeps the old content and marks `newerFormat`; otherwise its hash is checked and
    /// the copy made or updated, every field from the record (a level drop clears the transcript and speakers and,
    /// below audio, releases the audio).
    func applyRecording(_ r: ShareFetchedRecord, id: UUID, zone: SharedZoneID, scope: SharingScope) throws -> Applied {
        let f = r.fields
        let key = SharingStore.copyKey(scope, ownerKey: zone.ownerKey, zoneName: zone.zoneName, recordingID: id)
        let existing = try sharingStore.copy(key: key)
        let createdAt = f[ShareKey.createdAt]?.int.map { SyncMillis.date(millis: $0) } ?? existing?.createdAt ?? clock.now
        let duration: Double = { if case .double(let d)? = f[ShareKey.duration] { d } else { existing?.duration ?? 0 } }()
        if r.sv > ShareCopyRecord.schemaVersion {
            log.notice("shared \(zone.logName, privacy: .public)/\(r.recordName, privacy: .public): newer format, old copy kept")
            try sharingStore.updateCopy(scope, ownerKey: zone.ownerKey, zoneName: zone.zoneName, recordingID: id,
                                        level: .summary, createdAt: createdAt, duration: duration, contentHash: "") { c in
                if existing == nil, let raw = f[ShareKey.level]?.string { c.levelRaw = raw }
                if !c.newerFormat { c.newerFormat = true }
            }
            return .applied(nil)
        }
        let hash = Self.computedHash(r)
        guard r.contentHash == hash else { return .mismatch }
        if let existing, existing.contentHash == hash, !existing.newerFormat { return .applied(nil) }
        let levelRaw = f[ShareKey.level]?.string ?? ""
        let level = ShareLevel(rawValue: levelRaw)
        let withTranscript = level?.includesTranscript ?? false
        let transcript: Data? = withTranscript ? { if case .asset(let d)? = f[ShareKey.transcript] { d } else { nil } }() : nil
        let speakers = withTranscript ? f[ShareKey.speakers]?.string : nil
        let summary: Data? = { if case .bytes(let b)? = f[ShareKey.summary] { b } else { nil } }()
        let title = f[ShareKey.title]?.string, language = f[ShareKey.language]?.string
        try sharingStore.updateCopy(scope, ownerKey: zone.ownerKey, zoneName: zone.zoneName, recordingID: id,
                                    level: level ?? .summary, createdAt: createdAt, duration: duration,
                                    contentHash: hash) { c in
            if c.levelRaw != levelRaw { c.levelRaw = levelRaw }
            if c.title != title { c.title = title }
            if c.createdAt != createdAt { c.createdAt = createdAt }
            if c.duration != duration { c.duration = duration }
            if c.language != language { c.language = language }
            if c.speakersJSON != speakers { c.speakersJSON = speakers }
            if c.transcriptData != transcript { c.transcriptData = transcript }
            if c.summaryData != summary { c.summaryData = summary }
            if c.contentHash != hash { c.contentHash = hash }
            if c.newerFormat { c.newerFormat = false }
        }
        // Below the audio level the audio goes (the owner deletes `xa.` too).
        guard level?.includesAudio != true else { return .applied(nil) }
        return .applied(try sharingStore.releaseAudio(copyKey: key))
    }

    /// An `xa.` record (a pointer: the owner's audio share link `url`, with the audio's size, sha256 and format): the
    /// copy's audio is in iCloud when it has a link. One with no link (an earlier build's `xa.`, an asset and no
    /// `url`, until the owner rewrites it) says the audio is not in iCloud yet. Only a different sha256 than the file
    /// here releases the file (the new audio downloads again): a file whose sha256 matches is kept whatever the
    /// pointer's link or shape.
    func applyAudio(_ r: ShareFetchedRecord, id: UUID, zone: SharedZoneID, scope: SharingScope) throws -> Applied {
        guard r.sv <= ShareCopyRecord.schemaVersion else { return .applied(nil) }
        guard Self.audioHashMatches(r) else { return .mismatch }
        let key = SharingStore.copyKey(scope, ownerKey: zone.ownerKey, zoneName: zone.zoneName, recordingID: id)
        guard let copy = try sharingStore.copy(key: key) else { return .noCopy }
        guard copy.level?.includesAudio == true else { return .belowAudio }
        let sha = r.fields[ShareKey.sha256]?.string
        let bytes = r.fields[ShareKey.bytes]?.int ?? 0
        let format = r.fields[ShareKey.format]?.string
        var freed: String?
        let inCloud = r.fields[ShareKey.url]?.string.flatMap(URL.init(string:)) != nil
        if copy.audioFileName != nil, copy.audioSHA256 != sha { freed = try sharingStore.releaseAudio(copyKey: key) }
        if copy.audioInCloud != inCloud { copy.audioInCloud = inCloud }
        if copy.audioSHA256 != sha { copy.audioSHA256 = sha }
        if copy.audioBytes != bytes { copy.audioBytes = bytes }
        if copy.audioFormat != format { copy.audioFormat = format }
        if sharingStore.context.hasChanges, copy.updatedAt != clock.now { copy.updatedAt = clock.now }
        return .applied(freed)
    }

    /// The `contentHash` a record's fields give, as the owner computed it (`ShareCopyRecord.make`): every key of its
    /// type (absent ones `.null`), `sv` and `pv`; never `contentHash`, `writer` or the audio file.
    /// `leavingOut` drops keys of the type from the hash (an earlier build's `xa.`, `audioHashMatches`).
    nonisolated static func computedHash(_ r: ShareFetchedRecord, leavingOut: Set<String> = []) -> String {
        guard let type = ShareRecordType(rawValue: r.recordType) else { return "" }
        var fields: [String: ShareValue] = [:]
        for key in type.contentKeys where key != ShareKey.audio && !leavingOut.contains(key) {
            fields[key] = r.fields[key] ?? .null
        }
        fields[ShareKey.sv] = r.fields[ShareKey.sv] ?? .int(1)
        fields[ShareKey.pv] = r.fields[ShareKey.pv] ?? .null
        return ShareCopyRecord.hash(fields)
    }

    /// Whether an `xa.` record's `contentHash` is the one its fields give. One with no `url` (absent, or `.null` as
    /// `CKShareCodec.decode` reads an absent key) may be an earlier build's (0.5.x: the audio as an asset), hashed
    /// before `url` was a key of the type: for it the hash without `url` counts too, so it is applied ("not in iCloud
    /// yet") and the zone's token is saved, instead of the page being read again for good.
    nonisolated static func audioHashMatches(_ r: ShareFetchedRecord) -> Bool {
        if r.contentHash == computedHash(r) { return true }
        guard (r.fields[ShareKey.url] ?? .null) == .null else { return false }
        return r.contentHash == computedHash(r, leavingOut: [ShareKey.url])
    }

    /// Whether the signed-in account is still the one `scope` names. When it is not, the fetch ends with nothing
    /// removed or saved, and another fetch runs after it (for the account signed in now).
    func accountStill(_ scope: SharingScope) async -> Bool {
        if !accountChangedMidFetch, await transport.accountHash() == scope.accountHash { return true }
        if !accountChangedMidFetch { log.notice("shared fetch: the account changed mid-fetch; nothing removed or saved") }
        accountChangedMidFetch = true
        refetch = true
        return false
    }

    /// Logs a failure (error case names only) and schedules a fetch again after a transient one. Nothing is removed.
    func noteFailure(_ error: any Error, what: String) {
        let e = (error as? ShareTransportError) ?? .other(code: (error as NSError).code)
        log.error("shared fetch \(what, privacy: .public) failed: \(String(describing: e), privacy: .public)")
        if e.isTransient { scheduleRetry() }
    }
}
