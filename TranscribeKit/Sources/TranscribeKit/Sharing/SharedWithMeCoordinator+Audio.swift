import Foundation
import os
import TranscribeCore

/// Shared audio downloads (`sharing.md` "Audio download"): one at a time, of copies at the audio level whose `xa.` is
/// in iCloud and not here. Automatic downloads follow `AudioPolicy` (the Mac everything, the iPhone the last 30 days;
/// Wi-Fi or Ethernet only, not in Low Power Mode, room on the disk; not while recording or processing; the iPhone in
/// front only), and back off per copy with `AudioPolicy.backoff`. Download Now runs on any network. On the iPhone no
/// download starts out of the front, Download Now included (as audio sync's `mayStartLoop`): one in flight when the app
/// leaves holds a short background task, and an asked one waits, still asked, for the front. Each file is fetched
/// by id with its scalars into `SharedIncoming/`, checked against `sha256` and size by the transport, then moved to
/// `SharedAudio/<derived>.m4a` and saved on the copy; one that ends between the move and the save is deleted at the next
/// launch (`SharingStore.launchCleanUp`).
///
/// The audio itself is the owner's one copy (`one-copy` design, sections 2 R to T): the copy's `xa.` is a pointer whose
/// `url` is the link of a record-level share on `af.<id>` in the owner's `Audio` zone. Before each download the `xa.`
/// is read by id for that link (never stored, never logged), the share is accepted silently if this account's
/// participation is pending (once per link and copy a launch; again, with one more try at once, when a download after
/// a skipped accept finds no place, since a link outlives its share), and `af.<id>` is read from the owner's `Audio`
/// zone in the shared database. A link that cannot be accepted, or a share this account is not on, backs the copy off and asks
/// for a fetch; it never removes anything (only a pointer or zone delete does).
extension SharedWithMeCoordinator {
    /// Download Now: the copy's audio on any network, first in line.
    public func downloadNow(copyKey: String) {
        if !askedDownloads.contains(copyKey) { askedDownloads.append(copyKey) }
        audioFailures[copyKey] = nil
        audioRetryAt[copyKey] = nil
        pumpDownloads()
    }

    /// The shared transcript of a copy was opened: its audio downloads by itself, on the usual networks, whatever
    /// its age (the iPhone's 30-day window holds only for copies not opened; as audio sync's `transcriptOpened`).
    /// Kept for the launch.
    public func transcriptOpened(copyKey: String) {
        openedCopies.insert(copyKey)
        pumpDownloads()
    }

    /// Where a copy's audio is, for the shared transcript's player and banner (`SharedAudioState`): reads `revision`
    /// and the download in flight, so a view that asks redraws when a download moves or lands. `.none` for a copy that
    /// is gone or another pair's. Why an automatic download waits (which reads the free space) is worked out only
    /// when the banner says it: never while the file is here or a download runs.
    public func audioState(copyKey: String) -> SharedAudioState {
        _ = revision
        guard let c = copy(key: copyKey) else { return .none }
        let file = c.audioFileName.map { paths.sharedAudioURL(fileName: $0) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        let progress = downloadProgress[copyKey], failed = audioFailures[copyKey] != nil
        let waits = c.level == .audio && file == nil && progress == nil && c.audioInCloud && !failed
        return SharedAudioState.make(level: c.level, audioInCloud: c.audioInCloud, bytes: c.audioBytes, file: file,
                                     format: c.audioFormat, progress: progress, failed: failed,
                                     wait: waits ? automaticWait(for: c) : .queued)
    }

    /// The file a copy's audio is played from once downloaded (`SharingStore.audioFileName(copyKey:)`), whether or not
    /// it is here: the views compare it with the player's loaded file.
    public func audioURL(copyKey: String) -> URL {
        paths.sharedAudioURL(fileName: SharingStore.audioFileName(copyKey: copyKey))
    }

    /// Why a copy's audio does not download by itself now: the network, then Low Power Mode, then room on this
    /// device; with none of those, `.queued` (it downloads in turn), never "on Wi-Fi" while on Wi-Fi. The iPhone's
    /// 30-day window never shows here: the banner is read only on the copy's open transcript, and an opened copy
    /// downloads whatever its age (`transcriptOpened`).
    func automaticWait(for c: SharedCopy) -> SharedAudioState.Wait {
        switch AudioPolicy.automaticWait(network: conditions.network, lowPower: conditions.lowPowerMode) {
        case .lowPower?: return .lowPower
        case .some: return .network
        case nil: break
        }
        let free = conditions.freeBytes(at: paths.sharedAudioDirectory, opportunistic: true)
        return AudioPolicy.hasRoom(free: free, bytes: c.audioBytes, userInitiated: false) ? .queued : .room
    }

    /// Starts the download loop if it is not running; while it runs, it looks again after.
    public func pumpDownloads() {
        guard downloadTask == nil else { downloadAgain = true; return }
        downloadAgain = false
        downloadStoppedForBackground = false
        downloadTask = Task { [weak self] in
            await self?.downloadLoop()
            guard let self else { return }
            self.downloadTask = nil
            self.endBackgroundTime()
            if self.downloadAgain { self.pumpDownloads() }
        }
    }

    /// The iPhone left the front with a download in flight: it holds a short background task, and is cancelled when
    /// that ends. The Mac always counts as in front.
    func holdDownloadInBackground() {
        guard platform != .mac, downloadTask != nil, let background, backgroundToken == nil else { return }
        Task { [weak self] in
            let granted = await background.beginShortTask(name: "Shared audio", onExpire: {
                Task { @MainActor in self?.backgroundTimeEnded() }
            })
            guard let self else { return }
            if self.downloadTask != nil, self.backgroundToken == nil {
                self.backgroundToken = granted
            } else if let granted {
                await background.end(granted, success: true)
            }
        }
    }

    /// The short background time ended: the download in flight is cancelled (no failure; it runs again in front).
    func backgroundTimeEnded() {
        backgroundToken = nil
        guard let task = downloadTask, !inFront else { return }
        log.notice("shared audio: stopped, the background time ended")
        downloadStoppedForBackground = true
        task.cancel()
    }

    func endBackgroundTime() {
        guard let token = backgroundToken, let background else { return }
        backgroundToken = nil
        Task { await background.end(token, success: true) }
    }

    /// The copy's audio is expected here and is not: audio level, in iCloud, a known sha256, no file.
    func needsAudio(_ c: SharedCopy) -> Bool {
        c.level == .audio && c.audioInCloud && c.audioFileName == nil && c.audioSHA256 != nil && !c.newerFormat
    }

    /// Why automatic downloads wait now; nil when one may start.
    var automaticDownloadWait: String? {
        if isBusy() { return "busy" }
        if platform != .mac, !isInFront() { return "not in front" }
        if let wait = AudioPolicy.automaticWait(network: conditions.network, lowPower: conditions.lowPowerMode) {
            return String(describing: wait)
        }
        return nil
    }

    func downloadLoop() async {
        var tried = Set<String>()
        while !Task.isCancelled, let (key, byHand) = nextDownload(excluding: tried) {
            tried.insert(key)
            await download(key, userInitiated: byHand)
        }
    }

    /// The next copy to download: Download Now first, then (only while automatic downloads may run) the copies whose
    /// transcript was opened, then the visible pair's copies newest first, within the platform's window (an opened one
    /// whatever its age) and past their backoff. None on the iPhone out of the front: nothing would hold background
    /// time for it (Download Now stays asked for the front).
    func nextDownload(excluding tried: Set<String>) -> (String, Bool)? {
        if platform != .mac, !isInFront() {
            if !askedDownloads.isEmpty || copies().contains(where: needsAudio) {
                log.notice("shared audio waits: not in front")
            }
            return nil
        }
        for key in askedDownloads where !tried.contains(key) {
            if let c = copy(key: key), needsAudio(c) { return (key, true) }
            askedDownloads.removeAll { $0 == key }
        }
        if let wait = automaticDownloadWait {
            if copies().contains(where: needsAudio) { log.notice("shared audio waits: \(wait, privacy: .public)") }
            return nil
        }
        let now = clock.now
        let candidates = copies().filter { needsAudio($0) && !tried.contains($0.key) }
        for c in candidates where openedCopies.contains(c.key) {
            if let retry = audioRetryAt[c.key], retry > now { continue }
            return (c.key, false)
        }
        for c in candidates {
            guard AudioPolicy.autoDownloads(platform: platform, createdAt: c.createdAt, now: now) else { continue }
            if let retry = audioRetryAt[c.key], retry > now { continue }
            return (c.key, false)
        }
        return nil
    }

    func download(_ key: String, userInitiated: Bool) async {
        guard let first = copy(key: key), let scope,
              let sender = try? sharingStore.sender(scope, ownerKey: first.ownerKey, zoneName: first.zoneName),
              let zone = try? zoneID(of: sender) else { return }
        let id = first.recordingID
        let free = conditions.freeBytes(at: paths.sharedAudioDirectory, opportunistic: !userInitiated)
        guard AudioPolicy.hasRoom(free: free, bytes: first.audioBytes, userInitiated: userInitiated) else {
            log.notice("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public) skipped: storage low")
            askedDownloads.removeAll { $0 == key }
            return
        }
        let incoming = paths.sharedIncomingDirectory.appendingPathComponent("\(UUID().uuidString).m4a", isDirectory: false)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: incoming) }
        downloadProgress[key] = 0
        let result: SharedAudioDownload
        let expected: String?
        do {
            // The pointer's link, read now (the `xa.` as it is on the server; applied, so the copy agrees with it).
            guard let link = try await audioLink(key, id: id, zone: zone, scope: scope) else {
                downloadProgress[key] = nil
                askedDownloads.removeAll { $0 == key }
                revision += 1
                return
            }
            guard let c = copy(key: key), needsAudio(c) else {
                downloadProgress[key] = nil
                revision += 1
                return
            }
            expected = c.audioSHA256
            let skippedAccept = acceptedAudioLinks[key] == link
            if !skippedAccept {
                try await acceptAudio(link, zone: zone)
                acceptedAudioLinks[key] = link
            }
            try fm.createDirectory(at: paths.sharedIncomingDirectory, withIntermediateDirectories: true)
            let fetch = { [transport] in
                try await transport.downloadAudioFromOwner(
                    zone, recordingID: id, to: incoming,
                    options: AudioTransferOptions(userInitiated: userInitiated, allowsMetered: userInitiated,
                                                  expectedBytes: c.audioBytes),
                    progress: { [weak self] p in Task { @MainActor in self?.setDownloadProgress(p, key: key) } })
            }
            do {
                result = try await fetch()
            } catch let e as ShareTransportError
                        where skippedAccept && (e == .notFound || e == .permissionFailure || e == .zoneMissing) {
                // A share's link is stable across a rebuilt share and a re-add (`CKShare.URL`), so a place pending
                // again looks accepted here: accept again and try once more at once (a second failure backs off).
                log.notice("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public): \(String(describing: e), privacy: .public); accepting again")
                acceptedAudioLinks[key] = nil
                try await acceptAudio(link, zone: zone)
                acceptedAudioLinks[key] = link
                result = try await fetch()
            }
        } catch {
            downloadProgress[key] = nil
            let e = (error as? ShareTransportError) ?? .other(code: (error as NSError).code)
            // Cancelled (the background time ended, or a relaunch): no failure and no backoff; Download Now stays asked.
            if downloadStoppedForBackground || e == .cancelled || Task.isCancelled {
                log.notice("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public): cancelled; again later")
                revision += 1
                return
            }
            askedDownloads.removeAll { $0 == key }
            log.error("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public) failed: \(String(describing: e), privacy: .public)")
            let failures = (audioFailures[key] ?? 0) + 1
            audioFailures[key] = failures
            audioRetryAt[key] = clock.now.addingTimeInterval(AudioPolicy.backoffDelay(failures: failures))
            // A pointer, share or record out of step (design T): accepted again next time, and the next fetch sees
            // why. Nothing is removed here: only a pointer or zone delete the server confirms removes the audio.
            if e == .zoneMissing || e == .notFound || e == .permissionFailure {
                acceptedAudioLinks[key] = nil
                requestFetch()
            }
            revision += 1
            return
        }
        downloadProgress[key] = nil
        // The copy may have gone, dropped below audio, or got new audio while the file came: then it is not saved.
        guard let now = copy(key: key), now.audioFileName == nil, now.level == .audio, now.audioSHA256 == expected,
              result.sha256 == expected else {
            log.notice("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public): changed while downloading; not kept")
            revision += 1
            return
        }
        let fileName = SharingStore.audioFileName(copyKey: key)
        let destination = paths.sharedAudioURL(fileName: fileName)
        do {
            try fm.createDirectory(at: paths.sharedAudioDirectory, withIntermediateDirectories: true)
            try? fm.removeItem(at: destination)
            try fm.moveItem(at: incoming, to: destination)
            try sharingStore.inOneSave {
                now.audioFileName = fileName
                if now.audioBytes != result.bytes { now.audioBytes = result.bytes }
                if now.audioFormat != result.format { now.audioFormat = result.format }
                now.updatedAt = clock.now
            }
        } catch {
            log.error("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public): saving failed")
            return
        }
        askedDownloads.removeAll { $0 == key }
        audioFailures[key] = nil
        audioRetryAt[key] = nil
        log.notice("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public): \(String(format: "%.1f MB", Double(result.bytes) / 1_000_000), privacy: .public)")
        revision += 1
    }

    /// The copy's pointer read by id with its scalars, and applied as a fetch would apply it; its `url`, or nil when
    /// the `xa.` says the audio is not in iCloud (no `url`: `applyAudio` has just set the copy to say so). An `xa.`
    /// that is not there, or does not match its hash, throws `.notFound` (the copy backs off; a fetch follows).
    func audioLink(_ key: String, id: UUID, zone: SharedZoneID, scope: SharingScope) async throws -> URL? {
        guard let r = try await transport.fetchSharedAudioScalars(zone, recordingIDs: [id])[id] else {
            throw ShareTransportError.notFound
        }
        var applied: Applied = .noCopy
        try sharingStore.inOneSave { applied = try applyAudio(r, id: id, zone: zone, scope: scope) }
        switch applied {
        case .applied(let file): if let file { deleteFiles([file]) }
        case .mismatch: throw ShareTransportError.notFound
        case .noCopy, .belowAudio: return nil
        }
        guard r.sv <= ShareCopyRecord.schemaVersion else { return nil }
        let link = r.fields[ShareKey.url]?.string.flatMap(URL.init(string:))
        if link == nil {
            log.notice("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public): no link; not in iCloud")
        }
        return link
    }

    /// Accepts the pointer's share silently (only a pending participation is accepted: `acceptAudioShare`). Its
    /// errors read as a download's: no account, offline, or (a link gone, removed, another account's, the user's own,
    /// another app's) `.notFound`.
    func acceptAudio(_ link: URL, zone: SharedZoneID) async throws {
        do {
            try await transport.acceptAudioShare(url: link, owner: zone)
        } catch let error as ShareAcceptError {
            log.error("shared audio \(zone.logName, privacy: .public): accept failed: \(String(describing: error), privacy: .public)")
            switch error {
            case .notSignedIn: throw ShareTransportError.noAccount
            case .offline: throw ShareTransportError.networkUnavailable
            case .notAShare, .unavailable, .ownShare: throw ShareTransportError.notFound
            }
        }
    }

    func setDownloadProgress(_ p: Double, key: String) {
        guard downloadProgress[key] != nil else { return }
        downloadProgress[key] = p
    }
}
